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

/** The decisions of [AutoStart], without Android (AutoStartPolicyTest). */
object AutoStartPolicy {
    const val OFF = "off"
    const val BOOT = "boot"
    const val WAKE = "wake"

    /** Unknown or missing = off. */
    fun normalize(mode: String?): String = when (mode) {
        BOOT, WAKE -> mode
        else -> OFF
    }

    /**
     * VesperTV's own boot receiver opens it after a restart: the viewer asked for it (waking up
     * includes a restart) and Android lets an app open itself from the background only with
     * "Display over other apps" allowed. The remote buttons add-on opens it too when it is on
     * (it may: an accessibility service); the second open just finds VesperTV already there.
     */
    fun openOnBoot(mode: String?, overlayAllowed: Boolean): Boolean =
        normalize(mode) != OFF && overlayAllowed
}

/**
 * Settings > Profiles & startup > Startup > Open by itself (Discord, 2026-11-27: "auto start on
 * return out of sleep mode and reboot ... on live tv"). After a restart, [BootReceiver] calls
 * [onBoot]. Waking from sleep is the remote buttons add-on's job (android/remotebuttons,
 * AutoStartWatch): Android doesn't tell a stopped (and, since Android 14, frozen) app that the
 * screen came on, while the add-on's accessibility service runs all the time and may open apps.
 * The add-on learns the choice over [RemoteKeysLink] (STATE's "autoStart").
 *
 * The choice is the Flutter preference `vesper_auto_start` (AppConstants.keyAutoStart): off /
 * boot / wake, this device only. VesperTV opens as from the launcher, so Open on and Resume last
 * channel decide where it lands.
 */
object AutoStart {
    private const val TAG = "VesperAutoStart"
    private const val PREF = "flutter.vesper_auto_start"

    /** Marks a start made by this (logged by MainActivity; the add-on sets it too). */
    const val EXTRA = "vesper_auto_start"

    /** After BOOT_COMPLETED: lets the launcher come up first, so VesperTV ends on top. */
    private const val BOOT_DELAY_MS = 3000L

    /** The 1 px overlay shows this long before the start (Android must see it). */
    private const val OVERLAY_LEAD_MS = 400L

    /** ...and stays this long after it. */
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

    /** The launcher's own intent: a VesperTV already running just comes to the front. */
    private fun launchIntent(context: Context, reason: String): Intent? {
        val pm = context.packageManager
        val intent = pm.getLeanbackLaunchIntentForPackage(context.packageName)
            ?: pm.getLaunchIntentForPackage(context.packageName)
            ?: return null
        return intent.addFlags(
            Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED
        ).putExtra(EXTRA, reason)
    }

    /** [BootReceiver]: opens VesperTV a few seconds after a restart, when asked to. */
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

    /**
     * Opens VesperTV from the background. Since Android 15, "Display over other apps" lets an app
     * do that only while one of its overlay windows shows: a 1 px clear one shows from just
     * before the start until a moment after.
     */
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

    /** MainActivity: Send log says when a start was this one's. */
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

    /** Whether this box has Android's Display over other apps page (some TV boxes hide it). */
    private fun hasOverlaySettings(context: Context): Boolean = overlayIntents(context).any {
        try {
            context.packageManager.resolveActivity(it, PackageManager.MATCH_DEFAULT_ONLY)
                ?.activityInfo?.exported == true
        } catch (_: RuntimeException) {
            false
        }
    }

    /** `vespertv/auto_start` (AutoStart in Dart). */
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
            // The choice changed: tell the add-on now (it opens VesperTV on wake).
            "changed" -> {
                RemoteKeysLink.refresh()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }
}
