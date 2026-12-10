package com.nox.nox_iptv

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin
import kotlin.math.sqrt

/** V-Musik's equalizer (MusicEqualizer.kt): the filters' maths, the glide, the limiter, the processor. */
class MusicEqualizerTest {
    private val rate = 44100

    private fun eq(vararg gains: Pair<Int, Double>, preamp: Double = 0.0, on: Boolean = true): MusicEqSettings {
        val g = DoubleArray(MusicEqCore.BANDS)
        for ((band, db) in gains) g[band] = db
        return MusicEqSettings(on, g, preamp)
    }

    /** Stereo sine(s) of [seconds], both channels alike. */
    private fun sines(seconds: Double, vararg tones: Pair<Double, Double>): DoubleArray {
        val frames = (seconds * rate).toInt()
        return DoubleArray(frames * 2) { i ->
            val t = (i / 2).toDouble() / rate
            tones.sumOf { (f, a) -> a * sin(2 * PI * f * t) }
        }
    }

    private fun rms(buf: DoubleArray, from: Int = 0): Double {
        var sum = 0.0
        for (i in from until buf.size) sum += buf[i] * buf[i]
        return sqrt(sum / (buf.size - from))
    }

    @Test
    fun eachBandReachesItsGainAtItsCentre() {
        for (band in 0 until MusicEqCore.BANDS) {
            val f = MusicEqCore.FREQUENCIES[band]
            assertEquals("band $f Hz", 6.0, MusicEqCore.responseDb(eq(band to 6.0), f, rate), 0.01)
            assertEquals("band $f Hz", -9.5, MusicEqCore.responseDb(eq(band to -9.5), f, rate), 0.01)
        }
        // One octave wide: far bands are left alone.
        assertEquals(0.0, MusicEqCore.responseDb(eq(0 to 12.0), 8000.0, rate), 0.05)
        assertEquals(0.0, MusicEqCore.responseDb(eq(9 to 12.0), 100.0, rate), 0.05)
        // The preamp moves everything; off = flat whatever the bands say.
        assertEquals(-3.0, MusicEqCore.responseDb(eq(preamp = -3.0), 777.0, rate), 1e-9)
        assertEquals(0.0, MusicEqCore.responseDb(eq(5 to 12.0, on = false), 1000.0, rate), 1e-9)
    }

    @Test
    fun zeroDecibelsIsAnExactPassThrough() {
        val c = MusicEqCore.coefficients(1000.0, 0.0, rate)
        assertEquals(1.0, c[0], 0.0)
        assertEquals(c[1], c[3], 0.0)
        assertEquals(c[2], c[4], 0.0)
        // A band at half the sample rate or above stays flat (16 kHz on a 32 kHz stream).
        assertArrayEquals(doubleArrayOf(1.0, 0.0, 0.0, 0.0, 0.0), MusicEqCore.coefficients(16000.0, 9.0, 32000), 0.0)
    }

    @Test
    fun offOrFlatLeavesTheSongAlone() {
        val core = MusicEqCore(rate, 2)
        assertTrue(core.idle(MusicEqSettings.OFF))
        assertTrue(core.idle(eq()))
        assertFalse(core.idle(eq(3 to 1.0)))
        assertFalse(core.idle(eq(preamp = -2.0)))
        // Bands set but switched off: idle too.
        assertTrue(core.idle(eq(3 to 6.0, preamp = 4.0, on = false)))
    }

    @Test
    fun aBoostedBandRaisesItsTone() {
        val core = MusicEqCore(rate, 2)
        val settings = eq(5 to 6.0)
        core.reset(settings)
        val input = sines(1.0, 1000.0 to 0.1)
        val buf = input.copyOf()
        core.process(buf, buf.size / 2, settings)
        val skip = rate // the first half second: the filters settle
        val gain = rms(buf, skip) / rms(input, skip)
        assertEquals(2.0, gain, 0.04) // +6 dB
        // A tone two octaves away barely moves.
        val low = sines(1.0, 250.0 to 0.1)
        val lowBuf = low.copyOf()
        MusicEqCore(rate, 2).apply { reset(settings) }.process(lowBuf, lowBuf.size / 2, settings)
        assertEquals(1.0, rms(lowBuf, skip) / rms(low, skip), 0.08)
    }

    @Test
    fun theLimiterKeepsBoostsUnderFullScale() {
        val core = MusicEqCore(rate, 2)
        val settings = eq(0 to 12.0, 1 to 12.0, 2 to 12.0, preamp = 6.0)
        core.reset(settings)
        val buf = sines(2.0, 62.0 to 0.9, 3000.0 to 0.05)
        core.process(buf, buf.size / 2, settings)
        val peak = buf.maxOf { abs(it) }
        assertTrue("peak $peak", peak <= MusicEqCore.LIMIT + 1e-9)
        assertTrue("still loud: $peak", peak > 0.9)
    }

