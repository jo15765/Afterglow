package com.nox.nox_iptv

import android.content.Context
import android.os.Build
import android.util.Log
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.io.OutputStream
import java.net.HttpURLConnection
import java.net.URL

object DownloadPolicy {
    private const val PREFS = "vesper_download_policy"
    const val WHILE_PLAYING = 625_000L

    @Volatile var speed = "watch"

    @Volatile private var playing: Map<String, Int> = emptyMap()
    @Volatile private var playingAt = 0L
    val streams: Map<String, Int>
        get() = if (System.currentTimeMillis() - playingAt > 3 * 60_000) emptyMap() else playing

    fun setStreams(value: Map<String, Int>) {
        playing = value
        playingAt = System.currentTimeMillis()
    }

    fun clearStreams() {
        playing = emptyMap()
    }

    fun load(context: Context) {
        speed = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString("speed", "watch") ?: "watch"
    }

    fun setSpeed(context: Context, value: String) {
        speed = value
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString("speed", value).apply()
    }

    fun rate(d: Download): Long {

        if (d.fromNetwork) return Long.MAX_VALUE
        var r = when (speed) {
            "none" -> Long.MAX_VALUE
            "10" -> 1_250_000L
            "25" -> 3_125_000L
            "50" -> 6_250_000L

            else -> if (d.total > 0 && d.durationSec > 60) {
                maxOf(500_000L, d.total / d.durationSec * 5 / 4)
            } else {
                1_500_000L
            }
        }
        if (streams.isNotEmpty()) r = minOf(r, WHILE_PLAYING)
        return r
    }

    fun blocked(d: Download): String? {
        if (d.account.isEmpty()) return null
        val limit = if (d.maxConnections > 0) d.maxConnections else 1
        val used = (streams[d.account] ?: 0) +
            RecorderService.active.values.count { it.account == d.account }
        return if (used >= limit) "connection" else null
    }
}

