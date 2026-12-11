// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import android.app.Activity
import android.view.View
import android.view.ViewGroup
import android.webkit.WebView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

object WebViewFocus {
    fun connect(activity: Activity, messenger: BinaryMessenger) {
        MethodChannel(messenger, "vespertv/webview_focus").setMethodCallHandler { call, result ->
            when (call.method) {
                "focus" -> result.success(focusTop(activity.window.decorView))
                else -> result.notImplemented()
            }
        }
    }

    private fun focusTop(root: View): Boolean {
        val web = topWebView(root) ?: return false
        web.isFocusable = true
        web.isFocusableInTouchMode = true
        return web.requestFocus(View.FOCUS_DOWN)
    }

    private fun topWebView(view: View): WebView? {
        if (!view.isShown) return null
        if (view is WebView) return view
        if (view is ViewGroup) {
            for (i in view.childCount - 1 downTo 0) {
                topWebView(view.getChildAt(i))?.let { return it }
            }
        }
        return null
    }
}
