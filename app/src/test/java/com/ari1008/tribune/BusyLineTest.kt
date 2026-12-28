// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import com.ari1008.tribune.live.LinesInUse
import com.ari1008.tribune.live.SubscriptionLine
import com.ari1008.tribune.live.XtreamReply
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class BusyLineTest {
    private fun account(fields: String) = XtreamReply.linesInUse("""{"user_info":{"username":"u"$fields}}""")
    /** What [LinesInUse.full] makes of these answers, and how many it asked for. */
    private fun full(vararg answers: LinesInUse?): Pair<Int?, Int> = runBlocking {
        var asked = 0
        LinesInUse.full(0) { answers[asked++] } to asked
    }

    @Test fun `the panel says how many streams play and how many may`() {
        assertEquals(LinesInUse(1, 1), account(""","active_cons":"1","max_connections":"1""""))
        assertEquals(LinesInUse(0, 3), account(""","active_cons":0,"max_connections":3"""))
    }

    @Test fun `a panel that does not count says nothing`() {
        assertNull(account(""))
        assertNull(account(""","max_connections":"1""""))
        assertNull("no limit", account(""","active_cons":"1","max_connections":"0""""))
        assertNull(XtreamReply.linesInUse("oops"))
    }

    @Test fun `a line is full when as many play as may`() {
        assertTrue(LinesInUse(1, 1).isFull); assertTrue(LinesInUse(2, 1).isFull)
        assertFalse(LinesInUse(1, 2).isFull); assertFalse(LinesInUse(0, 1).isFull)
    }

    @Test fun `a refusal is a full line only when the panel says so twice`() {
        assertEquals(1 to 2, full(LinesInUse(1, 1), LinesInUse(1, 1)))
        assertEquals("closed a moment ago", null to 2, full(LinesInUse(1, 1), LinesInUse(0, 1)))
        assertEquals("another problem", null to 1, full(LinesInUse(0, 1)))
        assertEquals("a panel that does not count", null to 1, full(null))
        assertEquals("the second answer never came", null to 2, full(LinesInUse(1, 1), null))
    }

    @Test fun `a refused stream leaves nothing to wait for, and a closed one does`() {
        val line = SubscriptionLine()
        val player = Any()
        line.take(player)
        assertTrue(line.isOurs())
        line.release(player, refused = true)
        assertFalse(line.isOurs()); assertFalse(line.lingers())
        line.take(player); line.release(player)
        assertTrue(line.lingers())
        assertFalse(line.lingers(System.currentTimeMillis() + 60_000))
    }
}
