// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The engine's protocol 1 records (nuvio-usenet-engine cmd/nuvio-usenet/main.go, internal/engine/server.go). */
class UsenetEngineTest {
    @Test
    fun openRequest_carriesTheStreamSelectionAndNuviosDefaults() {
        val request = UsenetEngine.openRequest(
            mapOf(
                "nzbUrl" to "https://addon.example/nzb/abc.nzb",
                "servers" to listOf("nntps://u:p@news.example:563/20", 7),
                "fileIdx" to 2,
                "fileMustInclude" to "S01E03",
                "season" to 1,
                "episode" to 3,
                "headers" to mapOf("Referer" to "https://addon.example/"),
            ),
            keep = "old-session",
            lowMemory = false,
        )
        assertEquals("old-session", request.getString("keepSessionId"))
        assertEquals("https://addon.example/nzb/abc.nzb", request.getString("nzbUrl"))
        assertEquals(1, request.getJSONArray("servers").length())
        assertEquals(2, request.getInt("fileIdx"))
        assertEquals("S01E03", request.getString("fileMustInclude"))
        assertEquals(1, request.getInt("season"))
        assertEquals(3, request.getInt("episode"))
        val headers = request.getJSONObject("headers")
        assertEquals("https://addon.example/", headers.getString("Referer"))
        assertEquals("VesperTV", headers.getString("User-Agent"))
        val config = request.getJSONObject("config")
        assertEquals("balanced", config.getString("profile"))
        assertTrue(config.getBoolean("cacheNzb"))
        assertFalse(config.getBoolean("allowPrivateNetwork"))
        assertEquals(5, config.getInt("maxMissingArticles"))
        assertEquals(2, config.getInt("maxConsecutiveMissing"))
    }

    @Test
    fun openRequest_keepsNothingWithoutAPlayingSession_andAnAddonUserAgentWins() {
        val request = UsenetEngine.openRequest(
            mapOf(
                "nzbUrl" to "https://addon.example/a.nzb",
                "headers" to mapOf("user-agent" to "AIOStreams"),
            ),
            keep = null,
            lowMemory = true,
        )
        assertEquals("", request.getString("keepSessionId"))
        assertFalse(request.has("fileIdx"))
        assertFalse(request.has("season"))
        assertEquals("AIOStreams", request.getJSONObject("headers").getString("user-agent"))
        assertFalse(request.getJSONObject("headers").has("User-Agent"))
        assertEquals("low-memory", request.getJSONObject("config").getString("profile"))
    }

    @Test
    fun bootstrap_holdsTheTokenCertificatesMemoryAndCache() {
        val boot = UsenetEngine.bootstrap("t".repeat(64), "/cache/usenet-nzb", 144, listOf("PEM"))
        val parsed = JSONObject(boot.toString())
        assertEquals(64, parsed.getString("token").length)
        assertEquals("/cache/usenet-nzb", parsed.getString("nzbCacheDir"))
        assertEquals(144, parsed.getInt("memoryMiB"))
        assertEquals("PEM", parsed.getJSONArray("certificates").getString(0))
    }

    @Test
    fun readyPort_readsProtocolOneOnly() {
        assertEquals(41234, UsenetEngine.readyPort("{\"protocol\":1,\"port\":41234}"))
        assertTrue(runCatching { UsenetEngine.readyPort("{\"protocol\":2,\"port\":41234}") }.isFailure)
        assertTrue(runCatching { UsenetEngine.readyPort("{\"protocol\":1,\"port\":0}") }.isFailure)
        assertTrue(runCatching { UsenetEngine.readyPort("Usenet sidecar stopped") }.isFailure)
    }
}
