package com.nox.nox_iptv

import android.content.Context
import java.io.File
import kotlin.math.abs

internal object JavaCrashNote {
    private const val FILE = "vespertv_java_crash.txt"

    const val MAX_LINES = 24

    const val MATCH_MS = 60_000L

    fun install(context: Context) {
        val file = File(context.filesDir, FILE)
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            try {
                file.writeText(format(System.currentTimeMillis(), thread.name, error))
            } catch (_: Throwable) {

            }
            previous?.uncaughtException(thread, error)
        }
    }

    fun format(atMs: Long, threadName: String, error: Throwable): String {
        val trace = mutableListOf<String>()
        val seen = HashSet<Throwable>()
        var t: Throwable? = error
        while (t != null && seen.add(t) && trace.size < MAX_LINES) {
            trace += (if (t === error) "" else "Caused by: ") + t.toString()
            t.stackTrace.take(if (t === error) 8 else 5).forEach { trace += "    at $it" }
            t = t.cause
        }
        val lines = trace.take(MAX_LINES)

            .map { it.replace(Regex("""\b\w+://\S+"""), "<url>") }
        return (listOf(atMs.toString(), "thread $threadName") + lines).joinToString("\n")
    }

    fun linesFor(context: Context, exitMs: Long): List<String> = try {
        val file = File(context.filesDir, FILE)
        linesFrom(if (file.isFile) file.readText() else null, exitMs)
    } catch (_: Exception) {
        emptyList()
    }

    fun linesFrom(note: String?, exitMs: Long): List<String> {
        if (note.isNullOrBlank()) return listOf("  (no trace kept)")
        val lines = note.lines()
        val at = lines.first().trim().toLongOrNull() ?: return listOf("  (no trace kept)")
        if (abs(exitMs - at) > MATCH_MS) return listOf("  (no trace kept)")
        return lines.drop(1).filter { it.isNotBlank() }.map { "  $it" }
    }
}
