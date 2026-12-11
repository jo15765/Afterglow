package com.nox.nox_iptv

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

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

        assertTrue(AutoStartPolicy.openOnBoot("wake", overlayAllowed = true))
    }

    @Test
    fun staysClosedWhenNotAskedOrNotAllowed() {
        assertFalse(AutoStartPolicy.openOnBoot("off", overlayAllowed = true))
        assertFalse(AutoStartPolicy.openOnBoot(null, overlayAllowed = true))

        assertFalse(AutoStartPolicy.openOnBoot("boot", overlayAllowed = false))
    }
}
