// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import android.content.ComponentName
import android.content.Context
import android.media.MediaMetadata
import android.media.browse.MediaBrowser
import android.media.session.MediaController
import android.media.session.PlaybackState
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log

class VlcProgressWatch(private val context: Context, title: String?) {
    companion object {
        private const val TAG = "VesperExternalPlayer"
        private const val SERVICE = "org.videolan.vlc.PlaybackService"
        private const val CONNECT_DELAY_MS = 2500L
        private const val POLL_MS = 2000L
    }

    private val main = Handler(Looper.getMainLooper())
    private val wanted = title?.let { normalize(Uri.decode(it)) }?.takeIf { it.isNotEmpty() }
    private var browser: MediaBrowser? = null
    private var controller: MediaController? = null
    private var finished = false
    private var reconnects = 0
    private var connected = false

    private var refused = false

    private var ours = false
    private var sawTitle = false
    private var firstTitle: String? = null
    private var lastState: PlaybackState? = null
    private var positionMs = -1L
    private var durationMs = -1L

    private val callback = object : MediaController.Callback() {
        override fun onMetadataChanged(metadata: MediaMetadata?) = noteMetadata(metadata)
        override fun onPlaybackStateChanged(state: PlaybackState?) = noteState(state)
        override fun onSessionDestroyed() {
            settle()
            Log.i(TAG, "VLC session ended at ${positionMs / 1000} s")
        }
    }

    private val poll = object : Runnable {
        override fun run() {
            if (finished) return
            controller?.let { noteState(it.playbackState) }
            main.postDelayed(this, POLL_MS)
        }
    }

    fun start() {
        main.postDelayed({ connect() }, CONNECT_DELAY_MS)
    }

    private fun connect() {
        if (finished) return
        val b = MediaBrowser(context, ComponentName(VLC_PACKAGE, SERVICE),
            object : MediaBrowser.ConnectionCallback() {
                override fun onConnected() {
                    if (finished) return
                    connected = true
                    refused = false
                    val token = browser?.sessionToken ?: return
                    val c = MediaController(context, token)
                    controller = c
                    c.registerCallback(callback, main)
                    noteMetadata(c.metadata)
                    noteState(c.playbackState)
                    main.removeCallbacks(poll)
                    main.postDelayed(poll, POLL_MS)
                    Log.i(TAG, "VLC session followed (ours=$ours)")
                }

                override fun onConnectionSuspended() {
                    settle()
                    detach()
                    retry("suspended")
                }

                override fun onConnectionFailed() {
                    if (!connected) refused = true
                    retry("refused")
                }
            }, null)
        browser = b
        try {
            b.connect()
        } catch (e: Exception) {
            Log.w(TAG, "VLC session: ${e.javaClass.simpleName}")
        }
    }

    private fun retry(why: String) {
        if (finished) return
        if (reconnects++ >= 3) {
            Log.i(TAG, "VLC session $why, gave up")
            return
        }
        Log.i(TAG, "VLC session $why, again in 3 s")
        main.postDelayed({ connect() }, 3000L)
    }

    private fun noteMetadata(metadata: MediaMetadata?) {
        if (metadata == null) return
        val title = metadata.getString(MediaMetadata.METADATA_KEY_TITLE)
            ?: metadata.getText(MediaMetadata.METADATA_KEY_DISPLAY_TITLE)?.toString()
        val shown = title?.let { normalize(it) }

        if (!sawTitle && shown != null) {
            sawTitle = true
            firstTitle = shown
        }
        val was = ours

        if (was) settle()
        ours = matches(title) || (shown != null && shown == firstTitle)
        if (ours) {
            val length = metadata.getLong(MediaMetadata.METADATA_KEY_DURATION)
            if (length > 0) durationMs = length
        }
        if (ours != was) lastState = null
    }

    private fun noteState(state: PlaybackState?) {
        if (state == null) return
        settle()
        lastState = if (ours && state.state in setOf(
                PlaybackState.STATE_PLAYING, PlaybackState.STATE_PAUSED, PlaybackState.STATE_BUFFERING)
        ) state else null
        settle()
    }

    private fun settle() {
        val s = lastState ?: return
        if (!ours) return
        var at = s.position
        if (s.state == PlaybackState.STATE_PLAYING && s.lastPositionUpdateTime > 0) {
            val gone = SystemClock.elapsedRealtime() - s.lastPositionUpdateTime
            if (gone > 0) at += (gone * s.playbackSpeed.coerceIn(0f, 4f)).toLong()
        }
        if (durationMs > 0) at = at.coerceAtMost(durationMs)
        if (at > 0) positionMs = at
    }

    private fun matches(title: String?): Boolean {
        val shown = title?.let { normalize(it) } ?: return wanted == null
        val want = wanted ?: return true
        return shown == want || shown.contains(want) || want.contains(shown)
    }

    private fun normalize(text: String) = text.trim().lowercase()

    private fun detach() {
        controller?.unregisterCallback(callback)
        controller = null
        try {
            browser?.disconnect()
        } catch (_: Exception) {
        }
        browser = null
    }

    fun finish(): Map<String, Any?>? {
        if (finished) return null
        settle()
        finished = true
        main.removeCallbacksAndMessages(null)
        detach()
        Log.i(TAG, "VLC stopped at ${if (positionMs > 0) "${positionMs / 1000} s" else "?"}" +
            " of ${if (durationMs > 0) "${durationMs / 1000} s" else "?"}" +
            if (refused) " (VLC refused: no storage access?)" else "")
        if (positionMs <= 0 && !refused) return null
        return mapOf(
            "code" to null,
            "position" to positionMs.takeIf { it > 0 },
            "duration" to durationMs.takeIf { it > 0 },
            "endBy" to null,
            "vlc" to if (refused) "refused" else "followed",
        )
    }

    fun cancel() {
        finished = true
        main.removeCallbacksAndMessages(null)
        detach()
    }
}

private const val VLC_PACKAGE = "org.videolan.vlc"
