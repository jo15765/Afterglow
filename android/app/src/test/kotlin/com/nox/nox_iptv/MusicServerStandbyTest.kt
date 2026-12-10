package com.nox.nox_iptv

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The V-Musik server settings' standby hint (MusicServerService.kt). */
class MusicServerStandbyTest {
    @Test
    fun lowPowerStandbyCutsTheNetworkUnlessTheAppIsExempt() {
        assertEquals(
            MusicServerStandby.LOW_POWER_STANDBY,
            MusicServerStandby.hint(lowPowerStandby = true, exempt = false, fireTv = false)
        )
        assertNull(MusicServerStandby.hint(lowPowerStandby = true, exempt = true, fireTv = false))
    }

    @Test
    fun fireTvGetsItsOwnHint() {
        assertEquals(
            MusicServerStandby.FIRE_TV,
            MusicServerStandby.hint(lowPowerStandby = false, exempt = false, fireTv = true)
        )
    }

    @Test
    fun otherBoxesHaveNone() {
        assertNull(MusicServerStandby.hint(lowPowerStandby = false, exempt = false, fireTv = false))
        // Exempt means nothing without Low Power Standby.
        assertNull(MusicServerStandby.hint(lowPowerStandby = false, exempt = true, fireTv = false))
    }
}
