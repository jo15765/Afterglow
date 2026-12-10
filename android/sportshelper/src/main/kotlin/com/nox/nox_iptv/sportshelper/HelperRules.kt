// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv.sportshelper

import java.net.URI

/**
 * What the Sports helper will fetch: HTTPS GETs to the score sites Sports Trak reads, nothing else.
 * Kept apart from [FetchProvider] (no Android types) so the JVM tests can check it.
 */
object HelperRules {
    /** Sports Trak's score sources: ESPN, TheSportsDB, the CFL. */
    val ALLOWED = setOf(
        "site.api.espn.com",
        "site.web.api.espn.com",
        "www.thesportsdb.com",
        "cflscoreboard.cfl.ca",
        "api.stats.cfl.ca",
    )

    /** VesperTV's package: the only app the helper answers (also signature-checked). */
    const val VESPERTV = "com.nox.nox_iptv"

    /** Bodies bigger than this are cut off (a busy NFL Sunday is a few hundred KB). */
    const val MAX_BYTES = 8 * 1024 * 1024

    /** [url] when it is an https link to an allowed host (no user info, no other port), else null. */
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
