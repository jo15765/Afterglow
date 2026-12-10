// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import android.content.Intent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * V-Musik > YouTube Music account > Use your phone: the TV's QR opens a page the TV serves on the
 * Wi-Fi, and its "Open VesperTV" button opens this app with `vespertv://ytm?h=&t=&k=&n=`
 * (`vespertv-alpha://` for the alpha). Dart signs in to Google on this phone and sends the sign-in
 * to the TV over the Wi-Fi (`lib/services/music/ytm_link.dart`). Like [SyncLinkBridge], the link
 * waits here until the app's screens are up.
 */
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
        // Once: recreating the activity must not open the sign-in again.
        intent.data = null
        channel?.invokeMethod("link", null)
    }
}
