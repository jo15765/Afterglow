// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import android.content.Context
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.LibraryResult
import androidx.media3.session.MediaConstants
import androidx.media3.session.MediaLibraryService.LibraryParams
import androidx.media3.session.MediaLibraryService.MediaLibrarySession
import androidx.media3.session.MediaSession
import androidx.media3.session.SessionError
import com.github.dart_lang.jni.JniPlugin
import com.github.dart_lang.jni_flutter.JniFlutterPlugin
import com.google.common.collect.ImmutableList
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.SettableFuture
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugins.sharedpreferences.SharedPreferencesPlugin

@OptIn(UnstableApi::class)
class MusicCarLibrary(private val service: MusicService) : MediaLibrarySession.Callback {

    private val searches = object : LinkedHashMap<String, List<MediaItem>>(8, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, List<MediaItem>>?) =
            size > 6
    }

    override fun onGetLibraryRoot(
        session: MediaLibrarySession,
        browser: MediaSession.ControllerInfo,
        params: LibraryParams?,
    ): ListenableFuture<LibraryResult<MediaItem>> {

        if (params?.isRecent == true) {
            return Futures.immediateFuture(LibraryResult.ofError(SessionError.ERROR_NOT_SUPPORTED))
        }
        Log.i(TAG, "car: ${browser.packageName} opened V-Musik")

        MusicBrain.ensure(service)
        val style = Bundle().apply {
            putInt(
                MediaConstants.EXTRAS_KEY_CONTENT_STYLE_BROWSABLE,
                MediaConstants.EXTRAS_VALUE_CONTENT_STYLE_GRID_ITEM,
            )
            putInt(
                MediaConstants.EXTRAS_KEY_CONTENT_STYLE_PLAYABLE,
                MediaConstants.EXTRAS_VALUE_CONTENT_STYLE_LIST_ITEM,
            )
        }
        return Futures.immediateFuture(
            LibraryResult.ofItem(
                folder(MusicCarIds.ROOT, "V-Musik"),
                LibraryParams.Builder().setExtras(style).build(),
            ),
        )
    }

    override fun onSubscribe(
        session: MediaLibrarySession,
        browser: MediaSession.ControllerInfo,
        parentId: String,
        params: LibraryParams?,
    ): ListenableFuture<LibraryResult<Void>> = Futures.immediateFuture(LibraryResult.ofVoid())

    override fun onGetItem(
        session: MediaLibrarySession,
        browser: MediaSession.ControllerInfo,
        mediaId: String,
    ): ListenableFuture<LibraryResult<MediaItem>> = Futures.immediateFuture(
        if (MusicCarIds.isFolder(mediaId)) {
            LibraryResult.ofItem(folder(mediaId, null), null)
        } else {
            LibraryResult.ofError(SessionError.ERROR_BAD_VALUE)
        },
    )

    override fun onGetChildren(
        session: MediaLibrarySession,
        browser: MediaSession.ControllerInfo,
        parentId: String,
        page: Int,
        pageSize: Int,
        params: LibraryParams?,
    ): ListenableFuture<LibraryResult<ImmutableList<MediaItem>>> {
        val result = SettableFuture.create<LibraryResult<ImmutableList<MediaItem>>>()
        MusicLink.car("children", parentId, LIST_WAIT_MS) { raw ->
            result.set(
                if (raw == null) {
                    LibraryResult.ofError(SessionError.ERROR_UNKNOWN)
                } else {
                    LibraryResult.ofItemList(MusicCarIds.page(items(raw), page, pageSize), params)
                },
            )
        }
        return result
    }

    override fun onSearch(
        session: MediaLibrarySession,
        browser: MediaSession.ControllerInfo,
        query: String,
        params: LibraryParams?,
    ): ListenableFuture<LibraryResult<Void>> {
        MusicLink.car("search", query, LIST_WAIT_MS) { raw ->
            val found = items(raw)
            searches[query] = found
            session.notifySearchResultChanged(browser, query, found.size, params)
        }
        return Futures.immediateFuture(LibraryResult.ofVoid())
    }

    override fun onGetSearchResult(
        session: MediaLibrarySession,
        browser: MediaSession.ControllerInfo,
        query: String,
        page: Int,
        pageSize: Int,
        params: LibraryParams?,
    ): ListenableFuture<LibraryResult<ImmutableList<MediaItem>>> = Futures.immediateFuture(
        LibraryResult.ofItemList(MusicCarIds.page(searches[query].orEmpty(), page, pageSize), params),
    )

    override fun onSetMediaItems(
        mediaSession: MediaSession,
        controller: MediaSession.ControllerInfo,
        mediaItems: MutableList<MediaItem>,
        startIndex: Int,
        startPositionMs: Long,
    ): ListenableFuture<MediaSession.MediaItemsWithStartPosition> {
        val asked = mediaItems.getOrNull(if (startIndex in mediaItems.indices) startIndex else 0)
        val id = asked?.mediaId?.takeUnless { it.isEmpty() || it == MediaItem.DEFAULT_MEDIA_ID }
        val query = asked?.requestMetadata?.searchQuery?.toString()
        Log.i(TAG, "car: ${controller.packageName} plays ${id ?: "search \"${query.orEmpty()}\""}")
        MusicLink.car("play", mapOf("id" to id, "query" to query), PLAY_WAIT_MS) {}
        return Futures.immediateFailedFuture(UnsupportedOperationException("V-Musik's Dart plays it"))
    }

    override fun onPlaybackResumption(
        mediaSession: MediaSession,
        controller: MediaSession.ControllerInfo,
        isForPlayback: Boolean,
    ): ListenableFuture<MediaSession.MediaItemsWithStartPosition> {
        if (!isForPlayback) return Futures.immediateFailedFuture(UnsupportedOperationException())
        val done = SettableFuture.create<MediaSession.MediaItemsWithStartPosition>()
        MusicLink.car("resume", null, PLAY_WAIT_MS) {
            done.setException(UnsupportedOperationException("V-Musik's Dart resumed it"))
        }
        return done
    }

    private fun items(raw: Any?): List<MediaItem> =
        (raw as? List<*>).orEmpty().mapNotNull { (it as? Map<*, *>)?.let(::item) }

    private fun item(m: Map<*, *>): MediaItem? {
        val id = m["id"] as? String ?: return null
        val playable = m["playable"] == true
        val meta = MediaMetadata.Builder()
            .setTitle(m["title"] as? String)

            .setArtist(m["subtitle"] as? String)
            .setArtworkUri((m["art"] as? String)?.let { MusicArtProvider.uriFor(service, it) })
            .setIsPlayable(playable)
            .setIsBrowsable(!playable)
            .setMediaType(
                if (playable) MediaMetadata.MEDIA_TYPE_MUSIC else MediaMetadata.MEDIA_TYPE_PLAYLIST,
            )
            .build()
        return MediaItem.Builder().setMediaId(id).setMediaMetadata(meta).build()
    }

    private fun folder(id: String, title: String?): MediaItem = MediaItem.Builder()
        .setMediaId(id)
        .setMediaMetadata(
            MediaMetadata.Builder()
                .setTitle(title)
                .setIsBrowsable(true)
                .setIsPlayable(false)
                .setMediaType(MediaMetadata.MEDIA_TYPE_FOLDER_MIXED)
                .build(),
        )
        .build()

    companion object {
        private const val TAG = MusicService.TAG

        const val LIST_WAIT_MS = 25_000L
        const val PLAY_WAIT_MS = 30_000L
    }
}

