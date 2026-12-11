// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.net.Uri
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.ResolvingDataSource
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.session.MediaLibraryService
import androidx.media3.session.MediaSession
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap

@OptIn(UnstableApi::class)
class MusicService : MediaLibraryService() {
    private var session: MediaLibraryService.MediaLibrarySession? = null
    lateinit var player: ExoPlayer
        private set
    private val main = Handler(Looper.getMainLooper())

    private val gains = ConcurrentHashMap<String, Float>()

    var levelling = true
        set(value) {
            field = value
            applyGain()
        }

    override fun onCreate() {
        super.onCreate()
        val http = DefaultHttpDataSource.Factory()
            .setUserAgent(USER_AGENT)
            .setConnectTimeoutMs(10_000)
            .setReadTimeoutMs(15_000)
            .setAllowCrossProtocolRedirects(true)
        val songs = ResolvingDataSource.Factory(http) { spec -> resolve(spec) }

        player = ExoPlayer.Builder(this, MusicRenderers(this, MusicEqualizerProcessor()))
            .setMediaSourceFactory(DefaultMediaSourceFactory(this).setDataSourceFactory(songs))
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(C.USAGE_MEDIA)
                    .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
                    .build(),
                 true,
            )
            .setHandleAudioBecomingNoisy(true)
            .setWakeMode(C.WAKE_MODE_NETWORK)
            .build()
        player.addListener(events)
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
                .putExtra(EXTRA_OPEN, "music"),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        session = MediaLibraryService.MediaLibrarySession.Builder(this, player, MusicCarLibrary(this))
            .setId("vmusik")
            .setSessionActivity(open)
            .build()

            .also { addSession(it) }
        applyOutput()
        (getSystemService(Context.AUDIO_SERVICE) as? AudioManager)
            ?.registerAudioDeviceCallback(devices, main)
        MusicLink.serviceReady(this)
    }

    fun applyOutput() {
        if (!::player.isInitialized) return
        player.setPreferredAudioDevice(MusicOutputs.find(this, MusicLink.outputKey))
    }

    private val devices = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>?) = applyOutput()

        override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>?) = applyOutput()
    }

    override fun onGetSession(
        controllerInfo: MediaSession.ControllerInfo,
    ): MediaLibraryService.MediaLibrarySession? = session

    override fun onBind(intent: Intent?): IBinder? {
        if (intent?.action == BROWSER) MusicBrain.bound(true)
        return super.onBind(intent)
    }

    override fun onRebind(intent: Intent?) {
        super.onRebind(intent)
        if (intent?.action == BROWSER) MusicBrain.bound(true)
    }

    override fun onUnbind(intent: Intent?): Boolean {
        val again = super.onUnbind(intent)
        if (intent?.action != BROWSER) return again
        MusicBrain.bound(false)
        return true
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        super.onStartCommand(intent, flags, startId)
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        if (MusicBrain.browsing) return
        stopMusic()
    }

    override fun onDestroy() {
        main.removeCallbacksAndMessages(null)
        MusicBrain.serviceGone()
        (getSystemService(Context.AUDIO_SERVICE) as? AudioManager)?.unregisterAudioDeviceCallback(devices)
        MusicLink.serviceGone(this)
        session?.let {
            it.player.release()
            it.release()
        }
        session = null
        super.onDestroy()
    }

    fun stopMusic() {
        player.stop()
        player.clearMediaItems()
        stopSelf()
    }

    private fun resolve(spec: DataSpec): DataSpec {
        if (spec.uri.scheme != SCHEME) return spec
        val id = spec.uri.host ?: throw IOException("V-Musik: no song id in ${spec.uri}")
        val answer = MusicLink.resolve(id)
            ?: throw IOException("V-Musik: no address for $id")
        gains[id] = answer.volume
        main.post { applyGain() }
        return spec.withUri(Uri.parse(answer.url))
    }

    private fun applyGain() {
        if (!::player.isInitialized) return
        val id = player.currentMediaItem?.mediaId
        player.volume = if (levelling && id != null) gains[id] ?: 1f else 1f
    }

    private val ticker = object : Runnable {
        override fun run() {
            MusicLink.send(state("tick"))
            if (player.isPlaying) main.postDelayed(this, 1000)
        }
    }

    private val events = object : Player.Listener {
        override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
            applyGain()
            MusicLink.send(state("song"))
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            main.removeCallbacks(ticker)
            if (isPlaying) main.postDelayed(ticker, 1000)
            MusicLink.send(state("playing"))
            MusicBrain.playing(isPlaying)
        }

        override fun onPlaybackStateChanged(playbackState: Int) {
            MusicLink.send(state("state"))
        }

        override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
            MusicLink.send(state("playWhenReady"))
        }

        override fun onPlayerError(error: PlaybackException) {
            Log.w(TAG, "song ${player.currentMediaItem?.mediaId} failed: ${error.errorCodeName}", error)
            MusicLink.send(state("error") + mapOf(
                "error" to "${error.errorCodeName}: ${error.cause?.message ?: error.message}",
            ))
        }

        override fun onRepeatModeChanged(repeatMode: Int) {
            MusicLink.send(state("repeat"))
        }
    }

    fun state(kind: String): Map<String, Any?> = mapOf(
        "kind" to kind,
        "index" to player.currentMediaItemIndex,
        "id" to player.currentMediaItem?.mediaId,
        "count" to player.mediaItemCount,
        "playing" to player.isPlaying,
        "playWhenReady" to player.playWhenReady,
        "state" to player.playbackState,
        "positionMs" to player.currentPosition,
        "durationMs" to player.duration.takeIf { it != C.TIME_UNSET },
        "bufferedMs" to player.bufferedPosition,
        "repeat" to player.repeatMode,
    )

    fun queueState(): Map<String, Any?> = state("queue") + mapOf(
        "songs" to (0 until player.mediaItemCount).map { i ->
            val item = player.getMediaItemAt(i)
            val meta = item.mediaMetadata
            mapOf(
                "id" to item.mediaId,
                "title" to meta.title?.toString(),
                "artist" to meta.artist?.toString(),
                "album" to meta.albumTitle?.toString(),
                "art" to meta.artworkUri?.toString(),
            )
        },
    )

    companion object {
        const val TAG = "VMusik"

        const val BROWSER = android.service.media.MediaBrowserService.SERVICE_INTERFACE
        const val SCHEME = "vmusik"
        const val EXTRA_OPEN = "vespertv_open"
        const val USER_AGENT = "VesperTV V-Musik"
    }
}

@OptIn(UnstableApi::class)
private class MusicRenderers(context: Context, private val equalizer: AudioProcessor) :
    DefaultRenderersFactory(context) {
    override fun buildAudioSink(
        context: Context,
        enableFloatOutput: Boolean,
        enableAudioOutputPlaybackParameters: Boolean,
    ): AudioSink = DefaultAudioSink.Builder(context)
        .setEnableFloatOutput(enableFloatOutput)
        .setEnableAudioOutputPlaybackParameters(enableAudioOutputPlaybackParameters)
        .setAudioProcessors(arrayOf(equalizer))
        .build()
}
