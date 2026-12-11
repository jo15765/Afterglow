// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv.sportshelper

import java.net.URI

object HelperRules {

    val ALLOWED = setOf(
        "site.api.espn.com",
        "site.web.api.espn.com",
        "www.thesportsdb.com",
        "cflscoreboard.cfl.ca",
        "api.stats.cfl.ca",
    )

    const val VESPERTV = "com.nox.nox_iptv"

    const val MAX_BYTES = 8 * 1024 * 1024

    fun allowed(url: String?): URI? {
        if (url == null || url.length > 2048) return null
        val uri = try {
            URI(url)
        } catch (_: Exception) {
            return null
        }
        if (uri.scheme != "https" || uri.rawUserInfo != null) return null
        if (uri.port != -1 && uri.port != 443) return null
        val host = uri.host?.lowercase() ?: return null
        return if (host in ALLOWED) uri else null
    }
}
