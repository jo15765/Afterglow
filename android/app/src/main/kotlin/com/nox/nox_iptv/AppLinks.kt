// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import android.content.Context

object AppLinks {
    fun isAlpha(context: Context): Boolean = context.packageName.endsWith(".alpha")

    fun scheme(context: Context): String = if (isAlpha(context)) "vespertv-alpha" else "vespertv"

    fun isOurs(scheme: String?): Boolean = scheme == "vespertv" || scheme == "vespertv-alpha"
}
