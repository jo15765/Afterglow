package com.nox.nox_iptv

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Settings > Startup > Open by itself: VesperTV's own part (AutoStart.kt). */
class AutoStartPolicyTest {
    @Test
    fun unknownChoicesAreOff() {
        assertEquals("off", AutoStartPolicy.normalize(null))
        assertEquals("off", AutoStartPolicy.normalize(""))
        assertEquals("off", AutoStartPolicy.normalize("always"))
        assertEquals("boot", AutoStartPolicy.normalize("boot"))
        assertEquals("wake", AutoStartPolicy.normalize("wake"))
    }

    @Test
    fun opensAfterARestartWhenAskedAndAndroidLetsIt() {
        assertTrue(AutoStartPolicy.openOnBoot("boot", overlayAllowed = true))
        // "Starts or wakes up" includes a restart.
        assertTrue(AutoStartPolicy.openOnBoot("wake", overlayAllowed = true))
    }

    @Test
    fun staysClosedWhenNotAskedOrNotAllowed() {
        assertFalse(AutoStartPolicy.openOnBoot("off", overlayAllowed = true))
        assertFalse(AutoStartPolicy.openOnBoot(null, overlayAllowed = true))
        // Without "Display over other apps" Android refuses a start from the background.
        assertFalse(AutoStartPolicy.openOnBoot("boot", overlayAllowed = false))
    }
}