class Download(
    private val context: Context,
    item: JSONObject,
    private val onChange: (Download) -> Unit,
    private val onDone: (Download) -> Unit,
) {
    val id: String = item.getString("id")
    val url: String = item.getString("url")
    val title: String = item.optString("title", "Download")
    val path: String = item.getString("path")
    private val statusPath: String = item.optString("statusPath", "$path.status")
    val account: String = item.optString("account", "")
    val maxConnections: Int = item.optInt("maxConnections", 1)
    val durationSec: Long = item.optLong("durationSec", 0L)
    val startAt: Long = item.optLong("startAt", 0L)
    private val minFreeBytes = item.optLong("minFreeBytes", 1L shl 30)
    private val maxBytes = item.optLong("maxBytes", 0L)
    private val headers: Map<String, String> = item.optJSONObject("headers")?.let { h ->
        h.keys().asSequence().associateWith { h.optString(it) }
    } ?: emptyMap()

    private val details: String? = item.optString("details", "").ifEmpty { null }

    val fromNetwork = NetworkFolder.isSmb(url)

    @Volatile var bytes = 0L
    @Volatile var total = 0L
    @Volatile var state = "queued"
    @Volatile private var note = ""
    @Volatile private var error = ""
    @Volatile private var stopReason: String? = null
    @Volatile private var conn: HttpURLConnection? = null
    private val startedAt = System.currentTimeMillis()
    private var lastStatusAt = 0L

    val finished get() = state == "done" || state == "stopped" || state == "failed"
    val thread = Thread({ run() }, "dl-$id")

    private class Pause : IOException()

    private class Fatal(msg: String) : IOException(msg)

    fun stop(reason: String) {
        if (stopReason == null) stopReason = reason
        try { conn?.disconnect() } catch (_: Exception) {}
        thread.interrupt()
    }

    private fun run() {
        readStatus()
        val target = RecTarget.of(context, path)
        var failures = 0
        var bytesAtFailure = -1L
        var stateBefore = ""
        while (stopReason == null) {
            val reason = if (!RecorderService.turnOf(this)) "queue" else DownloadPolicy.blocked(this)
            if (reason != null) {
                state = if (reason == "queue") "queued" else "paused"
                note = reason
                if (state != stateBefore) {
                    writeStatus()
                    onChange(this)
                }
                stateBefore = state
                if (!sleep(2000)) break
                continue
            }
            try {
                state = "downloading"
                note = ""
                if (stateBefore != state) {
                    writeStatus()
                    onChange(this)
                }
                stateBefore = state
                transfer(target)
                state = "done"
                break
            } catch (_: Pause) {

            } catch (e: Fatal) {
                error = e.message ?: "failed"
                state = "failed"
                break
            } catch (e: InterruptedException) {
                break
            } catch (e: Throwable) {
                if (stopReason != null) break
                error = when {
                    (NetworkFolder.isSmb(path) || fromNetwork) && e !is IOException ->
                        NetworkFolder.describe(e)
                    e is IOException && !e.message.isNullOrBlank() -> e.message!!
                    else -> e.toString()
                }

                if (bytes > bytesAtFailure) failures = 0
                bytesAtFailure = bytes
                failures++
                Log.w(RecorderService.TAG, "$id: ${e.javaClass.simpleName} ${e.message} (try $failures)")

                if (failures > 40) {
                    state = "failed"
                    break
                }
                if (!sleep(if (failures <= 3) 2000L else 30_000L)) break
            }
        }
        if (stopReason != null && state != "done" && state != "failed") state = stopReason!!
        writeStatus()
        if (state == "done") NetworkFolder.writeDetails(context, path, details)
        onDone(this)
    }

    private fun sleep(ms: Long): Boolean = try {
        Thread.sleep(ms)
        true
    } catch (_: InterruptedException) {
        false
    }

    private fun readStatus() {
        try {
            val f = File(statusPath)
            if (!f.exists()) return
            val o = JSONObject(f.readText())
            total = o.optLong("total", 0L)
        } catch (_: Exception) {}
    }

    private fun open(from: Long): HttpURLConnection {
        var target = URL(url)
        repeat(8) {
            val c = target.openConnection() as HttpURLConnection
            c.instanceFollowRedirects = false
            c.connectTimeout = 20000
            c.readTimeout = 30000
            c.setRequestProperty("User-Agent", "VesperTV (Linux;Android ${Build.VERSION.RELEASE}) ExoPlayerLib/1.4.1")
            c.setRequestProperty("Accept", "*/*")
            for ((k, v) in headers) c.setRequestProperty(k, v)
            if (from > 0) c.setRequestProperty("Range", "bytes=$from-")
            val code = c.responseCode
            if (code in 300..399) {
                val loc = c.getHeaderField("Location") ?: throw IOException("redirect without Location")
                c.disconnect()
                target = URL(target, loc)
                return@repeat
            }
            return c
        }
        throw IOException("too many redirects")
    }

    private fun copyFromNetwork(target: RecTarget): Boolean {
        var (input, size) = try {
            NetworkFolder.input(context, url, bytes)
        } catch (e: java.io.FileNotFoundException) {
            throw Fatal("The file is no longer in the network folder")
        }
        var append = bytes > 0
        if (bytes > size) {

            input.close()
            bytes = 0
            append = false
            input = NetworkFolder.input(context, url, 0).first
        }
        total = size
        input.use { stream ->
            if (bytes >= total) return true
            val free = target.freeBytes()
            if (maxBytes in 1 until total) throw Fatal("Bigger than the space left for recordings")
            if (free != Long.MAX_VALUE && free - (total - bytes) < minFreeBytes) {
                throw Fatal("Not enough storage space")
            }
            target.open(append).use { out -> pump(stream, out, target) }
        }
        if (bytes < total) throw IOException("copy cut short")
        return true
    }

    private fun transfer(target: RecTarget): Boolean {
        bytes = try { target.length() } catch (e: IOException) { throw e } catch (e: Throwable) {
            throw IOException(NetworkFolder.describe(e))
        }
        if (total > 0 && bytes >= total) return true
        if (fromNetwork) return copyFromNetwork(target)
        val c = open(bytes)
        conn = c
        try {
            val code = c.responseCode
            var append = bytes > 0
            when {
                code == 416 -> {

                    if (bytes > 0 && (total == 0L || bytes >= total)) return true
                    append = false
                }
                code == 200 -> append = false
                code == 206 -> {}

                code == 401 || code == 403 || code == 458 || code == 509 ->
                    throw IOException("The provider refused the download (HTTP $code)")
                code == 404 || code == 410 -> throw Fatal("The file is gone at the provider (HTTP $code)")
                else -> throw IOException("HTTP $code")
            }
            if (!append) bytes = 0
            val range = c.getHeaderField("Content-Range")
            val length = c.getHeaderField("Content-Length")?.toLongOrNull() ?: -1L
            total = Regex("/(\\d+)$").find(range ?: "")?.groupValues?.get(1)?.toLongOrNull()
                ?: if (length > 0) bytes + length else total
            val type = (c.contentType ?: "").lowercase()

            val page = (type.startsWith("text/") || type.contains("json")) &&
                (total <= 0 || total < 5L * 1024 * 1024)
            if (page || type.contains("mpegurl")) {
                val text = try {
                    c.inputStream.use { it.readNBytesCompat(300) }.toString(Charsets.UTF_8)
                } catch (_: Exception) { "" }
                throw Fatal(
                    if (type.contains("mpegurl")) "This stream is a playlist (HLS), not a file. It can't be downloaded."
                    else "The link sent a page, not a video" + (if (text.isNotBlank()) ": " + text.replace(Regex("<[^>]*>"), " ").trim().take(120) else "")
                )
            }

            if (total in 1 until 5L * 1024 * 1024) {
                throw Fatal("The source sent a short clip, not the file. Try again later or pick another stream.")
            }
            if (total > 0) {
                val left = total - bytes

                if (maxBytes in 1 until total) throw Fatal("Bigger than the space left for recordings")
                val free = target.freeBytes()
                if (free != Long.MAX_VALUE && free - left < minFreeBytes) throw Fatal("Not enough storage space")
            }
            target.open(append).use { out -> pump(c.inputStream, out, target) }
            if (total > 0 && bytes < total) throw IOException("connection closed early")
            return true
        } finally {
            try { c.disconnect() } catch (_: Exception) {}
            conn = null
        }
    }

    private fun pump(input: java.io.InputStream, out: OutputStream, target: RecTarget) {
        val buf = ByteArray(if (fromNetwork) 1024 * 1024 else 64 * 1024)
        var windowStart = System.currentTimeMillis()
        var windowBytes = 0L
        var rate = DownloadPolicy.rate(this)
        while (true) {
            if (stopReason != null) throw InterruptedException()
            if (DownloadPolicy.blocked(this) != null) throw Pause()
            val n = input.read(buf)
            if (n < 0) return
            if (n == 0) continue
            out.write(buf, 0, n)
            bytes += n

            val r = DownloadPolicy.rate(this)
            if (r != rate) {
                rate = r
                windowStart = System.currentTimeMillis()
                windowBytes = 0
            }
            if (rate != Long.MAX_VALUE) {
                windowBytes += n
                val due = windowBytes * 1000 / rate
                val spent = System.currentTimeMillis() - windowStart
                if (due > spent) Thread.sleep(minOf(due - spent, 2000))
                if (windowBytes > rate * 20) {
                    windowStart = System.currentTimeMillis()
                    windowBytes = 0
                }
            }
            val now = System.currentTimeMillis()
            if (now - lastStatusAt > 3000) {
                lastStatusAt = now
                if (maxBytes in 1..bytes) throw Fatal("Bigger than the space left for recordings")
                val free = target.freeBytes()
                if (free != Long.MAX_VALUE && free < minFreeBytes) throw Fatal("Not enough storage space")
                writeStatus()
                onChange(this)
            }
        }
    }

    private fun java.io.InputStream.readNBytesCompat(max: Int): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        val buf = ByteArray(max)
        var left = max
        while (left > 0) {
            val n = read(buf, 0, left)
            if (n <= 0) break
            out.write(buf, 0, n)
            left -= n
        }
        return out.toByteArray()
    }

    fun writeStatus() {
        try {
            val now = System.currentTimeMillis()
            val o = JSONObject()
                .put("state", state)
                .put("bytes", bytes)
                .put("total", total)
                .put("note", note)
                .put("startedAt", startedAt)
                .put("updatedAt", now)
                .put("error", error)
            if (finished) o.put("endedAt", now)
            val f = File(statusPath)
            f.parentFile?.mkdirs()
            val tmp = File("$statusPath.tmp")
            tmp.writeText(o.toString())
            tmp.renameTo(f)
        } catch (e: Exception) {
            Log.w(RecorderService.TAG, "$id: status write failed: $e")
        }
    }
}
