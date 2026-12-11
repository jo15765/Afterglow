package com.nox.nox_iptv.remotebuttons

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AutoStartPolicyTest {
    private val home = "com.google.android.apps.tv.launcherx"
    private val homes = setOf(home)
    private val projectivy = "com.spocky.projengmenu"

    @Test
    fun unknownChoicesAreOff() {
        assertEquals("off", AutoStartPolicy.normalize(null))
        assertEquals("off", AutoStartPolicy.normalize("sometimes"))
        assertEquals("wake", AutoStartPolicy.normalize("wake"))
    }

    @Test
    fun wakingUpOpensVesperTvOverTheHomeScreen() {
        assertTrue(AutoStartPolicy.openOnWake("wake", false, home, homes))

        assertTrue(AutoStartPolicy.openOnWake("wake", false, null, homes))

        assertTrue(AutoStartPolicy.openOnWake("wake", false, "com.netflix.ninja", emptySet()))
    }

    @Test
    fun wakingUpLeavesAnotherAppAlone() {

        assertFalse(AutoStartPolicy.openOnWake("wake", false, "com.netflix.ninja", homes))
        assertFalse(
            AutoStartPolicy.openOnWake("wake", false, "com.google.android.youtube.tv", homes)
        )
    }

    @Test
    fun projectivyOverGoogleTvCountsAsTheHomeScreen() {

        assertTrue(AutoStartPolicy.openOnWake("wake", false, projectivy, homes))

        val launcher = "com.example.launcher"
        assertTrue(AutoStartPolicy.openOnWake("wake", false, launcher, homes + launcher))
        assertTrue(
            AutoStartPolicy.openAfterConnect("boot", 40_000L, false, projectivy, homes)
        )

        assertFalse(
            AutoStartPolicy.openOnWake("wake", false, "com.netflix.ninja", homes + projectivy)
        )
    }

    @Test
    fun wakingUpDoesNothingWhenNotAskedOrAlreadyThere() {
        assertFalse(AutoStartPolicy.openOnWake("boot", false, home, homes))
        assertFalse(AutoStartPolicy.openOnWake("off", false, home, homes))
        assertFalse(AutoStartPolicy.openOnWake("wake", true, home, homes))
    }

    @Test
    fun aRestartOpensItForBothChoicesOnlyRightAfterTheStart() {
        val justStarted = 40_000L
        assertTrue(AutoStartPolicy.openAfterConnect("boot", justStarted, false, null, homes))
        assertTrue(AutoStartPolicy.openAfterConnect("wake", justStarted, false, home, homes))
        assertFalse(AutoStartPolicy.openAfterConnect("off", justStarted, false, null, homes))

        assertFalse(
            AutoStartPolicy.openAfterConnect(
                "boot", AutoStartPolicy.BOOT_WINDOW_MS + 1, false, null, homes
            )
        )
        assertFalse(AutoStartPolicy.openAfterConnect("boot", justStarted, true, null, homes))
    }

    @Test
    fun theSystemAndTheScreensaverDontCountAsTheAppInFront() {
        assertTrue(AutoStartPolicy.ignoresWindow("com.android.systemui", null))
        assertTrue(AutoStartPolicy.ignoresWindow("com.google.android.backdrop", null))
        assertTrue(
            AutoStartPolicy.ignoresWindow(
                "com.example.clock", "android.service.dreams.DreamActivity"
            )
        )
        assertTrue(AutoStartPolicy.ignoresWindow("com.android.dreams.basic", null))
        assertFalse(AutoStartPolicy.ignoresWindow("com.netflix.ninja", "com.netflix.Main"))
        assertFalse(AutoStartPolicy.ignoresWindow(home, null))
    }
}
