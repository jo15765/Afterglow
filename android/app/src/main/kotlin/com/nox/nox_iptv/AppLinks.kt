// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import android.content.Context

/**
 * The app's own link scheme: `vespertv`, or `vespertv-alpha` for the alpha build installed beside it
 * (`-PvesperAlpha=true`, app id com.nox.nox_iptv.alpha), so each app's launcher cards and sync links open
 * itself and never ask which app to use.
 */
object AppLinks {
    fun isAlpha(context: Context): Boolean = context.packageName.endsWith(".alpha")

    fun scheme(context: Context): String = if (isAlpha(context)) "vespertv-alpha" else "vespertv"

    /** A link of either app (a sync page's button names the regular one). */
    fun isOurs(scheme: String?): Boolean = scheme == "vespertv" || scheme == "vespertv-alpha"
}
