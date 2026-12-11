package com.nox.nox_iptv

import android.app.Activity
import android.os.Build
import android.view.Display
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.abs
import kotlin.math.roundToInt

class DisplayModes(private val activity: Activity) {
    fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            result.success(null)
            return
        }
        when (call.method) {
            "match" -> {
                val fps = call.argument<Double>("fps") ?: 0.0
                val width = call.argument<Int>("width") ?: 0
                val height = call.argument<Int>("height") ?: 0
                val rate = call.argument<Boolean>("rate") ?: false
                val only5060 = call.argument<Boolean>("only5060") ?: false
                val resolution = call.argument<Boolean>("resolution") ?: false
                activity.runOnUiThread {
                    result.success(match(fps, width, height, rate, only5060, resolution))
                }
            }
            "reset" -> activity.runOnUiThread {
                setPreferred(0)
                result.success(null)
            }
            "modes" -> activity.runOnUiThread {
                val display = display()
                result.success(display?.supportedModes?.map(::describe))
            }
            else -> result.notImplemented()
        }
    }

    @Suppress("DEPRECATION")
    private fun display(): Display? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) activity.display
        else activity.windowManager.defaultDisplay

    private fun match(
        fps: Double, width: Int, height: Int,
        rate: Boolean, only5060: Boolean, resolution: Boolean,
    ): String? {
        val display = display() ?: return null
        val modes = display.supportedModes.toList()
        val current = display.mode
        val target = DisplayModePicker.pick(
            modes.map { DisplayModePicker.Mode(it.modeId, it.physicalWidth, it.physicalHeight, it.refreshRate.toDouble()) },
            DisplayModePicker.Mode(current.modeId, current.physicalWidth, current.physicalHeight, current.refreshRate.toDouble()),
            fps, width, height, rate, only5060, resolution,
        ) ?: return null
        if (target == current.modeId) return "same"
        setPreferred(target)
        return modes.firstOrNull { it.modeId == target }?.let(::describe)
    }

    private fun setPreferred(modeId: Int) {
        val window = activity.window ?: return
        val params = window.attributes
        if (params.preferredDisplayModeId == modeId) return
        params.preferredDisplayModeId = modeId
        window.attributes = params
    }

    private fun describe(mode: Display.Mode) =
        "${mode.physicalWidth}x${mode.physicalHeight} ${"%.2f".format(java.util.Locale.ROOT, mode.refreshRate)} Hz"
}

object DisplayModePicker {
    data class Mode(val id: Int, val width: Int, val height: Int, val refresh: Double)

    private val standardRates = doubleArrayOf(23.976, 24.0, 25.0, 29.97, 30.0, 50.0, 59.94, 60.0)

    fun snap(fps: Double): Double? {
        if (fps <= 0) return null
        val best = standardRates.minByOrNull { abs(it - fps) } ?: return null
        return if (abs(best - fps) <= 1.0) best else null
    }

    fun pick(
        modes: List<Mode>, current: Mode, fps: Double, width: Int, height: Int,
        rate: Boolean, only5060: Boolean, resolution: Boolean,
    ): Int? {
        if (modes.isEmpty() || (!rate && !resolution)) return null

        val sizes = modes.map { it.width to it.height }.distinct()
            .filter { it.first >= 1920 && it.second >= 1080 }
            .ifEmpty { listOf(current.width to current.height) }
        val size = if (resolution && width > 0 && height > 0) {
            sizes.filter { it.first >= width * 0.95 && it.second >= height * 0.95 }
                .minByOrNull { it.first * it.second }
                ?: sizes.maxByOrNull { it.first * it.second }!!
        } else {
            current.width to current.height
        }
        val atSize = modes.filter { it.width == size.first && it.height == size.second }
        if (atSize.isEmpty()) return null

        val video = if (rate) snap(fps) else null
        val wanted: Double? = when {
            video == null -> null

            video == 25.0 || video == 50.0 -> 50.0
            video == 29.97 || video == 59.94 -> 59.94
            video == 30.0 || video == 60.0 -> 60.0
            only5060 -> null
            else -> video
        }
        val chosen = if (wanted == null) {
            atSize.minByOrNull { abs(it.refresh - current.refresh) }
        } else {
            atSize.filter { multipleOf(it.refresh, wanted) }

                .minWithOrNull(compareBy<Mode> { (it.refresh / wanted).roundToInt() }
                    .thenBy { abs(it.refresh / (it.refresh / wanted).roundToInt() - wanted) })
                ?: if (resolution) atSize.minByOrNull { abs(it.refresh - current.refresh) } else null
        }
        return chosen?.id
    }

    private fun multipleOf(refresh: Double, fps: Double): Boolean {
        val k = (refresh / fps).roundToInt()
        if (k < 1 || k > 5) return false

        return abs(refresh / k - fps) <= fps * 0.002 + 0.06
    }
}
