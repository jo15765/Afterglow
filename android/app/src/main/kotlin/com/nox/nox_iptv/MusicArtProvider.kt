// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.util.Log
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL
import java.security.MessageDigest

/**
 * The covers in Android Auto's V-Musik lists. Android Auto loads a list item's picture only from an
 * address on the phone (content://), never from the web: each cover gets one here
 * (`content://<package>.vmusikart/<key>`, [uriFor]), and the first time the car opens it the picture
 * is downloaded into the app's cache, kept for the next drives (the oldest go past [MusicCarArt.KEEP]).
 *
 * Read only, and only covers V-Musik listed for the car ([MusicCarArt.remember]) or already cached:
 * another app on the phone can't make it download anything else. Now playing's cover doesn't need it
 * (media3 sends that one to the car as a picture).
 */
class MusicArtProvider : ContentProvider() {
    override fun onCreate() = true

    override fun getType(uri: Uri) = "image/*"

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") throw SecurityException("read only")
        val key = uri.lastPathSegment
        if (uri.pathSegments.size != 1 || key == null || !MusicCarArt.isKey(key)) {
            throw FileNotFoundException("not a V-Musik cover")
        }
        val ctx = context ?: throw FileNotFoundException(key)
        val dir = MusicCarArt.dir(ctx)
        val file = File(dir, key)
        if (!file.isFile) {
            val url = MusicCarArt.urlFor(key) ?: throw FileNotFoundException(key)
            try {
                MusicCarArt.download(url, file)
            } catch (e: IOException) {
                Log.w(MusicService.TAG, "car: cover not downloaded (${e.message})")
                throw FileNotFoundException(key)
            }
            MusicCarArt.trim(dir)
        }
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun query(
        uri: Uri, projection: Array<out String>?, selection: String?,
        selectionArgs: Array<out String>?, sortOrder: String?,
    ): Cursor? = null

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?) = 0

    override fun update(
        uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?,
    ) = 0

    companion object {
        /** [url]'s address for the car, null for a cover not from YouTube Music / YouTube. */
        fun uriFor(context: Context, url: String): Uri? {
            val key = MusicCarArt.remember(url) ?: return null
            return Uri.Builder()
                .scheme("content")
                .authority("${context.packageName}.vmusikart")
                .appendPath(key)
                .build()
        }
    }
}

/** [MusicArtProvider]'s rules: which covers, their keys, the cache. */
object MusicCarArt {
    /** Covers kept in the cache. */
    const val KEEP = 400

    /** A cover is a small picture; anything bigger isn't one. */
    private const val MAX_BYTES = 3 * 1024 * 1024

    /** Where YouTube Music's and YouTube's pictures come from. */
    private val HOSTS = listOf("googleusercontent.com", "ggpht.com", "ytimg.com")
    private val KEY = Regex("^[0-9a-f]{32}$")

    /** Covers listed for the car this run, by key (the app's process: a cached one needs none). */
    private val listed = object : LinkedHashMap<String, String>(256, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, String>?) = size > 2000
    }

    fun dir(context: Context) = File(context.cacheDir, "vmusik_car_art").apply { mkdirs() }

    fun isKey(name: String) = KEY.matches(name)

    /** An https picture from YouTube Music / YouTube. */
    fun allowed(url: String): Boolean {
        val uri = try {
            URI(url)
        } catch (_: Exception) {
            return false
        }
        val host = uri.host?.lowercase() ?: return false
        return uri.scheme == "https" && HOSTS.any { host == it || host.endsWith(".$it") }
    }

    fun keyOf(url: String): String =
        MessageDigest.getInstance("SHA-256").digest(url.toByteArray())
            .joinToString("") { "%02x".format(it) }
            .take(32)

    /** [url] may be served from now on: its key, null when it isn't a cover. */
    fun remember(url: String): String? {
        if (!allowed(url)) return null
        val key = keyOf(url)
        synchronized(listed) { listed[key] = url }
        return key
    }

    fun urlFor(key: String): String? = synchronized(listed) { listed[key] }

    fun download(url: String, file: File) {
        val conn = URL(url).openConnection() as HttpURLConnection
        val tmp = File(file.parentFile, "${file.name}.${Thread.currentThread().id}.part")
        try {
            conn.connectTimeout = 8_000
            conn.readTimeout = 10_000
            conn.instanceFollowRedirects = true
            conn.setRequestProperty("User-Agent", MusicService.USER_AGENT)
            if (conn.responseCode != 200) throw IOException("HTTP ${conn.responseCode}")
            conn.inputStream.use { input ->
                tmp.outputStream().use { output ->
                    val buf = ByteArray(16 * 1024)
                    var total = 0
                    while (true) {
                        val n = input.read(buf)
                        if (n < 0) break
                        total += n
                        if (total > MAX_BYTES) throw IOException("too big for a cover")
                        output.write(buf, 0, n)
                    }
                }
            }
            if (!tmp.renameTo(file) && !file.isFile) throw IOException("not saved")
        } finally {
            tmp.delete()
            conn.disconnect()
        }
    }

    /** The newest [KEEP] covers stay. */
    fun trim(dir: File) {
        val covers = dir.listFiles { f -> f.isFile && isKey(f.name) } ?: return
        if (covers.size <= KEEP) return
        covers.sortedByDescending { it.lastModified() }.drop(KEEP).forEach { it.delete() }
    }
}
