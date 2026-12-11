package com.nox.nox_iptv

import com.nox.nox_iptv.MusicOutputs.Device
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class MusicOutputsTest {
    @Test
    fun onlyTheOutputsAViewerPicksBetween() {
        val picked = MusicOutputs.pick(
            listOf(
                Device(1, "Pixel 9", ""),
                Device(2, "Pixel 9", ""),
                Device(7, "WH-1000XM5", "AA:BB"),
                Device(8, "WH-1000XM5", "AA:BB"),
                Device(18, "", ""),
                Device(21, "bus0", ""),
                Device(24, "Pixel 9", ""),
                Device(25, "", "0"),
                Device(28, "", ""),
                Device(22, "USB-C to 3.5mm", "card=1;device=0"),
            ),
        )
        assertEquals(listOf("speaker", "usb", "bluetooth"), picked.map { it.kind })
        assertEquals("bluetooth|AA:BB", picked.last().key)
        assertEquals("WH-1000XM5", picked.last().name)
    }

    @Test
    fun eachOutputOnce() {
        val picked = MusicOutputs.pick(
            listOf(
                Device(8, "Buds", "11:22"),
                Device(26, "Buds", "11:22"),
                Device(9, "SONY TV", ""),
                Device(9, "SONY TV", ""),
                Device(4, "Headphones", ""),
            ),
        )
        assertEquals(listOf("wired|Headphones", "bluetooth|11:22", "hdmi|SONY TV"), picked.map { it.key })
    }

    @Test
    fun keysOutliveAndroidsDeviceIds() {

        assertEquals("bluetooth|AA:BB", MusicOutputs.keyOf(Device(8, "Renamed buds", "AA:BB")))
        assertEquals("hdmi_arc|Soundbar", MusicOutputs.keyOf(Device(10, " Soundbar ", "")))
        assertNull(MusicOutputs.keyOf(Device(1, "Earpiece", "")))
    }

    @Test
    fun theGuessFollowsAndroidsOrderForMedia() {
        fun guess(vararg types: Int) = MusicOutputs.guessInUse(
            MusicOutputs.pick(types.map { Device(it, "d$it", "") }),
        )
        assertEquals("bluetooth|d8", guess(2, 8))
        assertEquals("hdmi|d9", guess(9, 2))
        assertEquals("wired|d3", guess(9, 3))
        assertEquals("hearing|d23", guess(8, 23, 2))
        assertNull(guess())
    }
}
