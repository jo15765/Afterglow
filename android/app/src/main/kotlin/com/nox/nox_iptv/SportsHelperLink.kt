// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

/**
 * Sports Trak through the "VesperTV Sports helper" add-on (android/sportshelper, 2026-12-03): ESPN
 * refuses most VPN servers, and VPN apps split traffic per app, so the viewer leaves the helper out
 * of the VPN and Sports Trak's score requests go through it (Dart `SportsHelperClient`). The
 * helper's FetchProvider answers only VesperTV (signature permission + caller check) and only for
 * the score sites.
 *
 * Channel `vespertv/sports_helper`: `status` -> {installed, version}; `fetch` {url} ->
 * {status, retryAfter, body} or an error (Dart then asks the site itself).
 */
object SportsHelperLink {
    private const val TAG = "VesperSportsHelper"
    const val ADDON = "com.nox.nox_iptv.sportshelper"
    private const val AUTHORITY = "$ADDON.fetch"
    private val io = Executors.newFixedThreadPool(4)
    private val main = Handler(Looper.getMainLooper())

    fun handle(context: Context, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> result.success(status(context))
            "fetch" -> {
                val url = call.argument<String>("url")
                if (url == null) {
                    result.error("NO_URL", "url missing", null)
                    return
                }
                val app = context.applicationContext
                io.execute {
                    try {
                        val reply = fetch(app, url)
                        main.post { result.success(reply) }
                    } catch (e: Exception) {
                        Log.w(TAG, "fetch through the helper failed: ${e.javaClass.simpleName}")
                        main.post { result.error("FETCH_FAILED", e.javaClass.simpleName, null) }
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun status(context: Context): Map<String, Any> = try {
        val info = context.packageManager.getPackageInfo(ADDON, 0)
        @Suppress("DEPRECATION")
        val version = if (android.os.Build.VERSION.SDK_INT >= 28) {
            info.longVersionCode.toInt()
        } else {
            info.versionCode
        }
        mapOf("installed" to true, "version" to version)
    } catch (_: Exception) {
        mapOf("installed" to false, "version" to 0)
    }

    private fun fetch(context: Context, url: String): Map<String, Any> {
        val uri = Uri.Builder().scheme("content").authority(AUTHORITY).appendPath("get")
            .appendQueryParameter("u", url).build()
        val input = context.contentResolver.openInputStream(uri)
            ?: throw IllegalStateException("no stream")
        input.use { stream ->
            // First line: "<status> <Retry-After or ->".
            val head = StringBuilder()
            while (true) {
                val b = stream.read()
                if (b < 0) throw IllegalStateException("cut short")
                if (b == '\n'.code) break
                head.append(b.toChar())
                if (head.length > 64) throw IllegalStateException("bad head")
            }
            val parts = head.toString().trim().split(' ')
            val status = parts[0].toInt()
            val retryAfter = parts.getOrNull(1)?.takeIf { it != "-" } ?: ""
            val body = ByteArrayOutputStream()
            stream.copyTo(body)
            return mapOf("status" to status, "retryAfter" to retryAfter, "body" to body.toByteArray())
        }
    }
}
