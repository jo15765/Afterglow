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

/**
 * V-Musik's equalizer (V-Musik settings > Sound > Equalizer, Dart's MusicSound): ten bands from
 * 31 Hz to 16 kHz, a preamp, on / off. Only V-Musik's own player (MusicService) has it: live TV
 * and movies play through the vendored video player, untouched.
 *
 * Our own filters rather than android.media.audiofx.Equalizer: that one gives whatever bands the
 * device has (often 5, at frequencies that differ from box to box).
 */
class MusicEqSettings(val on: Boolean, gains: DoubleArray, preamp: Double) {
    /** dB per band ([MusicEqCore.FREQUENCIES]), held to [MAX_DB]. */
    val gainsDb: DoubleArray = DoubleArray(MusicEqCore.BANDS) { i ->
        val g = gains.getOrNull(i) ?: 0.0
        if (g.isFinite()) g.coerceIn(-MAX_DB, MAX_DB) else 0.0
    }
    val preampDb: Double = if (preamp.isFinite()) preamp.coerceIn(-MAX_DB, MAX_DB) else 0.0

    companion object {
        /** Dart offers ±12 dB; a little more is accepted, never more than this. */
        const val MAX_DB = 15.0
        val OFF = MusicEqSettings(false, DoubleArray(MusicEqCore.BANDS), 0.0)
    }
}

/** The settings the player's equalizer reads: written from Dart (MusicLink), read on the audio thread. */
object MusicEq {
    @Volatile
    var settings: MusicEqSettings = MusicEqSettings.OFF
}

/**
 * The maths, apart from media3 so the JVM tests reach it: per channel, ten peaking filters (the
 * RBJ "Audio EQ Cookbook" biquads, one octave wide), then a peak limiter.
 *
 * A change while a song plays glides: each band's gain (and the preamp) moves towards its new
 * value over ~30 ms, the filters redesigned every [BLOCK] frames, so dragging a band or picking a
 * preset never clicks. Boosts can push the sound past full scale: the limiter (instant attack,
 * 150 ms release, both channels together) keeps it under [LIMIT] instead of 16-bit samples
 * clipping hard. A band back at 0 dB is skipped; with every band and the preamp at 0 dB the
 * player gets the song's own samples, untouched ([idle]).
 */
class MusicEqCore(val sampleRate: Int, val channels: Int) {
    private val b0 = DoubleArray(BANDS)
    private val b1 = DoubleArray(BANDS)
    private val b2 = DoubleArray(BANDS)
    private val a1 = DoubleArray(BANDS)
    private val a2 = DoubleArray(BANDS)

    /** Transposed direct form II state, [channel * BANDS + band]. */
    private val z1 = DoubleArray(channels * BANDS)
    private val z2 = DoubleArray(channels * BANDS)

    /** The gains the filters have now (gliding towards the settings'). */
    private val gain = DoubleArray(BANDS)
    private val running = BooleanArray(BANDS)
    private var preampDb = 0.0

    /** The limiter's gain (1 = at rest). */
    private var envelope = 1.0

    /** A band too close to half the sample rate stays flat (16 kHz on a 32 kHz stream). */
    private val usable = BooleanArray(BANDS) { FREQUENCIES[it] < sampleRate * 0.45 }
    private val glide = 1 - exp(-BLOCK / (GLIDE_SECONDS * sampleRate))
    private val release = 1 - exp(-1.0 / (RELEASE_SECONDS * sampleRate))

    init {
        for (k in 0 until BANDS) design(k, 0.0)
    }

    private fun targetGain(t: MusicEqSettings, k: Int) = if (t.on && usable[k]) t.gainsDb[k] else 0.0

    private fun targetPreamp(t: MusicEqSettings) = if (t.on) t.preampDb else 0.0

    /** The samples go through as they are: everything at 0 dB, the limiter at rest, nothing to glide to. */
    fun idle(t: MusicEqSettings): Boolean {
        if (envelope != 1.0 || preampDb != 0.0 || targetPreamp(t) != 0.0) return false
        for (k in 0 until BANDS) if (running[k] || targetGain(t, k) != 0.0) return false
        return true
    }

    /**
     * Straight to [t], no glide: after a seek or a new stream there is nothing to be continuous
     * with.
     */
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

    /** [buf] holds [frames] interleaved frames, -1..1; filtered in place. */
    fun process(buf: DoubleArray, frames: Int, t: MusicEqSettings) {
        var start = 0
        while (start < frames) {
            val n = min(BLOCK, frames - start)
            val preFrom = dbToGain(preampDb)
            step(t)
            val preTo = dbToGain(preampDb)
            for (i in 0 until n) {
                // The preamp ramps sample by sample inside the block (no steps to hear).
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
            // A broken sample (never from 16-bit PCM) would leave the filters ringing NaN for good.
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

    /** One block closer to the settings: gains and preamp glide, changed bands are redesigned. */
    private fun step(t: MusicEqSettings) {
        for (k in 0 until BANDS) {
            val want = targetGain(t, k)
            val now = gain[k]
            if (now == want) continue
            val next = if (abs(want - now) < SNAP_DB) want else now + (want - now) * glide
            gain[k] = next
            design(k, next)
            if (next == 0.0) {
                // Flat again: an exact pass-through, so the band is skipped; what's left of its
                // state is next to nothing by now.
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

        /** One octave per band (Q = √2): neighbours overlap a little, as on a graphic equalizer. */
        const val Q = 1.41

        /** Frames between filter redesigns while gains glide. */
        const val BLOCK = 32
        const val GLIDE_SECONDS = 0.03
        const val SNAP_DB = 0.005

        /** -0.3 dBFS: the limiter's ceiling. */
        const val LIMIT = 0.966
        const val RELEASE_SECONDS = 0.15

        fun dbToGain(db: Double): Double = 10.0.pow(db / 20.0)

        /** Peaking filter (b0, b1, b2, a1, a2; a0 = 1). 0 dB = an exact pass-through. */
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

        /** The whole curve's level at [frequency] in dB (preamp included): what the filters do. */
        fun responseDb(settings: MusicEqSettings, frequency: Double, sampleRate: Int): Double {
            if (!settings.on) return 0.0
            val w = 2 * PI * frequency / sampleRate
            var db = settings.preampDb
            for (k in 0 until BANDS) {
                val c = coefficients(FREQUENCIES[k], settings.gainsDb[k], sampleRate)
                // |H(e^jw)| = |b0 + b1 e^-jw + b2 e^-2jw| / |1 + a1 e^-jw + a2 e^-2jw|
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

/**
 * The equalizer in MusicService's audio sink (DefaultAudioSink's processors). media3 hands its
 * processors 16-bit PCM (float output is off); float is filtered too, any other format goes past
 * untouched (the processor stays inactive rather than failing the song).
 */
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
        // Native order whatever the buffer says (media3's own are native already).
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
        // A seek or a new stream: the filters start clean, on the settings as they are now.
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
