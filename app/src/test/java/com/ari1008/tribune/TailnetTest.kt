// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

package com.ari1008.tribune

import com.ari1008.tribune.data.PlexConnection
import com.ari1008.tribune.data.PlexDevice
import com.ari1008.tribune.data.PlexSignIn
import com.ari1008.tribune.tailnet.Machine
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class TailnetTest {
    private val nas = Machine("nas", "100.64.0.1")

    @Test fun onlyTheMachineItselfIsNamed() {
        for (host in listOf("nas", "NAS", "100.64.0.1", "nas.renard.ts.net")) assertTrue(host, nas.isNamed(host))
        for (host in listOf("nas.example.com", "big-server.example", "100.64.0.10", "nas2", "192.168.1.20", "nas2.renard.ts.net")) assertFalse(host, nas.isNamed(host))
    }

    @Test fun plexIsLookedForAtHomeThenThroughTheNetworkThenOutside() {
        val server = PlexDevice(name = "Maison", clientIdentifier = "id", connections = listOf(
            PlexConnection(uri = "https://away.example:32400", address = "1.2.3.4"), PlexConnection(uri = "http://192.168.1.20:32400", address = "192.168.1.20", local = true)))
        assertEquals(listOf("192.168.1.20", "100.64.0.1", "away.example"), PlexSignIn.addresses(server, listOf(nas.address)).map { it.host })
        assertEquals(listOf("192.168.1.20", "away.example"), PlexSignIn.addresses(server).map { it.host })
    }
}
