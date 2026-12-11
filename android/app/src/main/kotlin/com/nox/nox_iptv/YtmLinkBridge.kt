// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import android.content.Intent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

class YtmLinkBridge {
    private var channel: MethodChannel? = null
    private var pending: String? = null

    fun connect(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "vespertv/ytm_link").also {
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
        if (!AppLinks.isOurs(data.scheme) || data.host != "ytm") return
        pending = data.toString()

        intent.data = null
        channel?.invokeMethod("link", null)
    }
}
