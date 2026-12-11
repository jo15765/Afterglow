// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.provider.Settings
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class MusicServerService : Service() {
    companion object {
        private const val TAG = "VesperMusicServer"
        private const val ACTION_STOP = "com.nox.nox_iptv.MUSIC_SERVER_STOP"
        private const val CHANNEL_ID = "vespertv_music_server"
        private const val NOTIFICATION_ID = 4716
        private const val EXTRA_TITLE = "title"
        private const val EXTRA_TEXT = "text"
        private const val EXTRA_CHANNEL = "channel"

        @Volatile
        private var started = false

        @Volatile
        var running = false
            private set

        fun handle(context: Context, call: MethodCall, result: MethodChannel.Result) {
            when (call.method) {
                "start" -> result.success(
                    start(
                        context,
                        call.argument<String>("title") ?: "V-Musik server",
                        call.argument<String>("text") ?: "",
                        call.argument<String>("channel"),
                    )
                )
                "stop" -> {
                    stop(context)
                    result.success(null)
                }
                "running" -> result.success(running)
                "standbyHint" -> result.success(MusicServerStandby.of(context))
                "openStandbySettings" -> result.success(MusicServerStandby.openSettings(context))
                else -> result.notImplemented()
            }
        }

        fun start(context: Context, title: String, text: String, channel: String?): Boolean {
            val intent = Intent(context, MusicServerService::class.java)
                .putExtra(EXTRA_TITLE, title)
                .putExtra(EXTRA_TEXT, text)
                .putExtra(EXTRA_CHANNEL, channel)
            return try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
                started = true
                true
            } catch (e: Exception) {

                Log.w(TAG, "not started: ${e.javaClass.simpleName}")
                false
            }
        }

        fun stop(context: Context) {
            if (!started) return
            val intent = Intent(context, MusicServerService::class.java).setAction(ACTION_STOP)
            try {
                context.startService(intent)
            } catch (e: Exception) {
                Log.w(TAG, "stop command refused (${e.javaClass.simpleName}), stopping directly")
                try {
                    context.stopService(Intent(context, MusicServerService::class.java))
                    started = false
                } catch (_: Exception) {
                }
            }
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private val wifiLocks = mutableListOf<WifiManager.WifiLock>()

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            releaseLocks()
            running = false
            leaveForeground()

            if (stopSelfResult(startId)) {
                started = false
                Log.i(TAG, "off")
            }
            return START_NOT_STICKY
        }

        val title = intent?.getStringExtra(EXTRA_TITLE) ?: "V-Musik server"
        val text = intent?.getStringExtra(EXTRA_TEXT) ?: ""
        if (!goForeground(notification(title, text, intent?.getStringExtra(EXTRA_CHANNEL)))) {
            if (stopSelfResult(startId)) started = false
            return START_NOT_STICKY
        }
        val wasRunning = running
        acquireLocks()
        running = true
        if (!wasRunning) {
            val standby = MusicServerStandby.of(this)
            Log.i(TAG, "on: wake lock + ${wifiLocks.size} Wi-Fi lock(s)" +
                (standby?.let { ", standby: $it" } ?: ""))
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        releaseLocks()
        running = false
        super.onDestroy()
    }

    private fun goForeground(n: Notification): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= 34) {
                startForeground(NOTIFICATION_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            } else {
                startForeground(NOTIFICATION_ID, n)
            }
            true
        } catch (e: Exception) {
            Log.e(TAG, "no foreground: $e")
            false
        }
    }

    private fun leaveForeground() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION") stopForeground(true)
        }
    }

    private fun notification(title: String, text: String, channelName: String?): Notification {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

            nm.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    channelName?.takeIf { it.isNotBlank() } ?: "V-Musik server",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply { setShowBadge(false) }
            )
        }
        val open = packageManager.getLaunchIntentForPackage(packageName)?.let {
            PendingIntent.getActivity(
                this, 0, it,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }
        @Suppress("DEPRECATION")
        val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
            Notification.Builder(this, CHANNEL_ID) else Notification.Builder(this)
        b.setContentTitle(title)
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setContentIntent(open)
        if (Build.VERSION.SDK_INT >= 31) {
            b.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        return b.build()
    }

    @SuppressLint("WakelockTimeout")
    private fun acquireLocks() {
        if (wakeLock == null) {
            try {
                val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "VesperTV:music-server")
                    .apply { setReferenceCounted(false); acquire() }
            } catch (e: Exception) {
                Log.w(TAG, "no wake lock: $e")
            }
        }
        if (wifiLocks.isEmpty()) {
            try {
                val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager

                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    wifiLocks += wm.createWifiLock(
                        WifiManager.WIFI_MODE_FULL_LOW_LATENCY, "VesperTV:music-server-low-latency"
                    )
                }
                @Suppress("DEPRECATION")
                wifiLocks += wm.createWifiLock(
                    WifiManager.WIFI_MODE_FULL_HIGH_PERF, "VesperTV:music-server"
                )
                for (lock in wifiLocks) {
                    lock.setReferenceCounted(false)
                    lock.acquire()
                }
            } catch (e: Exception) {

                Log.w(TAG, "no Wi-Fi lock: $e")
            }
        }
    }

    private fun releaseLocks() {
        try {
            wakeLock?.takeIf { it.isHeld }?.release()
        } catch (_: Exception) {
        }
        wakeLock = null
        for (lock in wifiLocks) {
            try {
                if (lock.isHeld) lock.release()
            } catch (_: Exception) {
            }
        }
        wifiLocks.clear()
    }
}

object MusicServerStandby {

    const val LOW_POWER_STANDBY = "low_power_standby"

    const val FIRE_TV = "fire_tv"

    private const val GOOGLE_TV_ENERGY_MODES = "com.google.android.tv.settings.energymodes"

    fun openSettings(context: Context): Boolean {
        for (action in arrayOf(GOOGLE_TV_ENERGY_MODES, Settings.ACTION_SETTINGS)) {
            try {
                context.startActivity(Intent(action).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return true
            } catch (_: Exception) {

            }
        }
        return false
    }

    fun hint(lowPowerStandby: Boolean, exempt: Boolean, fireTv: Boolean): String? = when {
        lowPowerStandby && !exempt -> LOW_POWER_STANDBY
        fireTv -> FIRE_TV
        else -> null
    }

    fun of(context: Context): String? {
        val pm = context.getSystemService(Context.POWER_SERVICE) as PowerManager
        val lowPowerStandby = Build.VERSION.SDK_INT >= 33 &&
            try { pm.isLowPowerStandbyEnabled } catch (_: Exception) { false }
        val exempt = Build.VERSION.SDK_INT >= 34 &&
            try { pm.isExemptFromLowPowerStandby } catch (_: Exception) { false }
        val fireTv = context.packageManager.hasSystemFeature("amazon.hardware.fire_tv")
        return hint(lowPowerStandby, exempt, fireTv)
    }
}
