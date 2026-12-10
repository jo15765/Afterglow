// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import android.content.Context
import android.content.Intent
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Dart's MusicPlayer <-> [MusicService] (MethodChannel `vespertv/music`).
 *
 * Dart -> here: setQueue, insert, remove, move, skipTo, play, pause, seek, repeat, levelling,
 * state, stop, queue; the sound settings (equalizer, outputs, watchOutputs, output). Here -> Dart:
 * `resolve` (a song's address, asked from the player's loading thread), `event` (song changes,
 * playing / paused, errors, a tick a second while playing) and `outputs` (devices came or went).
 *
 * Android Auto (2026-12-06): `vespertv/music_car` carries the car's questions to Dart's MusicCar
 * ([car]: children, search, play, resume, save). Its "ready" says that Dart listens on both channels
 * (it has taken over MusicService's queue, if one plays): events and lookups wait for it. The Dart
 * is the app's ([connect] from MainActivity) or V-Musik's own while the app is closed ([MusicBrain]).
 */
@OptIn(UnstableApi::class)
object MusicLink {
    data class Answer(val url: String, val volume: Float)

    @Volatile
    private var service: MusicService? = null
    private var channel: MethodChannel? = null
    private var carChannel: MethodChannel? = null
    private var messenger: BinaryMessenger? = null

    /** Dart listens on both channels (MusicCar's "ready"). */
    @Volatile
    private var ready = false

    /** Asks waiting for a Dart that's ready: the car's, and song lookups between two Darts. */
    private val readyWaiting = mutableListOf<Runnable>()

    /** A Dart is attached (the app's or V-Musik's own). */
    val connected: Boolean get() = channel != null

    val playing: Boolean get() = service?.player?.isPlaying == true
    private var appContext: Context? = null
    private val main = Handler(Looper.getMainLooper())

    /**
     * V-Musik settings > Sound > Output: the picked device's key (MusicOutputs), null = the
     * system's choice. Kept here, so a service started later (or again) plays there too.
     */
    @Volatile
    var outputKey: String? = null
        private set

    /** Tells Dart when outputs come and go, while Dart wants to know. */
    private var outputsWatch: AudioDeviceCallback? = null

    /** Commands sent before the service came up (it starts on the first queue). */
    private val waiting = mutableListOf<(MusicService) -> Unit>()

    /**
     * A Dart attaches: the app's (MainActivity, which takes V-Musik over from V-Musik's own) or
     * V-Musik's own ([headless], MusicBrain).
     */
    fun connect(messenger: BinaryMessenger, context: Context, headless: Boolean = false) {
        appContext = context.applicationContext
        if (!headless) MusicBrain.appStarting()
        this.messenger = messenger
        ready = false
        channel = MethodChannel(messenger, "vespertv/music").also { ch ->
            ch.setMethodCallHandler { call, result ->
                try {
                    handle(call, result)
                } catch (e: Exception) {
                    Log.w(MusicService.TAG, "music ${call.method} failed", e)
                    result.error("music", e.message, null)
                }
            }
        }
        carChannel = MethodChannel(messenger, "vespertv/music_car").also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "browsing" -> result.success(MusicBrain.browsing)
                    "ready" -> {
                        result.success(null)
                        if (this.messenger !== messenger) return@setMethodCallHandler
                        ready = true
                        val asks = readyWaiting.toList()
                        readyWaiting.clear()
                        asks.forEach { it.run() }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    /**
     * The app's Flutter engine is going (a full exit): no one is left to find songs, so the music
     * stops. A car browsing V-Musik keeps it: V-Musik's own Dart takes over (MusicBrain).
     */
    fun disconnect() {
        dropChannels()
        waiting.clear()
        watchOutputs(false)
        val context = appContext
        if (MusicBrain.browsing && context != null) {
            Log.i(MusicService.TAG, "car: the app closed while a car browses: V-Musik's own Dart takes over")
            main.post { MusicBrain.ensure(context) }
        } else {
            service?.stopMusic()
        }
    }

    fun stopMusic() {
        waiting.clear()
        service?.stopMusic()
    }

    /** V-Musik's own Dart is going ([messenger] is its engine's). */
    fun forget(messenger: BinaryMessenger) {
        if (this.messenger === messenger) dropChannels()
    }

    private fun dropChannels() {
        channel?.setMethodCallHandler(null)
        channel = null
        carChannel?.setMethodCallHandler(null)
        carChannel = null
        messenger = null
        ready = false
    }

    /**
     * Asks Dart's MusicCar ([method]: children, search, play, resume, save). No Dart ready yet:
     * waits for one (starting V-Musik's own when the app isn't open). [done] runs on the main
     * thread, with null when Dart didn't answer within [timeoutMs].
     */
    fun car(method: String, args: Any?, timeoutMs: Long, done: (Any?) -> Unit) {
        if (Looper.myLooper() != Looper.getMainLooper()) {
            main.post { car(method, args, timeoutMs, done) }
            return
        }
        var finished = false
        var send: Runnable? = null
        val finish = { value: Any? ->
            if (!finished) {
                finished = true
                send?.let { readyWaiting.remove(it) }
                done(value)
            }
        }
        send = Runnable {
            val ch = carChannel
            if (ch == null) {
                finish(null)
                return@Runnable
            }
            ch.invokeMethod(method, args, object : MethodChannel.Result {
                override fun success(result: Any?) = finish(result)

                override fun error(code: String, message: String?, details: Any?) {
                    Log.w(MusicService.TAG, "car: $method failed in Dart: $message")
                    finish(null)
                }

                override fun notImplemented() = finish(null)
            })
        }
        main.postDelayed({
            if (!finished) Log.w(MusicService.TAG, "car: $method, no answer in $timeoutMs ms")
            finish(null)
        }, timeoutMs)
        if (carChannel != null && ready) {
            send.run()
        } else {
            readyWaiting += send
            appContext?.let { MusicBrain.ensure(it) }
        }
    }

    private fun watchOutputs(on: Boolean) {
        val audio = appContext?.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        outputsWatch?.let { audio.unregisterAudioDeviceCallback(it) }
        outputsWatch = null
        if (!on) return
        val watch = object : AudioDeviceCallback() {
            override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>?) = sendOutputs()

            override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>?) = sendOutputs()
        }
        outputsWatch = watch
        // Android calls it once at once with every device: Dart gets the list then too.
        audio.registerAudioDeviceCallback(watch, main)
    }

    private fun sendOutputs() {
        val context = appContext ?: return
        val list = MusicOutputs.describe(context, outputKey)
        main.post { channel?.invokeMethod("outputs", list) }
    }

    fun serviceReady(s: MusicService) {
        service = s
        // A car may have started the process (no Dart attached yet): asks can start V-Musik's own.
        if (appContext == null) appContext = s.applicationContext
        val queued = waiting.toList()
        waiting.clear()
        queued.forEach { it(s) }
        send(s.state("ready"))
    }

    fun serviceGone(s: MusicService) {
        if (service === s) service = null
        send(mapOf("kind" to "stopped"))
    }

    /**
     * Runs [block] on the service. Not up yet: a command that starts it (a queue) waits for it,
     * and so does any command sent while that start is on its way (`waiting` not empty), in
     * order: Dart sends the repeat mode, levelling and "End of this song" right after the first
     * queue, and a radio's songs can come before a slow box's service is up. They were dropped
     * (Repeat on but not repeating; Next doing nothing). With nothing starting, a command that
     * doesn't start the service (a pause with no music) is dropped.
     */
    private fun withService(start: Boolean, block: (MusicService) -> Unit) {
        service?.let { return block(it) }
        val starting = waiting.isNotEmpty()
        if (!start && !starting) return
        waiting += block
        if (!starting) {
            val context = appContext ?: run {
                waiting.clear()
                return
            }
            try {
                context.startService(Intent(context, MusicService::class.java))
            } catch (e: IllegalStateException) {
                // Android 8+ refuses a start from the background: Dart tries again on the next tap.
                Log.w(MusicService.TAG, "music service refused to start", e)
                waiting.clear()
                send(mapOf("kind" to "stopped", "error" to "start refused"))
            }
        }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setQueue" -> {
                val items = songs(call.argument<List<Map<String, Any?>>>("songs"))
                val index = call.argument<Int>("index") ?: 0
                val position = (call.argument<Number>("positionMs") ?: 0).toLong()
                val play = call.argument<Boolean>("play") ?: true
                withService(start = true) { s ->
                    s.player.setMediaItems(items, index.coerceIn(0, maxOf(0, items.size - 1)), position)
                    s.player.prepare()
                    s.player.playWhenReady = play
                }
                result.success(null)
            }
            "insert" -> {
                val items = songs(call.argument<List<Map<String, Any?>>>("songs"))
                val at = call.argument<Int>("index") ?: 0
                withService(start = false) { s ->
                    s.player.addMediaItems(at.coerceIn(0, s.player.mediaItemCount), items)
                }
                result.success(null)
            }
            "remove" -> {
                val from = call.argument<Int>("from") ?: 0
                val to = call.argument<Int>("to") ?: 0
                withService(start = false) { s ->
                    val count = s.player.mediaItemCount
                    if (from < to && from < count) s.player.removeMediaItems(from, minOf(to, count))
                }
                result.success(null)
            }
            "move" -> {
                val from = call.argument<Int>("from") ?: 0
                val to = call.argument<Int>("to") ?: 0
                withService(start = false) { s ->
                    val count = s.player.mediaItemCount
                    if (from in 0 until count && to in 0 until count) s.player.moveMediaItem(from, to)
                }
                result.success(null)
            }
            "skipTo" -> {
                val index = call.argument<Int>("index") ?: 0
                val position = (call.argument<Number>("positionMs") ?: 0).toLong()
                withService(start = false) { s ->
                    if (index in 0 until s.player.mediaItemCount) {
                        s.player.seekTo(index, position)
                        if (s.player.playbackState == Player.STATE_IDLE) s.player.prepare()
                        s.player.playWhenReady = true
                    }
                }
                result.success(null)
            }
            "play" -> {
                withService(start = false) { s ->
                    if (s.player.playbackState == Player.STATE_IDLE) s.player.prepare()
                    if (s.player.playbackState == Player.STATE_ENDED) {
                        s.player.seekTo(s.player.currentMediaItemIndex, 0)
                    }
                    s.player.play()
                }
                result.success(null)
            }
            "pause" -> {
                withService(start = false) { it.player.pause() }
                result.success(null)
            }
            "seek" -> {
                val position = (call.argument<Number>("positionMs") ?: 0).toLong()
                withService(start = false) { it.player.seekTo(position) }
                result.success(null)
            }
            "retry" -> {
                // After an error: the song is opened again (its address asked again).
                withService(start = false) { s ->
                    s.player.prepare()
                    s.player.playWhenReady = true
                }
                result.success(null)
            }
            "repeat" -> {
                val mode = when (call.argument<String>("mode")) {
                    "all" -> Player.REPEAT_MODE_ALL
                    "one" -> Player.REPEAT_MODE_ONE
                    else -> Player.REPEAT_MODE_OFF
                }
                withService(start = false) { it.player.repeatMode = mode }
                result.success(null)
            }
            "pauseAtEnd" -> {
                val on = call.argument<Boolean>("on") ?: false
                withService(start = false) { it.player.pauseAtEndOfMediaItems = on }
                result.success(null)
            }
            "levelling" -> {
                val on = call.argument<Boolean>("on") ?: true
                withService(start = false) { it.levelling = on }
                result.success(null)
            }
            "state" -> result.success(service?.state("state"))
            // A Dart taking V-Musik over while it plays (the car started it, or the app closed).
            "queue" -> result.success(service?.takeIf { it.player.mediaItemCount > 0 }?.queueState())
            "stop" -> {
                waiting.clear()
                service?.stopMusic()
                result.success(null)
            }
            // The sound settings never start the service: the equalizer reads MusicEq.settings and
            // a service started later applies outputKey itself.
            "equalizer" -> {
                val bands = call.argument<List<Number>>("bands").orEmpty().map { it.toDouble() }
                MusicEq.settings = MusicEqSettings(
                    on = call.argument<Boolean>("on") ?: false,
                    gains = bands.toDoubleArray(),
                    preamp = (call.argument<Number>("preamp") ?: 0).toDouble(),
                )
                result.success(null)
            }
            "outputs" -> result.success(appContext?.let { MusicOutputs.describe(it, outputKey) })
            "watchOutputs" -> {
                watchOutputs(call.argument<Boolean>("on") ?: false)
                result.success(null)
            }
            "output" -> {
                outputKey = call.argument<String>("id")
                service?.applyOutput()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun songs(raw: List<Map<String, Any?>>?): List<MediaItem> = raw.orEmpty().mapNotNull { m ->
        val id = m["id"] as? String ?: return@mapNotNull null
        val meta = MediaMetadata.Builder()
            .setTitle(m["title"] as? String)
            .setArtist(m["artist"] as? String)
            .setAlbumTitle(m["album"] as? String)
            .setArtworkUri((m["art"] as? String)?.let(Uri::parse))
            .setIsPlayable(true)
            .setIsBrowsable(false)
            .build()
        MediaItem.Builder()
            .setMediaId(id)
            .setUri(Uri.parse("${MusicService.SCHEME}://$id"))
            .setMimeType(MimeTypes.APPLICATION_M3U8)
            .setMediaMetadata(meta)
            .build()
    }

    /**
     * Asks Dart for a song's address. Called on the player's loading thread: waits (up to 25 s)
     * while the main thread asks Dart. Between two Darts (the app closing with a car browsing, or
     * opening while the car plays) it waits for the next one to be ready.
     */
    fun resolve(id: String): Answer? {
        if (Looper.myLooper() == Looper.getMainLooper()) return null
        val done = CountDownLatch(1)
        var answer: Answer? = null
        val ask = Runnable {
            val ch = channel
            if (ch == null) {
                done.countDown()
                return@Runnable
            }
            ch.invokeMethod("resolve", id, object : MethodChannel.Result {
                override fun success(result: Any?) {
                    val map = result as? Map<*, *>
                    val url = map?.get("url") as? String
                    if (url != null) {
                        answer = Answer(url, ((map["volume"] as? Number)?.toFloat() ?: 1f).coerceIn(0.05f, 1f))
                    }
                    done.countDown()
                }

                override fun error(code: String, message: String?, details: Any?) = done.countDown()
                override fun notImplemented() = done.countDown()
            })
        }
        main.post {
            when {
                channel != null && ready -> ask.run()
                channel != null || MusicBrain.running || MusicBrain.browsing -> {
                    readyWaiting += ask
                    if (channel == null) appContext?.let { MusicBrain.ensure(it) }
                }
                else -> done.countDown()
            }
        }
        if (!done.await(25, TimeUnit.SECONDS)) Log.w(MusicService.TAG, "no address for $id in 25 s")
        return answer
    }

    /** To Dart once it listens: before that a state is dropped (the next one says it all). */
    fun send(event: Map<String, Any?>) {
        main.post { if (ready) channel?.invokeMethod("event", event) }
    }
}