object MusicCarIds {
    const val ROOT = "root"

    fun isFolder(id: String) = id.isNotEmpty() && !id.startsWith("s|")

    fun <T> page(items: List<T>, page: Int, pageSize: Int): ImmutableList<T> {
        if (page < 0 || pageSize <= 0) return ImmutableList.of()
        val from = page.toLong() * pageSize
        if (from >= items.size) return ImmutableList.of()
        val to = minOf(items.size.toLong(), from + pageSize)
        return ImmutableList.copyOf(items.subList(from.toInt(), to.toInt()))
    }
}

@OptIn(UnstableApi::class)
object MusicBrain {
    private const val TAG = MusicService.TAG

    private const val IDLE_MS = 10 * 60_000L

    private const val CAR_GONE_MS = 60_000L

    private val main = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null

    @Volatile
    var browsing = false
        private set

    val running: Boolean get() = engine != null

    fun bound(on: Boolean) {
        browsing = on
        Log.i(TAG, if (on) "car: a media browser connected" else "car: the media browsers left")
        if (!on) later(CAR_GONE_MS)
    }

    fun ensure(context: Context) {
        val app = context.applicationContext
        if (Looper.myLooper() != Looper.getMainLooper()) {
            main.post { ensure(app) }
            return
        }
        if (engine != null || MusicLink.connected) return
        try {
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(app)
            loader.ensureInitializationComplete(app, null)

            val started = FlutterEngine(app, null, false)
            started.plugins.add(SharedPreferencesPlugin())
            started.plugins.add(JniPlugin())
            started.plugins.add(JniFlutterPlugin())
            engine = started
            val messenger = started.dartExecutor.binaryMessenger
            MusicLink.connect(messenger, app, headless = true)

            SecretBox.connect(app, messenger)
            started.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(
                    loader.findAppBundlePath(),
                    "package:nox_iptv/services/music/music_car.dart",
                    "musicCarMain",
                ),
            )
            Log.i(TAG, "car: V-Musik's own Dart started (the app isn't open)")
        } catch (e: Exception) {
            Log.w(TAG, "car: V-Musik's own Dart didn't start", e)
            drop()
        }
    }

    fun appStarting() {
        if (engine == null) return
        Log.i(TAG, "car: the app opened, its Dart takes V-Musik over")
        drop()
    }

    fun playing(on: Boolean) {
        if (on) main.removeCallbacks(idle) else later(IDLE_MS)
    }

    fun serviceGone() = drop()

    private fun later(ms: Long) {
        main.removeCallbacks(idle)
        if (engine != null) main.postDelayed(idle, ms)
    }

    private val idle = Runnable {
        if (engine == null || browsing || MusicLink.playing) return@Runnable
        Log.i(TAG, "car: gone and the music paused: V-Musik's own Dart saves the queue and goes")
        MusicLink.car("save", null, 5_000) {
            drop()
            MusicLink.stopMusic()
        }
    }

    private fun drop() {
        main.removeCallbacks(idle)
        val gone = engine ?: return
        engine = null
        MusicLink.forget(gone.dartExecutor.binaryMessenger)
        gone.destroy()
    }
}
