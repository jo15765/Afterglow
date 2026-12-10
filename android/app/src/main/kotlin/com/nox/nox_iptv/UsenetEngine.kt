// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv

import android.app.ActivityManager
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.KeyStore
import java.security.SecureRandom
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager

/**
 * Media Hub usenet streams (Dart `UsenetStreams`, channel `vespertv/usenet`) through the Nuvio usenet
 * engine (GPL-3.0, github.com/NuvioMedia/nuvio-usenet-engine; pinned in android/usenet). The APK carries
 * it as `lib/<abi>/libnuvio_usenet.so`, a Go PIE executable named so the installer puts it in the
 * executable nativeLibraryDir: it is started here, never loaded.
 *
 * Protocol 1, as NuvioTV's UsenetSidecar: a JSON bootstrap on stdin (random control token, Android's
 * trusted CA certificates: Go can't always find the system store, memory target, NZB cache folder); one
 * readiness line `{"protocol":1,"port":N}` on stdout; control over 127.0.0.1 with the bearer token.
 * `POST /sessions` opens an NZB and answers the media path (any HTTP client reads it, byte ranges
 * included); `DELETE /sessions/<id>` releases it. stdin stays open: EOF (this app ending, even killed)
 * ends the engine. stderr is read and thrown away (it can name providers). Provider logins come from
 * the add-on's `servers` and stay in memory; nothing here logs a link or a login.
 *
 * One session plays at a time: an open keeps the playing one (`keepSessionId`) until Dart closes it
 * after the player moved on; 30 s with nothing open stops the engine.
 */
object UsenetEngine {
    const val TAG = "VesperUsenet"
    private const val BINARY = "libnuvio_usenet.so"
    private const val IDLE_STOP_MS = 30_000L

    private val worker = Executors.newSingleThreadExecutor { r ->
        Thread(r, "vesper-usenet").apply { isDaemon = true }
    }
    private val readers = Executors.newCachedThreadPool { r ->
        Thread(r, "vesper-usenet-io").apply { isDaemon = true }
    }
    private val main by lazy { Handler(Looper.getMainLooper()) }

    // Only touched on [worker].
    private var process: Process? = null
    private var endpoint: String? = null
    private var token: String? = null
    private var current: String? = null
    private var idleMark = 0L

    class Failure(val scope: String, message: String) : Exception(message)

    fun binary(context: Context) = File(context.applicationInfo.nativeLibraryDir, BINARY)

