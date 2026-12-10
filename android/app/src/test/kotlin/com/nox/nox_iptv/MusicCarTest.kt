// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Android Auto's V-Musik (MusicCar.kt, MusicArtProvider.kt): ids, pages, covers. */
class MusicCarTest {
    @Test
    fun listsAreFoldersAndSongsAreNot() {
        assertTrue(MusicCarIds.isFolder(MusicCarIds.ROOT))
        assertTrue(MusicCarIds.isFolder("quick"))
        assertTrue(MusicCarIds.isFolder("p|pabc"))
        assertTrue(MusicCarIds.isFolder("c|VLPLxyz"))
        assertFalse(MusicCarIds.isFolder("s|quick|0|dQw4w9WgXcQ"))
        assertFalse(MusicCarIds.isFolder(""))
    }

    @Test
    fun pagesNeverLongerThanAsked() {
        val songs = (0 until 25).toList()
        // No paging: the whole list (media3 asks Int.MAX_VALUE).
        assertEquals(songs, MusicCarIds.page(songs, 0, Int.MAX_VALUE))
        assertEquals((10 until 20).toList(), MusicCarIds.page(songs, 1, 10))
        assertEquals((20 until 25).toList(), MusicCarIds.page(songs, 2, 10))
        assertEquals(emptyList<Int>(), MusicCarIds.page(songs, 3, 10))
        // A big page number times a big size: no overflow into a wrong page.
        assertEquals(emptyList<Int>(), MusicCarIds.page(songs, 5, Int.MAX_VALUE))
        assertEquals(emptyList<Int>(), MusicCarIds.page(songs, -1, 10))
        assertEquals(emptyList<Int>(), MusicCarIds.page(songs, 0, 0))
    }

    @Test
    fun onlyYouTubeMusicCoversOverHttps() {
        assertTrue(MusicCarArt.allowed("https://lh3.googleusercontent.com/abc=w300-h300-l90-rj"))
        assertTrue(MusicCarArt.allowed("https://yt3.ggpht.com/abc=s300"))
        assertTrue(MusicCarArt.allowed("https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg"))
        assertFalse(MusicCarArt.allowed("http://lh3.googleusercontent.com/abc"))
        assertFalse(MusicCarArt.allowed("https://example.com/cover.jpg"))
        assertFalse(MusicCarArt.allowed("https://evilgoogleusercontent.com/abc"))
        assertFalse(MusicCarArt.allowed("https://lh3.googleusercontent.com.example.com/abc"))
        assertFalse(MusicCarArt.allowed("file:///data/data/com.nox.nox_iptv/shared_prefs/x.xml"))
        assertFalse(MusicCarArt.allowed("not a link"))
    }

    @Test
    fun aCoverIsServedOnlyOnceListed() {
        val url = "https://lh3.googleusercontent.com/listed-${System.nanoTime()}=w300-h300"
        val key = MusicCarArt.keyOf(url)
        assertTrue(MusicCarArt.isKey(key))
        assertNull(MusicCarArt.urlFor(key))
        assertEquals(key, MusicCarArt.remember(url))
        assertEquals(url, MusicCarArt.urlFor(key))
        assertNull(MusicCarArt.remember("https://example.com/x.jpg"))
        assertFalse(MusicCarArt.isKey("../../shared_prefs"))
        assertFalse(MusicCarArt.isKey(key.uppercase()))
    }

    @Test
    fun theCacheKeepsTheNewestCovers() {
        val dir = Files.createTempDirectory("vmusik_car_art").toFile()
        try {
            val now = System.currentTimeMillis()
            val files = (0 until MusicCarArt.KEEP + 5).map { i ->
                File(dir, MusicCarArt.keyOf("https://i.ytimg.com/$i")).apply {
                    writeText("x")
                    setLastModified(now - i * 1000L)
                }
            }
            val notACover = File(dir, "notes.txt").apply { writeText("keep") }
            MusicCarArt.trim(dir)
            assertTrue(files.take(MusicCarArt.KEEP).all { it.isFile })
            assertTrue(files.drop(MusicCarArt.KEEP).none { it.exists() })
            assertTrue(notACover.isFile)
        } finally {
            dir.deleteRecursively()
        }
    }
}
