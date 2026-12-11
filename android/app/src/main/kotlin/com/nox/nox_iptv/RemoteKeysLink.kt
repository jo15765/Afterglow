package com.nox.nox_iptv

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.RemoteException
import android.provider.Settings
import android.util.Log
import android.view.KeyEvent
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

object RemoteKeysLink {
    private const val TAG = "VesperRemoteKeys"
    const val ADDON = "com.nox.nox_iptv.remotebuttons"
    private val linkComponent = ComponentName(ADDON, "$ADDON.LinkService")
    private val serviceComponent = ComponentName(ADDON, "$ADDON.RemoteKeyService")

    private const val HELLO = 1
    private const val STATE = 2
    private const val KEY = 3
    private const val STATUS = 4

    private var onScreen: WeakReference<MainActivity>? = null
    private var taken: IntArray = IntArray(0)
    private var learning = false

    private var remote: Messenger? = null
    private var bound = false

    private var connected = false

    private var addonNotes: List<String> = emptyList()

    private val incoming = Messenger(Handler(Looper.getMainLooper()) { m ->
        when (m.what) {
            KEY -> (m.obj as? KeyEvent)?.let { event ->
                onScreen?.get()?.dispatchKeyEvent(event)
            }
            STATUS -> {
                connected = m.arg1 == 1
                try {
                    m.data?.getStringArrayList("autoStartNotes")?.let { addonNotes = it.toList() }
                } catch (_: Exception) {
                }
            }
        }
        true
    })

    private val connection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, service: IBinder?) {
            remote = Messenger(service)
            send(Message.obtain(null, HELLO).apply { replyTo = incoming })
            pushState()
        }

        override fun onServiceDisconnected(name: ComponentName?) {
            remote = null
            connected = false
        }

        override fun onBindingDied(name: ComponentName?) {
            remote = null
            connected = false
            unbind(appContext ?: return)
        }

        override fun onNullBinding(name: ComponentName?) {
            unbind(appContext ?: return)
        }
    }

    private var appContext: Context? = null

    fun onResume(activity: MainActivity) {
        onScreen = WeakReference(activity)
        bind(activity.applicationContext)
        pushState()
    }

    fun onPause(activity: MainActivity) {
        if (onScreen?.get() === activity) onScreen = null
        pushState()
    }

    private fun bind(context: Context) {
        if (bound) return
        appContext = context
        if (!installed(context)) return
        bound = try {
            context.bindService(
                Intent().setComponent(linkComponent), connection, Context.BIND_AUTO_CREATE
            )
        } catch (e: SecurityException) {

            Log.w(TAG, "add-on refused the link: ${e.message}")
            false
        }
        if (!bound) {
            try {
                context.unbindService(connection)
            } catch (_: Exception) {
            }
        }
    }

    private fun unbind(context: Context) {
        if (!bound) return
        bound = false
        try {
            context.unbindService(connection)
        } catch (_: Exception) {
        }
    }

    private fun send(message: Message) {
        val to = remote ?: return
        try {
            to.send(message)
        } catch (_: RemoteException) {
            remote = null
            connected = false
        }
    }

    private fun pushState() {
        val context = appContext
        send(
            Message.obtain(
                null, STATE, if (onScreen?.get() != null) 1 else 0, if (learning) 1 else 0
            ).apply {
                data = Bundle().apply {
                    putIntArray("taken", taken)

                    if (context != null) putString("autoStart", AutoStart.mode(context))
                }
            }
        )
    }

    fun refresh() = pushState()

    fun handle(activity: Activity, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setTaken" -> {
                taken = (call.arguments as? List<*>)
                    ?.mapNotNull { (it as? Number)?.toInt() }?.toIntArray() ?: IntArray(0)
                pushState()
                result.success(null)
            }
            "setLearning" -> {
                learning = call.arguments == true
                pushState()
                result.success(null)
            }
            "status" -> {
                val context = activity.applicationContext
                val installed = installed(context)
                if (installed) bind(context)
                result.success(
                    mapOf(
                        "installed" to installed,
                        "enabled" to (installed && enabled(context)),
                        "connected" to (installed && connected),
                        "version" to (if (installed) version(context) else 0),
                    )
                )
            }
            "addonNotes" -> result.success(addonNotes)
            "openSettings" -> result.success(
                open(activity, Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
            )

            "openAppInfo" -> result.success(
                open(
                    activity,
                    Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                        .setData(Uri.fromParts("package", ADDON, null))
                )
            )
            else -> result.notImplemented()
        }
    }

    private fun open(activity: Activity, intent: Intent): Boolean = try {
        activity.startActivity(intent)
        true
    } catch (_: Exception) {
        false
    }

    private fun version(context: Context): Long = try {
        val info = context.packageManager.getPackageInfo(ADDON, 0)
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.P) {
            info.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            info.versionCode.toLong()
        }
    } catch (_: Exception) {
        0L
    }

    private fun installed(context: Context): Boolean = try {
        context.packageManager.getPackageInfo(ADDON, 0)
        true
    } catch (_: Exception) {
        false
    }

    private fun enabled(context: Context): Boolean {
        val list = Settings.Secure.getString(
            context.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
        ) ?: return false
        return list.split(':').any { ComponentName.unflattenFromString(it) == serviceComponent }
    }
}
