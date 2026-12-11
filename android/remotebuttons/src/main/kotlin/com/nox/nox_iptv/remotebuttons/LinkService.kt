package com.nox.nox_iptv.remotebuttons

import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.RemoteException

class LinkService : Service() {
    companion object {
        const val HELLO = 1
        const val STATE = 2
        const val KEY = 3
        const val STATUS = 4
    }

    private val messenger = Messenger(Handler(Looper.getMainLooper()) { m ->
        when (m.what) {
            HELLO -> {
                Link.client = m.replyTo
                Link.pushStatus()
            }
            STATE -> {
                Link.onScreen = m.arg1 == 1
                Link.learning = m.arg2 == 1
                Link.taken = m.data?.getIntArray("taken")?.toSet() ?: emptySet()

                val mode = m.data?.getString("autoStart")
                if (mode != null && AutoStartStore.set(this, mode)) {
                    Link.autoStart?.applyScope()
                }
            }
        }
        true
    })

    override fun onCreate() {
        super.onCreate()
        Link.appContext = applicationContext
    }

    override fun onBind(intent: Intent?): IBinder = messenger.binder

    override fun onUnbind(intent: Intent?): Boolean {
        Link.client = null
        Link.onScreen = false
        return false
    }
}

object Link {
    @Volatile
    var client: Messenger? = null

    @Volatile
    var onScreen = false

    @Volatile
    var taken: Set<Int> = emptySet()

    @Volatile
    var learning = false

    @Volatile
    var connected = false

    @Volatile
    var autoStart: AutoStartWatch? = null

    @Volatile
    var appContext: Context? = null

    fun send(message: Message): Boolean {
        val to = client ?: return false
        return try {
            to.send(message)
            true
        } catch (_: RemoteException) {
            client = null
            onScreen = false
            false
        }
    }

    fun pushStatus() {
        val message = Message.obtain(null, LinkService.STATUS, if (connected) 1 else 0, 0)
        appContext?.let { context ->
            message.data = Bundle().apply {
                putStringArrayList("autoStartNotes", ArrayList(AutoStartStore.notes(context)))
            }
        }
        send(message)
    }
}
