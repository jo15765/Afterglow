// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv.sportshelper

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/** The helper fetches Sports Trak's score sites over https and nothing else: never an open proxy. */
class HelperRulesTest {
    @Test
    fun scoreSitesOverHttps_areAllowed() {
        val espn = HelperRules.allowed(
            "https://site.api.espn.com/apis/site/v2/sports/hockey/nhl/scoreboard?dates=20261203")
        assertNotNull(espn)
        assertEquals("site.api.espn.com", espn!!.host)
        assertNotNull(HelperRules.allowed("https://www.thesportsdb.com/api/v1/json/123/eventsday.php?d=2026-12-03"))
        assertNotNull(HelperRules.allowed("https://SITE.WEB.API.ESPN.COM/apis/site/v2/sports/cricket/scorepanel"))
        assertNotNull(HelperRules.allowed("https://api.stats.cfl.ca:443/teams"))
    }

    @Test
    fun anythingElse_isRefused() {
        assertNull(HelperRules.allowed(null))
        assertNull(HelperRules.allowed("http://site.api.espn.com/apis/x"))
        assertNull(HelperRules.allowed("https://example.com/"))
        assertNull(HelperRules.allowed("https://site.api.espn.com.evil.test/"))
        assertNull(HelperRules.allowed("https://user:pw@site.api.espn.com/"))
        assertNull(HelperRules.allowed("https://site.api.espn.com:8443/"))
        assertNull(HelperRules.allowed("https://provider.example:8080/live/u/p/1.ts"))
        assertNull(HelperRules.allowed("file:///data/data/com.nox.nox_iptv/x"))
        assertNull(HelperRules.allowed("not a url"))
    }
}
