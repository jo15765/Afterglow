package com.nox.nox_iptv

import android.app.Activity
import android.app.SearchManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.tvprovider.media.tv.BasePreviewProgram
import androidx.tvprovider.media.tv.PreviewChannel
import androidx.tvprovider.media.tv.PreviewChannelHelper
import androidx.tvprovider.media.tv.PreviewProgram
import androidx.tvprovider.media.tv.TvContractCompat
import androidx.tvprovider.media.tv.WatchNextProgram
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class LauncherChannels(activity: Activity) {
    companion object {
        private const val TAG = "VesperLauncher"
        private const val HOST = "launcher"

        private const val PLAY_HOST = "play"
    }

    private val context: Context = activity.applicationContext

    private val scheme = AppLinks.scheme(context)
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var pendingLink: String? = null

    fun connect(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "vespertv/launcher").also {
            it.setMethodCallHandler(::handle)
        }
    }

    fun onIntent(intent: Intent?) {
        if (intent?.action == Intent.ACTION_SEARCH) {
            val text = intent.getStringExtra(SearchManager.QUERY)?.trim()

            intent.action = Intent.ACTION_MAIN
            if (text.isNullOrEmpty()) return
            pendingLink = Uri.Builder().scheme(scheme).authority(HOST).path("find")
                .appendQueryParameter("q", text.take(200)).build().toString()
            channel?.invokeMethod("link", null)
            return
        }
        val data = intent?.data ?: return
        if (data.scheme != scheme || (data.host != HOST && data.host != PLAY_HOST)) return
        pendingLink = data.toString()

        intent.data = null
        channel?.invokeMethod("link", null)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "supported" -> result.success(supported())
            "hasLink" -> result.success(pendingLink != null)
            "takeLink" -> {
                result.success(pendingLink)
                pendingLink = null
            }
            "liveAlive" -> {

                worker.execute { LauncherLiveExpiry.fresh(context, true) }
                result.success(null)
            }
            "publish" -> {
                if (!supported()) {
                    result.success(mapOf("supported" to false))
                    return
                }
                val watchNext = call.argument<List<Map<String, Any?>>>("watchNext")
                val channels = call.argument<List<Map<String, Any?>>>("channels")
                worker.execute {
                    val report: Map<String, Any?> = try {
                        publish(watchNext, channels)
                    } catch (e: Exception) {

                        Log.w(TAG, "publish failed", e)
                        mapOf("error" to "${e.javaClass.simpleName}: ${e.message}")
                    }
                    main.post { result.success(report) }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun supported(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val pm = context.packageManager
        return pm.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
            pm.hasSystemFeature(PackageManager.FEATURE_TELEVISION)
    }

    private fun publish(
        watchNext: List<Map<String, Any?>>?,
        channels: List<Map<String, Any?>>?
    ): Map<String, Any?> {
        val report = mutableMapOf<String, Any?>("supported" to true)

        if (watchNext != null) report["watchNext"] = syncWatchNext(watchNext)
        if (channels != null) report["channels"] = syncChannels(channels)
        return report
    }

    private fun syncWatchNext(items: List<Map<String, Any?>>): String {
        val resolver = context.contentResolver
        val existing = HashMap<String, WatchNextProgram>()
        val hidden = HashSet<String>()
        var removed = 0
        resolver.query(
            TvContractCompat.WatchNextPrograms.CONTENT_URI,
            WatchNextProgram.PROJECTION, null, null, null
        )?.use { c ->
            val browsable = c.getColumnIndex(TvContractCompat.PreviewProgramColumns.COLUMN_BROWSABLE)
            while (c.moveToNext()) {
                val p = WatchNextProgram.fromCursor(c)
                val key = p.internalProviderId
                if (key == null || existing.containsKey(key)) {
                    deleteWatchNext(p.id)
                    removed++
                    continue
                }
                existing[key] = p

                if (browsable >= 0 && !c.isNull(browsable) && c.getInt(browsable) == 0) {
                    hidden.add(key)
                }
            }
        }
        var added = 0
        var updated = 0
        for (m in items) {
            val key = m["key"] as? String ?: continue
            val wanted = watchNextProgram(m, key)
            val old = existing.remove(key)
            when {
                old == null -> if (insertWatchNext(wanted)) added++
                key in hidden -> {

                    if (wanted.lastEngagementTimeUtcMillis > old.lastEngagementTimeUtcMillis) {
                        deleteWatchNext(old.id)
                        if (insertWatchNext(wanted)) added++
                    }
                }
                old.hasAnyUpdatedValues(wanted) -> {
                    resolver.update(
                        TvContractCompat.buildWatchNextProgramUri(old.id),
                        wanted.toContentValues(), null, null
                    )
                    updated++
                }
            }
        }
        for (p in existing.values) {
            deleteWatchNext(p.id)
            removed++
        }
        return "${items.size} (+$added ~$updated -$removed)"
    }

    private fun insertWatchNext(program: WatchNextProgram): Boolean =
        context.contentResolver.insert(
            TvContractCompat.WatchNextPrograms.CONTENT_URI, program.toContentValues()
        ) != null

    private fun deleteWatchNext(id: Long) {
        context.contentResolver.delete(TvContractCompat.buildWatchNextProgramUri(id), null, null)
    }

    private fun watchNextProgram(m: Map<String, Any?>, key: String): WatchNextProgram {
        val b = WatchNextProgram.Builder()
            .setWatchNextType(
                when (m["kind"]) {
                    "next" -> TvContractCompat.WatchNextPrograms.WATCH_NEXT_TYPE_NEXT
                    "watchlist" -> TvContractCompat.WatchNextPrograms.WATCH_NEXT_TYPE_WATCHLIST
                    "new" -> TvContractCompat.WatchNextPrograms.WATCH_NEXT_TYPE_NEW
                    else -> TvContractCompat.WatchNextPrograms.WATCH_NEXT_TYPE_CONTINUE
                }
            )
            .setLastEngagementTimeUtcMillis(long(m["engaged"]) ?: System.currentTimeMillis())
        fill(b, m, key)
        return b.build()
    }

    private fun fill(b: BasePreviewProgram.Builder<*>, m: Map<String, Any?>, key: String) {
        b.setType(
            when (m["type"]) {
                "episode" -> TvContractCompat.PreviewProgramColumns.TYPE_TV_EPISODE
                "series" -> TvContractCompat.PreviewProgramColumns.TYPE_TV_SERIES
                "channel" -> TvContractCompat.PreviewProgramColumns.TYPE_CHANNEL
                "event" -> TvContractCompat.PreviewProgramColumns.TYPE_EVENT
                else -> TvContractCompat.PreviewProgramColumns.TYPE_MOVIE
            }
        )
        b.setTitle(m["title"] as? String ?: "")
        b.setDescription(m["description"] as? String)
        b.setEpisodeTitle(m["episodeTitle"] as? String)
        int(m["season"])?.let { b.setSeasonNumber(it) }
        int(m["episode"])?.let { b.setEpisodeNumber(it) }
        b.setPosterArtUri((m["image"] as? String)?.let(Uri::parse))
        b.setPosterArtAspectRatio(
            when (m["aspect"]) {
                "poster" -> TvContractCompat.PreviewProgramColumns.ASPECT_RATIO_MOVIE_POSTER
                "square" -> TvContractCompat.PreviewProgramColumns.ASPECT_RATIO_1_1
                else -> TvContractCompat.PreviewProgramColumns.ASPECT_RATIO_16_9
            }
        )
        int(m["position"])?.let { b.setLastPlaybackPositionMillis(it) }
        int(m["duration"])?.let { b.setDurationMillis(it) }
        b.setLive(m["live"] == true)
        b.setInternalProviderId(key)
        b.setIntentUri(cardLink(key, m["v"] as? String))
    }

    private fun syncChannels(specs: List<Map<String, Any?>>): String {
        val helper = PreviewChannelHelper(context)
        val mine = HashMap<String, PreviewChannel>()
        for (c in helper.allChannels) {
            val id = c.internalProviderId ?: continue
            if (c.packageName == null || c.packageName == context.packageName) mine[id] = c
        }
        val out = StringBuilder()
        var liveCards = 0
        for (spec in specs) {
            val id = spec["id"] as? String ?: continue
            val name = spec["name"] as? String ?: "VesperTV"
            val items = (spec["items"] as? List<*>)?.filterIsInstance<Map<String, Any?>>()
                ?: emptyList()
            val old = mine.remove(id)
            val channelId: Long
            if (old == null) {
                channelId = helper.publishChannel(
                    PreviewChannel.Builder()
                        .setDisplayName(name)
                        .setInternalProviderId(id)
                        .setAppLinkIntentUri(appLink())
                        .setLogo(appLogo())
                        .build()
                )
                if (channelId <= 0) {
                    out.append("$id not created; ")
                    continue
                }

                try {
                    TvContractCompat.requestChannelBrowsable(context, channelId)
                } catch (e: Exception) {
                    Log.w(TAG, "requestChannelBrowsable", e)
                }
            } else {
                channelId = old.id

                helper.updatePreviewChannel(
                    channelId,
                    PreviewChannel.Builder()
                        .setDisplayName(name)
                        .setInternalProviderId(id)
                        .setAppLinkIntentUri(appLink())
                        .build()
                )
            }
            val art = HashSet<String>()
            out.append("$id ").append(syncPrograms(helper, channelId, items, art))
            if (id == LauncherLiveExpiry.CHANNEL_ID) {
                liveCards = items.size
                out.append(" art ${art.size}/${items.size}")
                LauncherArt.prune(context, art)
            }
            out.append("; ")
        }

        LauncherLiveExpiry.fresh(context, liveCards > 0)

        for (c in mine.values) helper.deletePreviewChannel(c.id)
        if (mine.isNotEmpty()) out.append("deleted ${mine.size}")
        return out.toString().trimEnd(' ', ';')
    }

    private fun syncPrograms(
        helper: PreviewChannelHelper,
        channelId: Long,
        items: List<Map<String, Any?>>,
        art: MutableSet<String>
    ): String {
        val resolver = context.contentResolver
        val existing = HashMap<String, PreviewProgram>()
        var removed = 0
        resolver.query(
            TvContractCompat.buildPreviewProgramsUriForChannel(channelId),
            PreviewProgram.PROJECTION, null, null, null
        )?.use { c ->
            while (c.moveToNext()) {
                val p = PreviewProgram.fromCursor(c)
                val key = p.internalProviderId
                if (key == null || existing.containsKey(key)) {
                    helper.deletePreviewProgram(p.id)
                    removed++
                } else {
                    existing[key] = p
                }
            }
        }
        var added = 0
        var updated = 0
        items.forEachIndexed { i, sent ->
            val key = sent["key"] as? String ?: return@forEachIndexed

            val m = LauncherArt.withArt(context, sent, art)

            val b = PreviewProgram.Builder().setChannelId(channelId).setWeight(items.size - i)
            fill(b, m, key)
            val wanted = b.build()
            val old = existing.remove(key)
            if (old == null) {
                if (helper.publishPreviewProgram(wanted) > 0) added++
            } else if (old.hasAnyUpdatedValues(wanted)) {
                resolver.update(
                    TvContractCompat.buildPreviewProgramUri(old.id),
                    wanted.toContentValues(), null, null
                )
                updated++
            }
        }
        for (p in existing.values) {
            helper.deletePreviewProgram(p.id)
            removed++
        }
        return "${items.size} (+$added ~$updated -$removed)"
    }

    private fun cardLink(key: String, version: String?): Uri {
        val builder = Uri.Builder().scheme(scheme).authority(HOST).path("open")
            .appendQueryParameter("k", key)
        if (version != null) builder.appendQueryParameter("v", version)
        val data = builder.build()
        val intent = Intent(Intent.ACTION_VIEW, data)
            .setComponent(ComponentName(context, MainActivity::class.java))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        return Uri.parse(intent.toUri(Intent.URI_INTENT_SCHEME))
    }

    private fun appLink(): Uri {
        val intent = Intent(Intent.ACTION_MAIN)
            .setComponent(ComponentName(context, MainActivity::class.java))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return Uri.parse(intent.toUri(Intent.URI_INTENT_SCHEME))
    }

    private fun appLogo(): Bitmap {
        val icon = context.packageManager.getApplicationIcon(context.packageName)
        val size = 256
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        icon.setBounds(0, 0, size, size)
        icon.draw(Canvas(bitmap))
        return bitmap
    }

    private fun long(v: Any?): Long? = (v as? Number)?.toLong()
    private fun int(v: Any?): Int? = (v as? Number)?.toInt()
}