    @Test
    fun changesWhilePlayingGlideWithoutClicks() {
        // A 1 kHz tone; the 1 kHz band jumps to +12 dB, then the equalizer goes off, mid-stream.
        val amp = 0.1
        val core = MusicEqCore(rate, 2)
        val flat = eq()
        val loud = eq(5 to 12.0)
        core.reset(flat)
        val buf = sines(1.5, 1000.0 to amp)
        val frames = buf.size / 2
        val third = frames / 3
        // Process in player-sized pieces, switching between them.
        var at = 0
        while (at < frames) {
            val n = minOf(1024, frames - at)
            val piece = buf.copyOfRange(at * 2, (at + n) * 2)
            val settings = when {
                at < third -> flat
                at < 2 * third -> loud
                else -> MusicEqSettings.OFF
            }
            if (!core.idle(settings)) core.process(piece, n, settings)
            piece.copyInto(buf, at * 2)
            at += n
        }
        // The steepest a clean sine of the loudest amplitude (+12 dB) can move per sample.
        val steepest = 3.98 * amp * 2 * PI * 1000 / rate
        var worst = 0.0
        for (i in 2 until buf.size step 2) worst = maxOf(worst, abs(buf[i] - buf[i - 2]))
        assertTrue("jump $worst > $steepest", worst <= steepest * 1.05)
        // It did get louder in the middle, and back to the song itself at the end.
        val middle = buf.copyOfRange((third + rate / 4) * 2, 2 * third * 2)
        assertEquals(3.98 * amp / sqrt(2.0), rms(middle), 0.02)
        assertTrue(core.idle(MusicEqSettings.OFF))
    }

    @Test
    fun brokenSamplesDoNotPoisonTheFilters() {
        val core = MusicEqCore(rate, 1)
        val settings = eq(2 to 6.0)
        core.reset(settings)
        val buf = DoubleArray(256) { if (it == 10) Double.NaN else 0.1 }
        core.process(buf, 256, settings)
        assertTrue(buf.all { it.isFinite() })
        val after = DoubleArray(256) { 0.1 }
        core.process(after, 256, settings)
        assertTrue(after.all { it.isFinite() })
    }

    private fun pcm16(samples: ShortArray): ByteBuffer {
        val b = ByteBuffer.allocateDirect(samples.size * 2).order(ByteOrder.nativeOrder())
        samples.forEach { b.putShort(it) }
        b.flip()
        return b
    }

    private fun shorts(out: ByteBuffer): ShortArray {
        val s = out.order(ByteOrder.nativeOrder()).asShortBuffer()
        return ShortArray(s.remaining()).also { s.get(it) }
    }

    @Test
    fun theProcessorPassesTheSongThroughWhenOffAndFiltersWhenOn() {
        var settings = MusicEqSettings.OFF
        val processor = MusicEqualizerProcessor { settings }
        val format = AudioProcessor.AudioFormat(rate, 2, C.ENCODING_PCM_16BIT)
        assertEquals(format, processor.configure(format))
        processor.flush(AudioProcessor.StreamMetadata.DEFAULT)
        assertTrue(processor.isActive)

        val tone = ShortArray(rate * 2) { i -> (3000 * sin(2 * PI * 1000 * (i / 2) / rate)).toInt().toShort() }
        processor.queueInput(pcm16(tone))
        assertArrayEquals("off: the samples as they were", tone, shorts(processor.output))

        settings = eq(5 to 6.0)
        var louder = 0L
        var before = 0L
        repeat(2) {
            val input = pcm16(tone)
            processor.queueInput(input)
            assertFalse("all of it taken", input.hasRemaining())
            val out = shorts(processor.output)
            assertEquals(tone.size, out.size)
            if (it == 1) {
                louder = out.sumOf { s -> abs(s.toInt()).toLong() }
                before = tone.sumOf { s -> abs(s.toInt()).toLong() }
            }
        }
        assertEquals(2.0, louder.toDouble() / before, 0.05)

        // Full-scale pieces boosted: clamped to the limiter's ceiling, never wrapped around.
        settings = eq(preamp = 12.0)
        val loud = ShortArray(4096) { i -> if (i % 4 < 2) 32000 else -32000 }
        processor.queueInput(pcm16(loud))
        val out = shorts(processor.output)
        assertTrue(out.all { abs(it.toInt()) <= (MusicEqCore.LIMIT * 32768).toInt() + 1 })
    }

    @Test
    fun otherFormatsGoPastUntouched() {
        val processor = MusicEqualizerProcessor { eq(5 to 6.0) }
        val format = AudioProcessor.AudioFormat(rate, 2, C.ENCODING_PCM_24BIT)
        assertEquals(AudioProcessor.AudioFormat.NOT_SET, processor.configure(format))
        processor.flush(AudioProcessor.StreamMetadata.DEFAULT)
        assertFalse(processor.isActive)
    }

    @Test
    fun floatSamplesAreFilteredToo() {
        val processor = MusicEqualizerProcessor { eq(5 to -6.0) }
        val format = AudioProcessor.AudioFormat(rate, 1, C.ENCODING_PCM_FLOAT)
        processor.configure(format)
        processor.flush(AudioProcessor.StreamMetadata.DEFAULT)
        val n = rate
        val input = ByteBuffer.allocateDirect(n * 4).order(ByteOrder.nativeOrder())
        for (i in 0 until n) input.putFloat((0.2 * sin(2 * PI * 1000 * i / rate)).toFloat())
        input.flip()
        processor.queueInput(input)
        val out = processor.output.order(ByteOrder.nativeOrder()).asFloatBuffer()
        var sumIn = 0.0
        var sumOut = 0.0
        for (i in n / 2 until n) {
            val x = 0.2 * sin(2 * PI * 1000 * i / rate)
            sumIn += x * x
            val y = out.get(i).toDouble()
            sumOut += y * y
        }
        assertEquals(0.5, sqrt(sumOut / sumIn), 0.02) // -6 dB
    }
}
