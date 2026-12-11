package com.nox.nox_iptv

import android.app.AlarmManager
import android.app.PendingIntent
import android.app.job.JobScheduler
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.SystemClock
import android.util.Log
import androidx.work.WorkManager
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.TimeUnit

object WorkClock {
    private const val TAG = "VesperWorkClock"
    private const val ACTION_CHECK = "com.nox.nox_iptv.WORK_CLOCK_CHECK"

    val MAX_WAIT_MS: Long = TimeUnit.HOURS.toMillis(12)

    private const val EXTRA_WORK_SPEC_ID = "EXTRA_WORK_SPEC_ID"

    private const val STATUS = "vespertv-work-clock"

    fun pendingWaits(context: Context): Map<String, Long> {
        val scheduler = context.getSystemService(JobScheduler::class.java) ?: return emptyMap()
        val jobs = try {

            if (Build.VERSION.SDK_INT >= 34) {
                scheduler.pendingJobsInAllNamespaces.values.flatten()
            } else {
                scheduler.allPendingJobs
            }
        } catch (e: Exception) {
            Log.w(TAG, "pending jobs unavailable: ${e.javaClass.simpleName}")
            return emptyMap()
        }
        val waits = HashMap<String, Long>()
        for (job in jobs) {
            val id = job.extras.getString(EXTRA_WORK_SPEC_ID) ?: continue
            waits[id] = job.minLatencyMillis
        }
        return waits
    }

    fun waitOf(context: Context, name: String, waits: Map<String, Long> = pendingWaits(context)): Long? {
        val infos = try {
            WorkManager.getInstance(context).getWorkInfosForUniqueWork(name).get()
        } catch (_: Exception) {
            return null
        }
        val live = infos.firstOrNull { !it.state.isFinished } ?: return null
        return waits[live.id.toString()]
    }

    fun repair(context: Context, why: String): Boolean {
        val app = context.applicationContext
        val waits = pendingWaits(app)
        var repaired = false
        val works = listOf<Pair<String, () -> Unit>>(
            ContentUpdateWork.NAME to { ContentUpdateWork.schedule(app, true, again = true) },
            EpisodeAlertsWork.NAME to { EpisodeAlertsWork.enqueue(app, again = true) },
        )
        for ((name, enqueueAgain) in works) {
            val wait = waitOf(app, name, waits) ?: continue
            if (!isBroken(wait)) continue
            enqueueAgain()
            repaired = true
            val line = "${stamp(System.currentTimeMillis())} $name waited ${describe(wait)}, " +
                "scheduled again ($why)"
            Log.i(TAG, line)
            app.getSharedPreferences(STATUS, Context.MODE_PRIVATE).edit()
                .putString("last", line).apply()
        }
        return repaired
    }

    fun isBroken(waitMs: Long) = waitMs > MAX_WAIT_MS

    fun lastRepair(context: Context): String? =
        context.getSharedPreferences(STATUS, Context.MODE_PRIVATE).getString("last", null)

    fun checkAfterBoot(context: Context) {
        try {
            val alarms = context.getSystemService(AlarmManager::class.java) ?: return
            val intent = Intent(context, WorkClockReceiver::class.java).setAction(ACTION_CHECK)
            val pending = PendingIntent.getBroadcast(context, 0, intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            alarms.set(AlarmManager.ELAPSED_REALTIME,
                SystemClock.elapsedRealtime() + TimeUnit.MINUTES.toMillis(3), pending)
        } catch (e: Exception) {
            Log.w(TAG, "boot check not set: ${e.javaClass.simpleName}")
        }
    }

    fun describe(ms: Long): String {
        val minutes = ms / 60_000
        return when {
            minutes < 60 -> "${minutes}m"
            minutes < 48 * 60 -> "${minutes / 60}h${minutes % 60}m"
            else -> "${minutes / (24 * 60)}d"
        }
    }

    private fun stamp(ms: Long) = SimpleDateFormat("MM-dd HH:mm", Locale.US).format(Date(ms))
}

class WorkClockReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val why = if (intent.action == Intent.ACTION_TIME_CHANGED) "clock set" else "after boot"
        val pending = goAsync()
        Thread {
            try {

                if (why == "clock set") Thread.sleep(4_000)
                WorkClock.repair(context, why)
            } catch (_: Exception) {
            } finally {
                pending.finish()
            }
        }.start()
    }
}
