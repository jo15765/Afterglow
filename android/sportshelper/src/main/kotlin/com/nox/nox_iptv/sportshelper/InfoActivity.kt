// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv.sportshelper

import android.app.Activity
import android.graphics.Color
import android.os.Bundle
import android.util.TypedValue
import android.view.Gravity
import android.widget.ScrollView
import android.widget.TextView

/** What this app is for (opened from the launcher; nothing to set). Back closes it. */
class InfoActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val pad = (48 * resources.displayMetrics.density).toInt()
        val text = TextView(this).apply {
            setText(R.string.sports_helper_info)
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 20f)
            setLineSpacing(0f, 1.25f)
            setPadding(pad, pad, pad, pad)
            gravity = Gravity.START
            isFocusable = true
        }
        setContentView(ScrollView(this).apply {
            setBackgroundColor(Color.BLACK)
            addView(text)
        })
    }
}
