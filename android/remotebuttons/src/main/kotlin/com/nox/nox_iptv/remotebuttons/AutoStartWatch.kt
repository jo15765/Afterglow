package com.nox.nox_iptv.remotebuttons

import android.accessibilityservice.AccessibilityService
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.accessibility.AccessibilityEvent

object AutoStartPolicy {
    const val OFF = "off"
    const val BOOT = "boot"
    const val WAKE = "wake"
    const val VESPER = "com.nox.nox_iptv"
    private const val ADDON = "com.nox.nox_iptv.remotebuttons"

    const val BOOT_WINDOW_MS = 3 * 60_000L

    fun normalize(mode: String?): String = when (mode) {
        BOOT, WAKE -> mode
        else -> OFF
    }

    val KNOWN_LAUNCHERS = setOf(
        "com.spocky.projengmenu",
        "com.google.android.apps.tv.launcherx",
        "com.google.android.tvlauncher",
        "com.google.android.leanbacklauncher",
        "com.amazon.tv.launcher",
        "me.efesser.flauncher",
        "com.wolf.firelauncher",
        "ca.dstudio.atvlauncher.free",
        "ca.dstudio.atvlauncher.pro",
        "com.klevico.monet",
    )

    fun frontAllows(front: String?, homes: Set<String>): Boolean =
        front == null || front == VESPER || homes.isEmpty() || front in homes ||
            front in KNOWN_LAUNCHERS

    fun openAfterConnect(
        mode: String?, sinceBootMs: Long, vesperOnScreen: Boolean, front: String?,
        homes: Set<String>
    ): Boolean = normalize(mode) != OFF && sinceBootMs < BOOT_WINDOW_MS && !vesperOnScreen &&
        frontAllows(front, homes)

    fun openOnWake(
        mode: String?, vesperOnScreen: Boolean, front: String?, homes: Set<String>
    ): Boolean = normalize(mode) == WAKE && !vesperOnScreen && frontAllows(front, homes)

    const val NOTES_KEPT = 8

    fun ignoresWindow(pkg: String, className: String?): Boolean =
        pkg == "android" || pkg == "com.android.systemui" || pkg == ADDON ||
            pkg == "com.google.android.backdrop" || pkg.contains("dream", ignoreCase = true) ||
            className?.endsWith("DreamActivity") == true
}

object AutoStartStore {
    private const val PREFS = "auto_start"
    private const val KEY = "mode"

    fun get(context: Context): String = AutoStartPolicy.normalize(
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null)
    )

    fun set(context: Context, mode: String?): Boolean {
        val value = AutoStartPolicy.normalize(mode)
        if (value == get(context)) return false
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY, value)
            .apply()
        return true
    }

    private const val NOTES = "notes"

    fun notes(context: Context): List<String> =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(NOTES, null)
            ?.split('\n')?.filter { it.isNotBlank() } ?: emptyList()

    fun note(context: Context, text: String) {
        val stamp = java.text.SimpleDateFormat("MM-dd HH:mm:ss", java.util.Locale.US)
            .format(java.util.Date())
        val kept = (notes(context) + "$stamp $text").takeLast(AutoStartPolicy.NOTES_KEPT)
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString(NOTES, kept.joinToString("\n")).apply()
        Link.pushStatus()
    }
}

class AutoStartWatch(private val service: AccessibilityService) {
    companion object {
        private const val TAG = "VesperAutoStart"

        private const val WAKE_DELAY_MS = 2500L

        private const val BOOT_DELAY_MS = 4000L
    }

    private val main = Handler(Looper.getMainLooper())
    private var registered = false

    @Volatile
    private var front: String? = null

    private val screenOn = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action != Intent.ACTION_SCREEN_ON) return
            if (AutoStartStore.get(service) != AutoStartPolicy.WAKE) return
            main.removeCallbacks(wakeCheck)
            main.postDelayed(wakeCheck, WAKE_DELAY_MS)
        }
    }

    private val wakeCheck = Runnable {
        val homes = homes()
        if (AutoStartPolicy.openOnWake(AutoStartStore.get(service), Link.onScreen, front, homes)) {
            open("wake", "front $front")
        } else {
            val why = if (Link.onScreen) "VesperTV already on screen" else "another app in front"
            note("woke up: not opening, $why (front $front; home screens ${homes.joinToString()})")
        }
    }

    private val bootCheck = Runnable {
        val homes = homes()
        if (AutoStartPolicy.openAfterConnect(
                AutoStartStore.get(service), SystemClock.elapsedRealtime(), Link.onScreen, front,
                homes
            )
        ) {
            open("boot", "front $front")
        } else {
            note("restart: not opening (front $front; home screens ${homes.joinToString()})")
        }
    }

    private fun note(text: String) {
        Log.i(TAG, text)
        AutoStartStore.note(service, text)
    }

    fun start() {
        if (!registered) {
            try {
                service.registerReceiver(screenOn, IntentFilter(Intent.ACTION_SCREEN_ON))
                registered = true
            } catch (e: Exception) {
                Log.w(TAG, "no screen-on events: $e")
            }
        }
        applyScope()
        if (AutoStartStore.get(service) != AutoStartPolicy.OFF &&
            SystemClock.elapsedRealtime() < AutoStartPolicy.BOOT_WINDOW_MS
        ) {
            main.postDelayed(bootCheck, BOOT_DELAY_MS)
        }
    }

    fun stop() {
        main.removeCallbacks(wakeCheck)
        main.removeCallbacks(bootCheck)
        if (registered) {
            try {
                service.unregisterReceiver(screenOn)
            } catch (_: Exception) {
            }
            registered = false
        }
    }

    fun applyScope() {
        val info = service.serviceInfo ?: return
        val wake = AutoStartStore.get(service) == AutoStartPolicy.WAKE
        val wanted: Array<String>? = if (wake) null else arrayOf(AutoStartPolicy.VESPER)
        if (info.packageNames?.toList() == wanted?.toList()) return
        info.packageNames = wanted
        try {
            service.serviceInfo = info
        } catch (e: Exception) {
            Log.w(TAG, "could not change the window events: $e")
        }
        if (!wake) front = null
    }

    fun onEvent(event: AccessibilityEvent?) {
        if (event?.eventType != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) return
        val pkg = event.packageName?.toString() ?: return
        if (AutoStartPolicy.ignoresWindow(pkg, event.className?.toString())) return
        front = pkg
    }

    private fun homes(): Set<String> {
        val home = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
        val pm = service.packageManager
        val found = mutableSetOf<String>()
        try {
            pm.resolveActivity(home, PackageManager.MATCH_DEFAULT_ONLY)
                ?.activityInfo?.packageName?.let(found::add)
        } catch (_: Exception) {
        }
        try {
            pm.queryIntentActivities(home, 0).mapNotNullTo(found) { it.activityInfo?.packageName }
        } catch (_: Exception) {
        }
        return found - setOf("android", "com.android.settings", "com.android.tv.settings")
    }

    private fun open(reason: String, detail: String) {
        val pm = service.packageManager
        val intent = (pm.getLeanbackLaunchIntentForPackage(AutoStartPolicy.VESPER)
            ?: pm.getLaunchIntentForPackage(AutoStartPolicy.VESPER))
        if (intent == null) {
            note("VesperTV isn't installed")
            return
        }
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
            .putExtra("vesper_auto_start", reason)
        val event = if (reason == "wake") "woke up" else "restart"
        try {
            service.startActivity(intent)
            note("$event: opened VesperTV ($detail)")
        } catch (e: Exception) {
            note("$event: could not open VesperTV ($detail): $e")
        }
    }
}
