// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * WireGuard per playlist (Dart `PlaylistWireGuard`, channel `vespertv/wireguard`; owner, 2026-12-04:
 * "Wired guard. Per playlist."). Each tunnel the viewer imported runs in its own engine process:
 * `lib/<abi>/libvesper_wg.so`, VesperTV's Go program in android/wireguard (wireguard-go and its gVisor
 * network stack in user space: no VPN permission, no other app's traffic). Started here, never loaded.
 *
 * Protocol 1 (android/wireguard/main.go): the tunnel as one JSON line on stdin; `READY <control port>
 * <token> <protocol>` or `ERROR <reason>` on stdout; stdin held open = the tunnel stays (EOF, even this
 * app being killed, ends it). Dart asks the control port for relay ports (its own connections) and so
 * does the player (StreamTunnel.java, port + token from the stream's reserved header). The engine's
 * stderr lines (no host names, no keys) go to logcat and to Dart's Send log.
 */
object WireGuardEngine {
    const val TAG = "VesperWireGuard"
    private const val BINARY = "libvesper_wg.so"

    private class Running(val process: Process, val config: String, val control: Int, val token: String)

    class Failure(message: String) : Exception(message)

    private val worker = Executors.newSingleThreadExecutor { r ->
        Thread(r, "vesper-wg").apply { isDaemon = true }
    }
    private val readers = Executors.newCachedThreadPool { r ->
        Thread(r, "vesper-wg-io").apply { isDaemon = true }
    }
    private val main by lazy { Handler(Looper.getMainLooper()) }

    // Only touched on [worker].
    private val running = HashMap<String, Running>()

    /** The app's channel, for the engine's log lines (null while no engine is attached). */
    @Volatile
    var channel: MethodChannel? = null

    fun binary(context: Context) = File(context.applicationInfo.nativeLibraryDir, BINARY)

    fun handle(context: Context, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "available" -> result.success(binary(context).canExecute())
            "start" -> {
                val id = call.argument<String>("id")
                val config = call.argument<String>("config")
                if (id.isNullOrEmpty() || config.isNullOrEmpty()) {
                    result.error("args", "id and config", null)
                    return
                }
                worker.execute {
                    try {
                        val r = start(context, id, config)
                        main.post { result.success(mapOf("control" to r.control, "token" to r.token)) }
                    } catch (e: Failure) {
                        main.post { result.error("engine", e.message, null) }
                    } catch (e: Exception) {
                        Log.w(TAG, "start failed: ${e.javaClass.simpleName}")
                        main.post { result.error("engine", e.javaClass.simpleName, null) }
                    }
                }
            }
            "stop" -> {
                val id = call.argument<String>("id")
                worker.execute {
                    if (id != null) stop(id)
                    main.post { result.success(null) }
                }
            }
            "stopAll" -> worker.execute {
                for (id in running.keys.toList()) stop(id)
                main.post { result.success(null) }
            }
            else -> result.notImplemented()
        }
    }

    /** Every tunnel ends: the app's engine went away (a full exit). */
    fun stopAll() {
        worker.execute { for (id in running.keys.toList()) stop(id) }
    }

    private fun start(context: Context, id: String, config: String): Running {
        val current = running[id]
        if (current != null && isRunning(current.process) && current.config == config) return current
        if (current != null) stop(id)
        val binary = binary(context)
        if (!binary.canExecute()) throw Failure("not_in_build")
        // Go returns freed memory with MADV_FREE on Android, so it stayed in the RSS (UsenetEngine's note).
        val child = ProcessBuilder(binary.absolutePath)
            .apply { environment()["GODEBUG"] = "madvdontneed=1" }
            .start()
        readers.execute { relayLog(id, child, child.errorStream) }
        try {
            child.outputStream.write((config.trim() + "\n").toByteArray())
            child.outputStream.flush()
        } catch (e: IOException) {
            kill(child)
            throw Failure("engine exited")
        }
        val ready = readers.submit<String> {
            child.inputStream.bufferedReader().readLine() ?: "ERROR engine exited"
        }
        val line = try {
            ready.get(15, TimeUnit.SECONDS)
        } catch (e: Exception) {
            ready.cancel(true)
            "ERROR the engine didn't answer"
        }
        val parts = line.trim().split(' ')
        if (parts.size >= 3 && parts[0] == "READY") {
            val control = parts[1].toIntOrNull()
            if (control != null) {
                val r = Running(child, config, control, parts[2])
                running[id] = r
                Log.i(TAG, "tunnel started")
                return r
            }
        }
        kill(child)
        val reason = if (line.startsWith("ERROR ")) line.removePrefix("ERROR ").trim() else "the engine didn't start"
        Log.w(TAG, "tunnel didn't start: $reason")
        throw Failure(reason)
    }

    private fun stop(id: String) {
        val r = running.remove(id) ?: return
        kill(r.process)
        Log.i(TAG, "tunnel stopped")
    }

    private fun kill(child: Process) {
        try { child.outputStream.close() } catch (_: IOException) {}
        val deadline = System.currentTimeMillis() + 2_000
        while (isRunning(child) && System.currentTimeMillis() < deadline) Thread.sleep(20)
        if (isRunning(child)) child.destroy()
        try { child.inputStream.close() } catch (_: IOException) {}
    }

    private fun isRunning(child: Process): Boolean =
        try { child.exitValue(); false } catch (_: IllegalThreadStateException) { true }

    /** The engine's stderr: logcat + Dart's Send log; its end = the engine ended. */
    private fun relayLog(id: String, child: Process, input: InputStream) {
        try {
            input.bufferedReader().useLines { lines ->
                for (line in lines) {
                    Log.i(TAG, line)
                    val text = line.take(300)
                    main.post { channel?.invokeMethod("log", mapOf("id" to id, "line" to text)) }
                }
            }
        } catch (_: IOException) {
        }
        worker.execute {
            if (running[id]?.process === child) {
                running.remove(id)
                Log.w(TAG, "tunnel engine ended")
                main.post { channel?.invokeMethod("ended", mapOf("id" to id)) }
            }
        }
    }
}
