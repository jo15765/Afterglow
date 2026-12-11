package com.nox.nox_iptv

import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.PixelFormat
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Log
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

object AutoStartPolicy {
    const val OFF = "off"
    const val BOOT = "boot"
    const val WAKE = "wake"

    fun normalize(mode: String?): String = when (mode) {
        BOOT, WAKE -> mode
        else -> OFF
    }

    fun openOnBoot(mode: String?, overlayAllowed: Boolean): Boolean =
        normalize(mode) != OFF && overlayAllowed
}

object AutoStart {
    private const val TAG = "VesperAutoStart"
    private const val PREF = "flutter.vesper_auto_start"

    const val EXTRA = "vesper_auto_start"

    private const val BOOT_DELAY_MS = 3000L

    private const val OVERLAY_LEAD_MS = 400L

    private const val OVERLAY_KEEP_MS = 2500L

    fun mode(context: Context): String = try {
        AutoStartPolicy.normalize(
            context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                .getString(PREF, null)
        )
    } catch (_: Exception) {
        AutoStartPolicy.OFF
    }

    private fun overlayAllowed(context: Context): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(context)

    private fun launchIntent(context: Context, reason: String): Intent? {
        val pm = context.packageManager
        val intent = pm.getLeanbackLaunchIntentForPackage(context.packageName)
            ?: pm.getLaunchIntentForPackage(context.packageName)
            ?: return null
        return intent.addFlags(
            Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED
        ).putExtra(EXTRA, reason)
    }

    fun onBoot(context: Context, pending: BroadcastReceiver.PendingResult?) {
        val app = context.applicationContext
        val mode = mode(app)
        val overlay = overlayAllowed(app)
        if (!AutoStartPolicy.openOnBoot(mode, overlay)) {
            if (mode != AutoStartPolicy.OFF) {
                Log.i(TAG, "restart: not opening, Display over other apps is off ($mode)")
            }
            pending?.finish()
            return
        }
        Log.i(TAG, "restart: opening VesperTV ($mode)")
        Handler(Looper.getMainLooper()).postDelayed({
            open(app, "boot") { pending?.finish() }
        }, BOOT_DELAY_MS)
    }

    private fun open(context: Context, reason: String, done: () -> Unit) {
        val intent = launchIntent(context, reason)
        if (intent == null) {
            done()
            return
        }
        val main = Handler(Looper.getMainLooper())
        val overlay = showOverlay(context)
        main.postDelayed({
            try {
                context.startActivity(intent)
            } catch (e: Exception) {
                Log.w(TAG, "could not open VesperTV: $e")
            }
            main.postDelayed({
                overlay?.let { removeOverlay(context, it) }
                done()
            }, OVERLAY_KEEP_MS)
        }, if (overlay == null) 0L else OVERLAY_LEAD_MS)
    }

    private fun showOverlay(context: Context): View? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !overlayAllowed(context)) return null
        return try {
            val view = View(context)
            val params = WindowManager.LayoutParams(
                1, 1,
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                    WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                    WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
                PixelFormat.TRANSLUCENT
            ).apply { gravity = Gravity.TOP or Gravity.START }
            (context.getSystemService(Context.WINDOW_SERVICE) as WindowManager)
                .addView(view, params)
            view
        } catch (e: Exception) {
            Log.w(TAG, "no overlay window: $e")
            null
        }
    }

    private fun removeOverlay(context: Context, view: View) {
        try {
            (context.getSystemService(Context.WINDOW_SERVICE) as WindowManager).removeView(view)
        } catch (_: Exception) {
        }
    }

    fun noteStart(intent: Intent?) {
        val reason = intent?.getStringExtra(EXTRA) ?: return
        Log.i(TAG, "opened by itself ($reason)")
        intent.removeExtra(EXTRA)
    }

    private fun overlayIntents(context: Context) = listOf(
        Intent(
            Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
            Uri.parse("package:${context.packageName}")
        ),
        Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION),
    )

    private fun hasOverlaySettings(context: Context): Boolean = overlayIntents(context).any {
        try {
            context.packageManager.resolveActivity(it, PackageManager.MATCH_DEFAULT_ONLY)
                ?.activityInfo?.exported == true
        } catch (_: RuntimeException) {
            false
        }
    }

    fun handle(activity: Activity, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> result.success(
                mapOf(
                    "overlay" to overlayAllowed(activity),
                    "overlaySettings" to hasOverlaySettings(activity),
                )
            )
            "openOverlaySettings" -> {
                var opened = false
                for (intent in overlayIntents(activity)) {
                    try {
                        activity.startActivity(intent)
                        opened = true
                        break
                    } catch (_: Exception) {
                    }
                }
                result.success(opened)
            }

            "changed" -> {
                RemoteKeysLink.refresh()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }
}
