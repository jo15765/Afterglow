// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ResolveInfo
import android.net.Uri
import android.os.Build
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class ExternalPlayerBridge(private val activity: Activity) {
    companion object {
        const val PLAY_REQUEST = 4714
        private const val TAG = "VesperExternalPlayer"
        private const val VIDEO = "video/*"
        private const val VLC = "org.videolan.vlc"
        private const val VLC_PLAYER = "org.videolan.vlc.gui.video.VideoPlayerActivity"
    }

    private var pending: MethodChannel.Result? = null

    private var vlcWatch: VlcProgressWatch? = null

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "apps" -> result.success(apps())
            "check" -> {
                val target = target(call.argument<String>("url"), call.argument<String>("package"))
                if (target.error != null) result.error(target.error, target.detail, null)
                else result.success(null)
            }
            "open" -> open(call, result)
            else -> result.notImplemented()
        }
    }

    private fun viewIntent(uri: Uri) = Intent(Intent.ACTION_VIEW).setDataAndType(uri, VIDEO)

    private fun handlers(intent: Intent): List<ResolveInfo> =
        try {
            activity.packageManager.queryIntentActivities(intent, PackageManager.MATCH_DEFAULT_ONLY)
                .filter { it.activityInfo?.packageName != activity.packageName }
        } catch (e: Exception) {
            Log.w(TAG, "query failed: ${e.javaClass.simpleName}")
            emptyList()
        }

    private fun apps(): List<Map<String, String>> {
        val pm = activity.packageManager
        val byPackage = LinkedHashMap<String, String>()
        for (sample in listOf("http://example.invalid/video.mp4", "https://example.invalid/video.ts")) {
            for (info in handlers(viewIntent(Uri.parse(sample)))) {
                val app = info.activityInfo ?: continue
                if (app.packageName in byPackage) continue
                val label = try {
                    app.applicationInfo.loadLabel(pm).toString()
                } catch (_: Exception) {
                    info.loadLabel(pm).toString()
                }
                byPackage[app.packageName] = label.ifBlank { app.packageName }
            }
        }
        return byPackage.entries.sortedBy { it.value.lowercase() }
            .map { mapOf("package" to it.key, "label" to it.value) }
    }

    private class Target(
        val intent: Intent? = null,
        val activityName: String? = null,
        val error: String? = null,
        val detail: String? = null,
    )

    private fun target(url: String?, pkg: String?): Target {
        if (url.isNullOrEmpty()) return Target(error = "NO_URL", detail = "no link")
        val intent = viewIntent(Uri.parse(url))
        if (pkg.isNullOrEmpty()) {
            return if (handlers(intent).isEmpty()) Target(error = "NO_APP", detail = "no player app")
            else Target(intent = intent)
        }
        val installed = try {
            activity.packageManager.getApplicationInfo(pkg, 0)
            true
        } catch (_: PackageManager.NameNotFoundException) {
            false
        }
        if (!installed) return Target(error = "APP_GONE", detail = pkg)
        intent.setPackage(pkg)
        val match = handlers(intent).firstOrNull()
            ?: return Target(error = "CANT_OPEN", detail = pkg)
        return Target(intent = intent, activityName = vlcPlayer(pkg) ?: match.activityInfo.name)
    }

    private fun vlcPlayer(pkg: String): String? {
        if (pkg != VLC) return null
        return try {
            val info = activity.packageManager.getActivityInfo(ComponentName(pkg, VLC_PLAYER), 0)
            if (info.exported) VLC_PLAYER else null
        } catch (_: Exception) {
            null
        }
    }

    private fun open(call: MethodCall, result: MethodChannel.Result) {
        val pkg = call.argument<String>("package")
        val target = target(call.argument<String>("url"), pkg)
        val intent = target.intent
        if (intent == null) {
            result.error(target.error ?: "NO_APP", target.detail, null)
            return
        }
        call.argument<String>("title")?.let { intent.putExtra("title", it) }
        val headers = call.argument<Map<String, String>>("headers")
        if (!headers.isNullOrEmpty()) {
            intent.putExtra("headers", headers.flatMap { listOf(it.key, it.value) }.toTypedArray())
        }
        val position = call.argument<Number>("position")?.toLong() ?: 0L
        if (position > 0) {

            if (pkg == VLC) intent.putExtra("position", position)
            else intent.putExtra("position", position.coerceAtMost(Int.MAX_VALUE.toLong()).toInt())
        }
        intent.putExtra("return_result", true)

        intent.addFlags(Intent.FLAG_ACTIVITY_NO_USER_ACTION)
        val launch = if (target.activityName != null) {
            intent.setClassName(pkg!!, target.activityName)
        } else {
            Intent.createChooser(intent, call.argument<String>("chooserTitle")).apply {
                addFlags(Intent.FLAG_ACTIVITY_NO_USER_ACTION)

                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    val own = try {
                        activity.packageManager.queryIntentActivities(intent, 0)
                            .filter { it.activityInfo?.packageName == activity.packageName }
                            .map { ComponentName(it.activityInfo.packageName, it.activityInfo.name) }
                    } catch (_: Exception) {
                        emptyList()
                    }
                    if (own.isNotEmpty()) putExtra(Intent.EXTRA_EXCLUDE_COMPONENTS, own.toTypedArray())
                }
            }
        }

        val ownTask = target.activityName == VLC_PLAYER
        if (ownTask) launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)

        pending?.success(null)
        pending = result
        vlcWatch?.cancel()
        vlcWatch = null
        try {
            if (ownTask) {
                activity.startActivity(launch)
                vlcWatch = VlcProgressWatch(activity.applicationContext,
                    call.argument<String>("title")).also { it.start() }
            } else {
                activity.startActivityForResult(launch, PLAY_REQUEST)
            }
            Log.i(TAG, "opened ${pkg ?: "the chooser"}${if (position > 0) " from ${position / 1000} s" else ""}")
        } catch (e: Exception) {

            pending = null
            result.error("CANT_OPEN", e.javaClass.simpleName, null)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != PLAY_REQUEST) return false
        val result = pending ?: return true
        pending = null
        val extras = data?.extras
        @Suppress("DEPRECATION")
        fun number(vararg keys: String): Long? =
            keys.firstNotNullOfOrNull { (extras?.get(it) as? Number)?.toLong() }
        result.success(
            mapOf(
                "code" to resultCode,
                "position" to number("extra_position", "position"),
                "duration" to number("extra_duration", "duration"),
                "endBy" to extras?.getString("end_by"),
            )
        )
        return true
    }

    fun onResume() {
        val result = pending ?: return
        pending = null
        val watch = vlcWatch
        vlcWatch = null
        result.success(watch?.finish())
    }

    fun close() {
        vlcWatch?.cancel()
        vlcWatch = null
        pending?.success(null)
        pending = null
    }
}
