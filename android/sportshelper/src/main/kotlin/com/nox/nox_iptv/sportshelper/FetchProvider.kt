// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv.sportshelper

import android.content.ContentProvider
import android.content.ContentValues
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.util.Log
import java.io.FileNotFoundException
import java.io.InputStream
import java.net.HttpURLConnection

/**
 * VesperTV opens `content://com.nox.nox_iptv.sportshelper.fetch/get?u=<https link>` for reading and
 * gets a pipe: first line `<HTTP status> <Retry-After or ->`, then the body. The request runs in
 * this app, which the viewer leaves out of the VPN, so ESPN sees the viewer's own connection (the
 * same as turning the VPN off for Sports Trak alone). Only VesperTV, only [HelperRules.ALLOWED].
 */
class FetchProvider : ContentProvider() {
    override fun onCreate(): Boolean = true

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") throw SecurityException("read only")
        val context = context ?: throw FileNotFoundException("no context")
        val caller = callingPackage
        val pm = context.packageManager
        if (caller != HelperRules.VESPERTV ||
            pm.checkSignatures(context.packageName, caller) != PackageManager.SIGNATURE_MATCH
        ) {
            throw SecurityException("VesperTV only")
        }
        val target = HelperRules.allowed(uri.getQueryParameter("u"))
            ?: throw FileNotFoundException("not a score site")
        val pipe = ParcelFileDescriptor.createReliablePipe()
        val out = pipe[1]
        Thread({ fetch(target.toString(), out) }, "sports-helper-fetch").start()
        return pipe[0]
    }

    private fun fetch(url: String, out: ParcelFileDescriptor) {
        var connection: HttpURLConnection? = null
        try {
            connection = (java.net.URL(url).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 10_000
                readTimeout = 15_000
                instanceFollowRedirects = true
                setRequestProperty("Accept", "application/json")
                setRequestProperty("User-Agent", "VesperTV-SportsHelper/1.0")
            }
            val status = connection.responseCode
            val retryAfter = connection.getHeaderField("Retry-After")?.trim()
                ?.takeIf { it.isNotEmpty() && it.all(Char::isDigit) } ?: "-"
            val body: InputStream? = if (status >= 400) connection.errorStream else connection.inputStream
            ParcelFileDescriptor.AutoCloseOutputStream(out).use { stream ->
                stream.write("$status $retryAfter\n".toByteArray(Charsets.US_ASCII))
                if (body != null) {
                    val buffer = ByteArray(16 * 1024)
                    var total = 0
                    body.use {
                        while (true) {
                            val n = it.read(buffer)
                            if (n < 0) break
                            total += n
                            if (total > HelperRules.MAX_BYTES) break
                            stream.write(buffer, 0, n)
                        }
                    }
                }
            }
        } catch (e: Exception) {
            Log.w("SportsHelper", "fetch failed: ${e.javaClass.simpleName}")
            try {
                out.closeWithError(e.javaClass.simpleName)
            } catch (_: Exception) {
            }
        } finally {
            connection?.disconnect()
        }
    }

    override fun query(
        uri: Uri, projection: Array<out String>?, selection: String?,
        selectionArgs: Array<out String>?, sortOrder: String?,
    ): Cursor? = null

    override fun getType(uri: Uri): String? = null
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0
    override fun update(
        uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?,
    ): Int = 0
}
