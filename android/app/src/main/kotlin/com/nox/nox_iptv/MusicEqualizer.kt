// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.log10
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin

class MusicEqSettings(val on: Boolean, gains: DoubleArray, preamp: Double) {

    val gainsDb: DoubleArray = DoubleArray(MusicEqCore.BANDS) { i ->
        val g = gains.getOrNull(i) ?: 0.0
        if (g.isFinite()) g.coerceIn(-MAX_DB, MAX_DB) else 0.0
    }
    val preampDb: Double = if (preamp.isFinite()) preamp.coerceIn(-MAX_DB, MAX_DB) else 0.0

    companion object {

        const val MAX_DB = 15.0
        val OFF = MusicEqSettings(false, DoubleArray(MusicEqCore.BANDS), 0.0)
    }
}

object MusicEq {
    @Volatile
    var settings: MusicEqSettings = MusicEqSettings.OFF
}

class MusicEqCore(val sampleRate: Int, val channels: Int) {
    private val b0 = DoubleArray(BANDS)
    private val b1 = DoubleArray(BANDS)
    private val b2 = DoubleArray(BANDS)
    private val a1 = DoubleArray(BANDS)
    private val a2 = DoubleArray(BANDS)

    private val z1 = DoubleArray(channels * BANDS)
    private val z2 = DoubleArray(channels * BANDS)

    private val gain = DoubleArray(BANDS)
    private val running = BooleanArray(BANDS)
    private var preampDb = 0.0

    private var envelope = 1.0

    private val usable = BooleanArray(BANDS) { FREQUENCIES[it] < sampleRate * 0.45 }
    private val glide = 1 - exp(-BLOCK / (GLIDE_SECONDS * sampleRate))
    private val release = 1 - exp(-1.0 / (RELEASE_SECONDS * sampleRate))

    init {
        for (k in 0 until BANDS) design(k, 0.0)
    }

    private fun targetGain(t: MusicEqSettings, k: Int) = if (t.on && usable[k]) t.gainsDb[k] else 0.0

    private fun targetPreamp(t: MusicEqSettings) = if (t.on) t.preampDb else 0.0

    fun idle(t: MusicEqSettings): Boolean {
        if (envelope != 1.0 || preampDb != 0.0 || targetPreamp(t) != 0.0) return false
        for (k in 0 until BANDS) if (running[k] || targetGain(t, k) != 0.0) return false
        return true
    }

    fun reset(t: MusicEqSettings) {
        z1.fill(0.0)
        z2.fill(0.0)
        envelope = 1.0
        preampDb = targetPreamp(t)
        for (k in 0 until BANDS) {
            gain[k] = targetGain(t, k)
            design(k, gain[k])
            running[k] = gain[k] != 0.0
        }
    }

    fun process(buf: DoubleArray, frames: Int, t: MusicEqSettings) {
        var start = 0
        while (start < frames) {
            val n = min(BLOCK, frames - start)
            val preFrom = dbToGain(preampDb)
            step(t)
            val preTo = dbToGain(preampDb)
            for (i in 0 until n) {

                val pre = preFrom + (preTo - preFrom) * (i + 1) / n
                val base = (start + i) * channels
                var peak = 0.0
                for (c in 0 until channels) {
                    var x = buf[base + c] * pre
                    val s0 = c * BANDS
                    for (k in 0 until BANDS) {
                        if (!running[k]) continue
                        val s = s0 + k
                        val y = b0[k] * x + z1[s]
                        z1[s] = b1[k] * x - a1[k] * y + z2[s]
                        z2[s] = b2[k] * x - a2[k] * y
                        x = y
                    }
                    buf[base + c] = x
                    val ax = abs(x)
                    if (ax > peak) peak = ax
                }
                envelope += (1.0 - envelope) * release
                if (envelope > 0.999999) envelope = 1.0
                if (peak * envelope > LIMIT) envelope = LIMIT / peak
                if (envelope != 1.0) {
                    for (c in 0 until channels) buf[base + c] *= envelope
                }
            }

            val last = (start + n) * channels - 1
            if (!buf[last].isFinite() || !envelope.isFinite()) {
                z1.fill(0.0)
                z2.fill(0.0)
                envelope = 1.0
                for (i in start * channels..last) if (!buf[i].isFinite()) buf[i] = 0.0
            }
            start += n
        }
    }

    private fun step(t: MusicEqSettings) {
        for (k in 0 until BANDS) {
            val want = targetGain(t, k)
            val now = gain[k]
            if (now == want) continue
            val next = if (abs(want - now) < SNAP_DB) want else now + (want - now) * glide
            gain[k] = next
            design(k, next)
            if (next == 0.0) {

                running[k] = false
                for (c in 0 until channels) {
                    z1[c * BANDS + k] = 0.0
                    z2[c * BANDS + k] = 0.0
                }
            } else {
                running[k] = true
            }
        }
        val wantPre = targetPreamp(t)
        if (preampDb != wantPre) {
            preampDb = if (abs(wantPre - preampDb) < SNAP_DB) wantPre else preampDb + (wantPre - preampDb) * glide
        }
    }

