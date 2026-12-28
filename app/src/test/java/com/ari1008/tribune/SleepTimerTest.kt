// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import com.ari1008.tribune.player.SleepTimer
import com.ari1008.tribune.player.SleepTimer.Choice
import com.ari1008.tribune.player.SleepTimer.Playing
import com.ari1008.tribune.player.StillWatching
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SleepTimerTest {
    @Test fun `half an hour later, closes once and forgets`() = runBlocking {
        var stops = 0
        val timer = SleepTimer(this, halfHourMs = 60).apply { onStop = { stops++ } }
        timer.choose(Choice.HALF_HOUR, Playing.Movie)
        assertTrue(timer.stopsAt != null); assertFalse(timer.stopsAtEnd)
        delay(250)
        assertEquals(1, stops); assertEquals(Choice.OFF, timer.choice); assertFalse(timer.isSoon)
    }

    @Test fun `warns in the last minute, and can be taken back`() = runBlocking {
        var stops = 0
        val timer = SleepTimer(this, halfHourMs = 400).apply { onStop = { stops++ } }
        timer.choose(Choice.HALF_HOUR, Playing.Episode)
        delay(50); assertTrue(timer.isSoon)
        timer.choose(Choice.OFF, Playing.Episode)
        assertFalse(timer.isSoon); assertNull(timer.stopsAt)
        delay(500); assertEquals(0, stops)
    }

    @Test fun `the end of a title has no hour, a programme's has`() = runBlocking {
        val timer = SleepTimer(this)
        timer.choose(Choice.END, Playing.Episode)
        assertTrue(timer.stopsAtEnd); assertNull(timer.stopsAt)
        val end = System.currentTimeMillis() + 3_600_000
        timer.choose(Choice.END, Playing.Programme(end))
        assertFalse(timer.stopsAtEnd); assertEquals(end, timer.stopsAt)
        timer.cancel()
    }

    @Test fun `a channel without a guide has no end to offer`() = runBlocking {
        val timer = SleepTimer(this)
        assertEquals(listOf(Choice.OFF, Choice.HALF_HOUR), Playing.Channel.choices)
        timer.choose(Choice.END, Playing.Channel)
        assertEquals(Choice.OFF, timer.choice)
    }

    @Test fun `the end of the last title closes`() = runBlocking {
        var stops = 0
        val timer = SleepTimer(this).apply { onStop = { stops++ } }
        timer.choose(Choice.END, Playing.Movie); timer.finish()
        assertEquals(1, stops); assertFalse(timer.stopsAtEnd)
    }

    @Test fun `asks at the end of the third episode without a touch`() {
        val there = StillWatching()
        assertFalse(there.mustAsk); there.episodeStartedAlone()
        assertFalse(there.mustAsk); there.episodeStartedAlone()
        assertTrue(there.mustAsk)
        there.touched(); assertFalse(there.mustAsk)
    }
}
