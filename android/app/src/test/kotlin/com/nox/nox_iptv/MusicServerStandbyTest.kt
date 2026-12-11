package com.nox.nox_iptv

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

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

        assertNull(MusicServerStandby.hint(lowPowerStandby = false, exempt = true, fireTv = false))
    }
}