    private fun design(k: Int, gainDb: Double) {
        val c = coefficients(FREQUENCIES[k], gainDb, sampleRate)
        b0[k] = c[0]
        b1[k] = c[1]
        b2[k] = c[2]
        a1[k] = c[3]
        a2[k] = c[4]
    }

    companion object {
        const val BANDS = 10
        val FREQUENCIES = doubleArrayOf(31.0, 62.0, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0)

        const val Q = 1.41

        const val BLOCK = 32
        const val GLIDE_SECONDS = 0.03
        const val SNAP_DB = 0.005

        const val LIMIT = 0.966
        const val RELEASE_SECONDS = 0.15

        fun dbToGain(db: Double): Double = 10.0.pow(db / 20.0)

        fun coefficients(frequency: Double, gainDb: Double, sampleRate: Int): DoubleArray {
            if (frequency >= sampleRate * 0.45) return doubleArrayOf(1.0, 0.0, 0.0, 0.0, 0.0)
            val a = 10.0.pow(gainDb / 40.0)
            val w0 = 2 * PI * frequency / sampleRate
            val alpha = sin(w0) / (2 * Q)
            val cosW = cos(w0)
            val a0 = 1 + alpha / a
            return doubleArrayOf(
                (1 + alpha * a) / a0,
                -2 * cosW / a0,
                (1 - alpha * a) / a0,
                -2 * cosW / a0,
                (1 - alpha / a) / a0,
            )
        }

        fun responseDb(settings: MusicEqSettings, frequency: Double, sampleRate: Int): Double {
            if (!settings.on) return 0.0
            val w = 2 * PI * frequency / sampleRate
            var db = settings.preampDb
            for (k in 0 until BANDS) {
                val c = coefficients(FREQUENCIES[k], settings.gainsDb[k], sampleRate)

                val nr = c[0] + c[1] * cos(w) + c[2] * cos(2 * w)
                val ni = -(c[1] * sin(w) + c[2] * sin(2 * w))
                val dr = 1 + c[3] * cos(w) + c[4] * cos(2 * w)
                val di = -(c[3] * sin(w) + c[4] * sin(2 * w))
                db += 20 * log10(hypot(nr, ni) / hypot(dr, di))
            }
            return db
        }
    }
}

@OptIn(UnstableApi::class)
class MusicEqualizerProcessor(
    private val settings: () -> MusicEqSettings = { MusicEq.settings },
) : BaseAudioProcessor() {
    private var core: MusicEqCore? = null
    private var scratch = DoubleArray(0)

    override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        val encoding = inputAudioFormat.encoding
        if (encoding != C.ENCODING_PCM_16BIT && encoding != C.ENCODING_PCM_FLOAT) {
            return AudioProcessor.AudioFormat.NOT_SET
        }
        return inputAudioFormat
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val format = inputAudioFormat
        val float = format.encoding == C.ENCODING_PCM_FLOAT
        val sampleBytes = if (float) 4 else 2
        val channels = maxOf(1, format.channelCount)
        val frames = inputBuffer.remaining() / (sampleBytes * channels)
        if (frames <= 0) {
            inputBuffer.position(inputBuffer.limit())
            return
        }
        val bytes = frames * sampleBytes * channels
        val output = replaceOutputBuffer(bytes)
        val target = settings()
        val eq = core?.takeIf { it.sampleRate == format.sampleRate && it.channels == channels }
            ?: MusicEqCore(format.sampleRate, channels).also {
                it.reset(target)
                core = it
            }

        val input = inputBuffer.slice().order(ByteOrder.nativeOrder())
        if (eq.idle(target)) {
            input.limit(bytes)
            output.put(input)
        } else {
            val n = frames * channels
            if (scratch.size < n) scratch = DoubleArray(n)
            val buf = scratch
            if (float) {
                for (i in 0 until n) {
                    val v = input.getFloat().toDouble()
                    buf[i] = if (v.isFinite()) v else 0.0
                }
            } else {
                for (i in 0 until n) buf[i] = input.getShort() / 32768.0
            }
            eq.process(buf, frames, target)
            if (float) {
                for (i in 0 until n) output.putFloat(buf[i].toFloat())
            } else {
                for (i in 0 until n) {
                    output.putShort((buf[i] * 32768.0).roundToInt().coerceIn(-32768, 32767).toShort())
                }
            }
        }
        inputBuffer.position(inputBuffer.limit())
        output.flip()
    }

    override fun onFlush(streamMetadata: AudioProcessor.StreamMetadata) {

        core?.let {
            val format = inputAudioFormat
            if (it.sampleRate == format.sampleRate && it.channels == maxOf(1, format.channelCount)) {
                it.reset(settings())
            } else {
                core = null
            }
        }
    }

    override fun onReset() {
        core = null
        scratch = DoubleArray(0)
    }
}
