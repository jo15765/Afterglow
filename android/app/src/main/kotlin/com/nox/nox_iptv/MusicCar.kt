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

/**
 * V-Musik in Android Auto (owner, 2026-12-06: "do what must be done"): the lists the car shows
 * (Quick picks, Liked songs, Playlists, Recent), its search, and "play X" by voice. MusicService's
 * session is a media library for it; Android Auto browses it as a media browser.
 *
 * The lists and what to play are Dart's ([MusicLink.car] -> MusicCar, lib/services/music/music_car.dart):
 * the app's Dart while the app runs, V-Musik's own ([MusicBrain]) while it's closed.
 *
 * A song the car picks is never handed back to media3: Dart's MusicPlayer starts it (its queue, its
 * radio) and sends the queue down as it does for a tap in the app. media3 leaves the player alone when
 * [onSetMediaItems] / [onPlaybackResumption] fail ("the session is free to ignore these requests",
 * MediaSessionLegacyStub.handleMediaRequest, media3 1.9.2).
 */
@OptIn(UnstableApi::class)
class MusicCarLibrary(private val service: MusicService) : MediaLibrarySession.Callback {
    /** The last searches' songs, by query, for the car's next page. */
    private val searches = object : LinkedHashMap<String, List<MediaItem>>(8, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, List<MediaItem>>?) =
            size > 6
    }

    override fun onGetLibraryRoot(
        session: MediaLibrarySession,
        browser: MediaSession.ControllerInfo,
        params: LibraryParams?,
    ): ListenableFuture<LibraryResult<MediaItem>> {
        // Android's "resume" card after a restart asks for the last song: not offered (V-Musik's
        // queue is Dart's, and that card would start the app's process at every boot).
        if (params?.isRecent == true) {
            return Futures.immediateFuture(LibraryResult.ofError(SessionError.ERROR_NOT_SUPPORTED))
        }
        Log.i(TAG, "car: ${browser.packageName} opened V-Musik")
        // Dart warms up while the car draws its tabs (the app closed: V-Musik's own Dart).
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

    /**
     * Any list may be followed. media3's default asks [onGetItem] for a browsable item first, and a
     * playlist's title is Dart's: a refused subscription left the car's list empty.
     */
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

    /** A song picked in the car's list, or "play X" by voice (a search query, no id). */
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

    /**
     * Play pressed with nothing loaded (the car's play button after a restart): Dart plays V-Musik's
     * last queue first, then media3 presses play on what it loaded.
     */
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
            // Android Auto's second line (media3 takes the artist when there's no display title).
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

        /** A list from Dart: V-Musik's own Dart starting, then YouTube Music answering. */
        const val LIST_WAIT_MS = 25_000L
        const val PLAY_WAIT_MS = 30_000L
    }
}

/** The car's ids (Dart makes them, lib/services/music/music_car.dart): lists and songs. */
object MusicCarIds {
    const val ROOT = "root"

    /** A list the car opens (the root, a tab, a playlist); a song is "s|<list>|<n>|<videoId>". */
    fun isFolder(id: String) = id.isNotEmpty() && !id.startsWith("s|")

    /**
     * media3's [page] of [pageSize] ([Int.MAX_VALUE] = the whole list). It refuses a page longer
     * than asked (MediaLibrarySessionImpl.verifyResultItems).
     */
    fun <T> page(items: List<T>, page: Int, pageSize: Int): ImmutableList<T> {
        if (page < 0 || pageSize <= 0) return ImmutableList.of()
        val from = page.toLong() * pageSize
        if (from >= items.size) return ImmutableList.of()
        val to = minOf(items.size.toLong(), from + pageSize)
        return ImmutableList.copyOf(items.subList(from.toInt(), to.toInt()))
    }
}

/**
 * V-Musik's own Dart for Android Auto: a car browses and plays V-Musik while the app is closed, and
 * V-Musik's queue, lists and song lookups are Dart's (MusicPlayer, MusicCar). With no Dart attached
 * to [MusicLink], this starts a small Flutter engine of its own on `musicCarMain`
 * (lib/services/music/music_car.dart), as ContentUpdateWorker does for closed-app updates.
 *
 * One Dart answers at a time. The app opening takes over ([appStarting]: this engine goes and the
 * app's Dart adopts MusicService's queue as it plays); the app closing while a car browses starts
 * this one ([MusicLink.disconnect]), which adopts it the same way. No car and no music for a while:
 * the queue is saved and this engine goes ([idle]).
 */
@OptIn(UnstableApi::class)
object MusicBrain {
    private const val TAG = MusicService.TAG

    /** No car and the music paused this long: V-Musik's own Dart saves the queue and goes. */
    private const val IDLE_MS = 10 * 60_000L

    /** The car went: a minute first (a dropped connection comes back). */
    private const val CAR_GONE_MS = 60_000L

    private val main = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null

    /** A car (Android Auto, or another app's media browser) is bound to V-Musik's browser service. */
    @Volatile
    var browsing = false
        private set

    val running: Boolean get() = engine != null

    /** MusicService's browser binding: Android Auto connects / leaves (onBind / onUnbind). */
    fun bound(on: Boolean) {
        browsing = on
        Log.i(TAG, if (on) "car: a media browser connected" else "car: the media browsers left")
        if (!on) later(CAR_GONE_MS)
    }

    /** Some Dart answers V-Musik: the app's, else V-Musik's own (started here). */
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
            // Only the plugins the music needs: the settings file, and the folders (path_provider
            // goes through JNI, as in ContentUpdateWorker).
            val started = FlutterEngine(app, null, false)
            started.plugins.add(SharedPreferencesPlugin())
            started.plugins.add(JniPlugin())
            started.plugins.add(JniFlutterPlugin())
            engine = started
            val messenger = started.dartExecutor.binaryMessenger
            MusicLink.connect(messenger, app, headless = true)
            // The YouTube Music sign-in's sealed file (ytm_account.dart).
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

    /** The app's Flutter engine is coming up: its Dart takes V-Musik over. */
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

    /**
     * Dart saves the queue first, then this engine goes and the music stops (stopping first ended
     * MusicService, and so this engine, before Dart had answered).
     */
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
