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

/** The decisions of [AutoStartWatch], without Android (AutoStartPolicyTest). */
object AutoStartPolicy {
    const val OFF = "off"
    const val BOOT = "boot"
    const val WAKE = "wake"
    const val VESPER = "com.nox.nox_iptv"
    private const val ADDON = "com.nox.nox_iptv.remotebuttons"

    /** The service connecting this soon after the box started = a restart. */
    const val BOOT_WINDOW_MS = 3 * 60_000L

    fun normalize(mode: String?): String = when (mode) {
        BOOT, WAKE -> mode
        else -> OFF
    }

    /**
     * Launchers that count as the home screen even when Android's default home is another one.
     * On Google TV (onn 4K Pro, Chromecast) the default home can't be changed: Projectivy and
     * the others cover Google TV's launcher through their own accessibility "override", so the
     * box wakes into them while Android still names Google TV's launcher (Discord, LOG-8WJJ7Q,
     * 2026-12-03: version 2 took Projectivy for another app and never opened VesperTV).
     * Every app that answers the HOME intent counts too ([AutoStartWatch.homes]).
     */
    val KNOWN_LAUNCHERS = setOf(
        "com.spocky.projengmenu", // Projectivy
        "com.google.android.apps.tv.launcherx", // Google TV
        "com.google.android.tvlauncher", // Android TV
        "com.google.android.leanbacklauncher",
        "com.amazon.tv.launcher", // Fire TV
        "me.efesser.flauncher", // FLauncher
        "com.wolf.firelauncher", // Wolf Launcher
        "ca.dstudio.atvlauncher.free", // ATV Launcher
        "ca.dstudio.atvlauncher.pro",
        "com.klevico.monet", // Monet (Homatics)
    )

    /**
     * Whether VesperTV may come up over what is in front: nothing known yet, a home screen
     * ([homes]: every launcher on the box), or VesperTV itself. Another app came up with the box
     * (a Netflix or YouTube button wakes it and opens that app): leave it alone.
     */
    fun frontAllows(front: String?, homes: Set<String>): Boolean =
        front == null || front == VESPER || homes.isEmpty() || front in homes ||
            front in KNOWN_LAUNCHERS

    /** The service connected (as Android starts it after a restart): open VesperTV? */
    fun openAfterConnect(
        mode: String?, sinceBootMs: Long, vesperOnScreen: Boolean, front: String?,
        homes: Set<String>
    ): Boolean = normalize(mode) != OFF && sinceBootMs < BOOT_WINDOW_MS && !vesperOnScreen &&
        frontAllows(front, homes)

    /** The screen came back on: open VesperTV? */
    fun openOnWake(
        mode: String?, vesperOnScreen: Boolean, front: String?, homes: Set<String>
    ): Boolean = normalize(mode) == WAKE && !vesperOnScreen && frontAllows(front, homes)

    /** How many decisions [AutoStartStore.notes] keeps for VesperTV's Send log. */
    const val NOTES_KEPT = 8

    /**
     * Windows that say nothing about the app in front: the system's own (volume, notices), this
     * add-on, and the screensaver (Android runs dreams in a DreamActivity; Google TV's ambient
     * mode is com.google.android.backdrop).
     */
    fun ignoresWindow(pkg: String, className: String?): Boolean =
        pkg == "android" || pkg == "com.android.systemui" || pkg == ADDON ||
            pkg == "com.google.android.backdrop" || pkg.contains("dream", ignoreCase = true) ||
            className?.endsWith("DreamActivity") == true
}

/** The viewer's choice, as VesperTV last told it (it outlives VesperTV and restarts). */
object AutoStartStore {
    private const val PREFS = "auto_start"
    private const val KEY = "mode"

    fun get(context: Context): String = AutoStartPolicy.normalize(
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null)
    )

    /** True when it changed. */
    fun set(context: Context, mode: String?): Boolean {
        val value = AutoStartPolicy.normalize(mode)
        if (value == get(context)) return false
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY, value)
            .apply()
        return true
    }

    private const val NOTES = "notes"

    /**
     * The last [AutoStartPolicy.NOTES_KEPT] decisions, oldest first ("12-03 18:11:39 woke up:
     * opened VesperTV (front ...)"). The add-on's own logcat never reaches VesperTV's Send log,
     * so they go to VesperTV over the link ([Link.pushStatus], version 3+).
     */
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

/**
 * VesperTV's Settings > Startup > Open by itself, the add-on's part (2026-11-27, version 2):
 * opens VesperTV when the box wakes from sleep ("When the box starts or wakes up") and after a
 * restart (both choices). Android doesn't tell a stopped app that the screen came on, and since
 * Android 14 it freezes it; this accessibility service runs all the time, may open apps, and
 * hears SCREEN_ON. VesperTV's own boot receiver opens it after a restart too, when it may.
 *
 * While "wakes up" is chosen the service hears every app's window changes (packageNames null;
 * otherwise only VesperTV's, as in version 1), to know what came up with the box: it never comes
 * over another app (see [AutoStartPolicy.frontAllows]). Version 3: any launcher counts as the
 * home screen (Projectivy on Google TV), and each decision is a note for VesperTV's Send log.
 */
class AutoStartWatch(private val service: AccessibilityService) {
    companion object {
        private const val TAG = "VesperAutoStart"

        /** After the screen comes on: what wakes with the box shows its window first. */
        private const val WAKE_DELAY_MS = 2500L

        /** After a restart: the launcher settles first. */
        private const val BOOT_DELAY_MS = 4000L
    }

    private val main = Handler(Looper.getMainLooper())
    private var registered = false

    /** The last app window in front ([AutoStartPolicy.ignoresWindow] ones left out). */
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

    /** RemoteKeyService.onServiceConnected. */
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

    /** RemoteKeyService.onUnbind / onDestroy. */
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

    /** VesperTV changed the choice (LinkService): widen or narrow the window events. */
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

    /**
     * Every launcher on the box: the default home screen and each app that answers the HOME
     * intent (Projectivy on Google TV isn't the default: it covers Google TV's launcher).
     * Settings' fallback home is left out. [AutoStartPolicy.KNOWN_LAUNCHERS] count too.
     */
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

    /** VesperTV's launcher intent: a running VesperTV just comes to the front. */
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
