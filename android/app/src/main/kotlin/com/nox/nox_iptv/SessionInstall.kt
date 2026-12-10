package com.nox.nox_iptv

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build
import android.util.Log
import java.io.File

/**
 * Installs VesperTV's add-ons (remote buttons, Sports helper) through an install session, the way
 * app stores install, instead of handing the file to the package installer (`installApk`).
 *
 * Android 13+ marks an app installed from a file by a non-session installer as "restricted": its
 * accessibility service can't be turned on until App info > Allow restricted settings, a menu
 * many TV boxes don't have (owner's Homatics, Android 14, 2026-12-03: remote buttons add-on 3
 * reinstalled from VesperTV, `ACCESS_RESTRICTED_SETTINGS: deny`, no way to allow it without adb).
 * Session installs aren't restricted. Android still asks the viewer to confirm
 * ([SessionInstallReceiver] shows that screen). VesperTV's own updates keep `installApk`.
 */
object SessionInstall {
    const val TAG = "VesperInstall"
    private const val ACTION = "com.nox.nox_iptv.SESSION_INSTALL"

    /** Writes [file] into a new session and commits it; throws when Android refuses. */
    fun install(context: Context, file: File) {
        val installer = context.packageManager.packageInstaller
        val params =
            PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        val id = installer.createSession(params)
        try {
            installer.openSession(id).use { session ->
                file.inputStream().use { input ->
                    session.openWrite("addon.apk", 0, file.length()).use { out ->
                        input.copyTo(out)
                        session.fsync(out)
                    }
                }
                val intent = Intent(context, SessionInstallReceiver::class.java).setAction(ACTION)
                // Android adds the result to the intent: it must be mutable (explicit, so
                // Android 14 allows that).
                val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                    (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
                session.commit(
                    PendingIntent.getBroadcast(context, id, intent, flags).intentSender
                )
            }
            Log.i(TAG, "session $id committed (${file.name}, ${file.length()} bytes)")
        } catch (e: Exception) {
            try {
                installer.abandonSession(id)
            } catch (_: Exception) {
            }
            throw e
        }
    }
}

/** The session's answers: Android's confirm screen first, then the result. */
class SessionInstallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val status =
            intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        val pkg = intent.getStringExtra(PackageInstaller.EXTRA_PACKAGE_NAME)
        when (status) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                val confirm: Intent? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_INTENT)
                }
                if (confirm == null) {
                    Log.w(SessionInstall.TAG, "no confirm screen for $pkg")
                    return
                }
                try {
                    context.startActivity(confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                } catch (e: Exception) {
                    Log.w(SessionInstall.TAG, "could not show the confirm screen: $e")
                }
            }
            PackageInstaller.STATUS_SUCCESS -> Log.i(SessionInstall.TAG, "installed $pkg")
            else -> Log.w(
                SessionInstall.TAG,
                "install of $pkg ended with $status: " +
                    intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)
            )
        }
    }
}
