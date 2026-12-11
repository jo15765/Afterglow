package com.nox.nox_iptv

import android.content.Intent
import android.net.Uri
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

class SyncLinkBridge {
    private var channel: MethodChannel? = null
    private var pending: String? = null

    fun connect(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "vespertv/sync_link").also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "has" -> result.success(pending != null)
                    "take" -> {
                        result.success(pending)
                        pending = null
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun onIntent(intent: Intent?) {
        val data = intent?.data ?: return
        val code = codeOf(data) ?: return
        pending = code

        intent.data = null
        channel?.invokeMethod("link", null)
    }

    companion object {

        fun codeOf(uri: Uri): String? {
            val web = uri.scheme == "https" && uri.host == "pair.vespertv.app" &&
                (uri.path ?: "").trimEnd('/') == "/sync"
            val app = AppLinks.isOurs(uri.scheme) && uri.host == "sync"
            if (!web && !app) return null
            val raw = (if (web) uri.fragment else uri.getQueryParameter("c")) ?: return null
            val digits = raw.filter { it.isDigit() }
            return if (digits.length == 16) digits else null
        }
    }
}