    fun handle(context: Context, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "available" -> result.success(binary(context).canExecute())
            "open" -> {
                val args = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                worker.execute {
                    try {
                        val answer = open(context, args)
                        main.post { result.success(answer) }
                    } catch (e: Failure) {
                        main.post { result.error(e.scope, e.message, null) }
                    } catch (e: Exception) {
                        Log.w(TAG, "open failed: ${e.javaClass.simpleName}")
                        main.post { result.error("engine", e.javaClass.simpleName, null) }
                    }
                }
            }
            "close" -> {
                val id = call.argument<String>("id")
                worker.execute {
                    close(id)
                    main.post { result.success(null) }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun open(context: Context, args: Map<*, *>): Map<String, Any?> {
        if (args["nzbUrl"] !is String) throw Failure("source", "no NZB link")
        start(context)
        val request = openRequest(args, keep = current, lowMemory = lowMemory(context))
        val answer = control("POST", "/sessions", request.toString(), readTimeoutMs = 120_000)
        if (answer.code !in 200..299) {
            val scope = when (answer.failure) {
                "configuration" -> "engine"
                "provider" -> "provider"
                else -> "source"
            }
            Log.w(TAG, "open refused: HTTP ${answer.code} ($scope)")
            throw Failure(scope, answer.body.trim().take(240).ifBlank { "HTTP ${answer.code}" })
        }
        val json = JSONObject(answer.body)
        val id = json.getString("id")
        current = id
        idleMark = 0
        Log.i(TAG, "session open, ${json.optLong("size") shr 20} MB")
        return mapOf(
            "id" to id,
            "url" to endpoint + json.getString("path"),
            "filename" to json.optString("filename").ifBlank { null },
            "size" to json.optLong("size"),
        )
    }

    private fun close(id: String?) {
        if (id == null || endpoint == null) return
        try {
            control("DELETE", "/sessions/$id", null, readTimeoutMs = 2_000)
        } catch (_: Exception) {
        }
        if (id == current) current = null
        if (current == null) {
            val mark = System.nanoTime()
            idleMark = mark
            main.postDelayed({
                worker.execute { if (current == null && idleMark == mark) stop() }
            }, IDLE_STOP_MS)
        }
    }

    private fun start(context: Context) {
        val child = process
        if (child != null && isRunning(child) && endpoint != null) return
        stop()
        val binary = binary(context)
        if (!binary.canExecute()) throw Failure("engine", "the usenet engine isn't in this app")
        val secret = ByteArray(32).also { SecureRandom().nextBytes(it) }
            .joinToString("") { "%02x".format(it) }
        // Go returns freed memory with MADV_FREE on Android, so it stayed in the RSS (NuvioTV's note).
        val started = ProcessBuilder(binary.absolutePath)
            .apply { environment()["GODEBUG"] = "madvdontneed=1" }
            .start()
        process = started
        readers.execute { drain(started.errorStream) }
        val low = lowMemory(context)
        val boot = bootstrap(secret, File(context.cacheDir, "usenet-nzb").absolutePath,
            if (low) 96 else 144, trustedCertificates())
        started.outputStream.write((boot.toString() + "\n").toByteArray())
        started.outputStream.flush()
        val ready = readers.submit<String> {
            started.inputStream.bufferedReader().readLine() ?: throw IOException("engine exited")
        }
        try {
            val port = readyPort(ready.get(15, TimeUnit.SECONDS))
            endpoint = "http://127.0.0.1:$port"
            token = secret
            Log.i(TAG, "engine started${if (low) " (low memory)" else ""}")
        } catch (e: Exception) {
            ready.cancel(true)
            stop()
            Log.w(TAG, "engine didn't start: ${e.javaClass.simpleName}")
            throw Failure("engine", "the usenet engine didn't start")
        }
    }

    private fun stop() {
        val child = process
        process = null
        endpoint = null
        token = null
        current = null
        if (child == null) return
        try { child.outputStream.close() } catch (_: IOException) {}
        val deadline = System.currentTimeMillis() + 2_000
        while (isRunning(child) && System.currentTimeMillis() < deadline) Thread.sleep(20)
        if (isRunning(child)) child.destroy()
        try { child.inputStream.close() } catch (_: IOException) {}
        try { child.errorStream.close() } catch (_: IOException) {}
        Log.i(TAG, "engine stopped")
    }

    private class Answer(val code: Int, val body: String, val failure: String?)

    private fun control(method: String, path: String, body: String?, readTimeoutMs: Int): Answer {
        val conn = URL(endpoint + path).openConnection() as HttpURLConnection
        try {
            conn.requestMethod = method
            conn.connectTimeout = 5_000
            conn.readTimeout = readTimeoutMs
            conn.setRequestProperty("Authorization", "Bearer $token")
            if (body != null) {
                conn.doOutput = true
                conn.setRequestProperty("Content-Type", "application/json")
                conn.outputStream.use { it.write(body.toByteArray()) }
            }
            val code = conn.responseCode
            val stream = if (code in 200..299) conn.inputStream else conn.errorStream
            val text = stream?.bufferedReader()?.use { it.readText() }.orEmpty()
            return Answer(code, text, conn.getHeaderField("X-Usenet-Failure"))
        } finally {
            conn.disconnect()
        }
    }

    /** The engine's open request (OpenRequest + Selection + Config in its server.go). */
    internal fun openRequest(args: Map<*, *>, keep: String?, lowMemory: Boolean): JSONObject =
        JSONObject().apply {
            put("keepSessionId", keep ?: "")
            put("cacheScope", "unscoped")
            put("nzbUrl", args["nzbUrl"] as String)
            put("servers", JSONArray((args["servers"] as? List<*>).orEmpty().filterIsInstance<String>()))
            (args["fileIdx"] as? Number)?.let { put("fileIdx", it.toInt()) }
            (args["fileMustInclude"] as? String)?.takeIf { it.isNotBlank() }?.let { put("fileMustInclude", it) }
            (args["season"] as? Number)?.let { put("season", it.toInt()) }
            (args["episode"] as? Number)?.let { put("episode", it.toInt()) }
            val headers = JSONObject()
            (args["headers"] as? Map<*, *>)?.forEach { (k, v) ->
                if (k is String && v is String) headers.put(k, v)
            }
            if (headers.keys().asSequence().none { it.equals("User-Agent", ignoreCase = true) }) {
                headers.put("User-Agent", "VesperTV")
            }
            put("headers", headers)
            // NuvioTV's defaults (UsenetConfiguration).
            put("config", JSONObject().apply {
                put("profile", if (lowMemory) "low-memory" else "balanced")
                put("readAhead", 0)
                put("maxConnections", 0)
                put("fastMkvStartup", true)
                put("fastNzbFetch", true)
                put("cacheNzb", true)
                put("allowPrivateNetwork", false)
                put("holeFilling", false)
                put("maxMissingArticles", 5)
                put("maxConsecutiveMissing", 2)
            })
        }

    internal fun bootstrap(token: String, cacheDir: String, memoryMiB: Int, certificates: List<String>) =
        JSONObject().apply {
            put("token", token)
            put("nzbCacheDir", cacheDir)
            put("memoryMiB", memoryMiB)
            put("certificates", JSONArray(certificates))
        }

    /** The engine's one readiness line; anything else = it didn't start. */
    internal fun readyPort(line: String): Int {
        val record = JSONObject(line)
        require(record.getInt("protocol") == 1) { "protocol" }
        val port = record.getInt("port")
        require(port in 1..65535) { "port" }
        return port
    }

    private fun lowMemory(context: Context): Boolean {
        val am = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val info = ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }
        return am.isLowRamDevice || info.totalMem < 2_500L * 1024 * 1024
    }

    private fun trustedCertificates(): List<String> {
        val tmf = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm())
        tmf.init(null as KeyStore?)
        val trust = tmf.trustManagers.firstOrNull { it is X509TrustManager } as? X509TrustManager
            ?: return emptyList()
        return trust.acceptedIssuers.map { cert ->
            "-----BEGIN CERTIFICATE-----\n" +
                Base64.encodeToString(cert.encoded, Base64.NO_WRAP) +
                "\n-----END CERTIFICATE-----\n"
        }
    }

    private fun isRunning(child: Process): Boolean =
        try { child.exitValue(); false } catch (_: IllegalThreadStateException) { true }

    private fun drain(input: InputStream) {
        try {
            input.use { val bytes = ByteArray(4096); while (it.read(bytes) >= 0) Unit }
        } catch (_: IOException) {
        }
    }
}
