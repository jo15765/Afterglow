package com.nox.nox_iptv

import com.nox.nox_iptv.MusicOutputs.Device
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** V-Musik settings > Sound > Output: which of Android's outputs a viewer is offered (MusicOutputs.kt). */
class MusicOutputsTest {
    @Test
    fun onlyTheOutputsAViewerPicksBetween() {
        val picked = MusicOutputs.pick(
            listOf(
                Device(1, "Pixel 9", ""), // earpiece
                Device(2, "Pixel 9", ""), // speaker
                Device(7, "WH-1000XM5", "AA:BB"), // Bluetooth for calls
                Device(8, "WH-1000XM5", "AA:BB"), // Bluetooth for music
                Device(18, "", ""), // telephony
                Device(21, "bus0", ""), // a car's bus
                Device(24, "Pixel 9", ""), // the "safe" alarm speaker
                Device(25, "", "0"), // remote submix
                Device(28, "", ""), // echo reference
                Device(22, "USB-C to 3.5mm", "card=1;device=0"), // USB headset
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
                Device(8, "Buds", "11:22"), // classic Bluetooth
                Device(26, "Buds", "11:22"), // the same buds over LE audio
                Device(9, "SONY TV", ""), // HDMI, one entry per format
                Device(9, "SONY TV", ""),
                Device(4, "Headphones", ""),
            ),
        )
        assertEquals(listOf("wired|Headphones", "bluetooth|11:22", "hdmi|SONY TV"), picked.map { it.key })
    }

    @Test
    fun keysOutliveAndroidsDeviceIds() {
        // No id in the key: the same headphones keep their key when they connect again.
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
