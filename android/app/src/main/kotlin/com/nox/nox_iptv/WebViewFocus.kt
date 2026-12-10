// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import android.app.Activity
import android.view.View
import android.view.ViewGroup
import android.webkit.WebView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * V-Musik settings > Sign in on this TV: Google's page in a web view (flutter_inappwebview). A remote
 * never touches the screen, so the web view never got Android's focus and the D-pad never reached the
 * page's fields (apple session, alpha 1198 on the TV emulator: only the Flutter view focused). Dart
 * lets every key of that page through unhandled (`KeyEventResult.skipRemainingHandlers`, so FlutterView
 * hands it on to the focused Android view) and calls `focus` here once the page shows: the web view on
 * top takes the focus, and its own D-pad navigation and keyboard work as in a TV browser.
 */
object WebViewFocus {
    fun connect(activity: Activity, messenger: BinaryMessenger) {
        MethodChannel(messenger, "vespertv/webview_focus").setMethodCallHandler { call, result ->
            when (call.method) {
                "focus" -> result.success(focusTop(activity.window.decorView))
                else -> result.notImplemented()
            }
        }
    }

    /** The shown web view drawn last (on top) takes the focus. */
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
