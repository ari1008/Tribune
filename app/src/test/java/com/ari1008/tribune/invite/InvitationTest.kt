// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.invite

import com.ari1008.tribune.data.ServerKind
import com.ari1008.tribune.invite.Invitation.Reading
import com.ari1008.tribune.tracking.TrackingService
import com.google.zxing.BarcodeFormat
import com.google.zxing.RGBLuminanceSource
import com.google.zxing.qrcode.QRCodeWriter
import okhttp3.HttpUrl.Companion.toHttpUrl
import okio.ByteString.Companion.encodeUtf8
import org.junit.Assert.*
import org.junit.Test

class InvitationTest {
    /** The one in the note every app follows. */
    private val example = "rivulet://invite?d=eyJjbGllbnRzIjp7InRyYWt0IjoiYWJjZGVmMDEyMyJ9LCJuYW1lIjoiTMOpYSIsInNlcnZlcnMiOlt7ImlkIjoiMGExYiIsImtpbmQiOiJwbGV4IiwibmFtZSI6IlNhbG9uIiwidGFpbHNjYWxlIjoibmFzIn0seyJpZCI6ImFiYyIsImtpbmQiOiJlbWJ5IiwibmFtZSI6Ik5BUyIsInRhaWxzY2FsZSI6Im5hcyIsInVybCI6Imh0dHA6Ly9uYXM6ODA5NiIsInVzZXIiOiJsZWEifV0sInYiOjF9"
    private val lea = Invitation(
        "Léa", listOf(
            Invitation.Server(ServerKind.PLEX, "0a1b", "Salon", tailscale = "nas"),
            Invitation.Server(ServerKind.EMBY, "abc", "NAS", "http://nas:8096".toHttpUrl(), "lea", "nas"),
        ), mapOf(TrackingService.TRAKT to "abcdef0123"),
    )
    private fun read(json: String) = Invitation.read("rivulet://invite?d=" + json.encodeUtf8().base64Url())
    private fun good(json: String) = (read(json) as Reading.Good).invitation

    @Test fun `the example reads and writes the same`() {
        assertEquals(Reading.Good(lea), Invitation.read(example))
        assertEquals(example, lea.link)
        assertEquals(Reading.Good(lea), Invitation.read(" $example\n"))
    }
    /** Made by the app itself on a simulated Apple TV, for someone made up. */
    @Test fun `a code from an Apple TV reads and writes the same`() {
        val link = "rivulet://invite?d=eyJzZXJ2ZXJzIjpbeyJpZCI6ImZha2UiLCJraW5kIjoiZW1ieSIsIm5hbWUiOiJEZW1vIiwidXJsIjoiaHR0cDovL2RlbW8ubG9jYWx0ZXN0Lm1lOjgyMzEiLCJ1c2VyIjoiTGVhIn1dLCJ2IjoxfQ"
        val invitation = (Invitation.read(link) as Reading.Good).invitation
        assertEquals(Invitation(null, listOf(Invitation.Server(ServerKind.EMBY, "fake", "Demo", "http://demo.localtest.me:8231".toHttpUrl(), "Lea"))), invitation)
        assertEquals(link, invitation.link)
    }
    @Test fun `what is not an invitation is told from a newer one`() {
        for (link in listOf("https://example.com", "rivulet://title/1", "rivulet://invite", "rivulet://invite?d=%%", "")) assertEquals(link, Reading.NotOne, Invitation.read(link))
        assertEquals(Reading.NotOne, read("[]"))
        assertEquals(Reading.NotOne, read("""{"v":1,"servers":[]}"""))
        assertEquals(Reading.NotOne, read("""{"servers":[{"kind":"plex","id":"a"}]}"""))
        // Its servers may be told another way.
        assertEquals(Reading.Newer, read("""{"v":2,"servers":"elsewhere"}"""))
    }
    @Test fun `what is not known or not usable is left out`() {
        val read = good("""{"v":1,"color":"red","clients":{"trakt":"short","simkl":"with space 1","lastfm":"x"},"servers":[
            {"kind":"kodi","id":"1","url":"http://a","user":"u"},{"kind":"emby","url":"http://a","user":"u"},{"kind":"emby","id":"2","user":"u"},
            {"kind":"emby","id":"3","url":"ftp://a","user":"u"},{"kind":"emby","id":"4","url":"http://localhost:8096","user":"u"},{"kind":"emby","id":"5","url":"http://127.0.0.1:5000","user":"u"},
            {"kind":"emby","id":"6","url":"http://a"},{"kind":"plex","id":"7","url":"http://evil"},{"kind":"silo","id":"8","url":"https://silo.example/x","user":"ari#Lea","more":1}]}""")
        assertEquals(listOf("7", "8"), read.servers.map { it.id })
        assertNull(read.servers[0].url)
        assertEquals(emptyMap<Any, Any>(), read.clients)
        assertNull(read.name)
    }
    @Test fun `nothing hides where the password goes`() {
        val server = good("""{"v":1,"servers":[{"kind":"emby","id":"1","name":"\u202eSAN\u200b","url":"https://my-server:pass@evil.example/?a=b#c","user":"le\u0000a"}]}""").servers.single()
        assertEquals("https://evil.example/", server.url.toString())
        assertEquals("SAN", server.name)
        assertEquals("lea", server.user)
    }
    @Test fun `ten servers at most`() =
        assertEquals(10, good("""{"v":1,"servers":[${(1..30).joinToString { """{"kind":"plex","id":"$it"}""" }}]}""").servers.size)
    @Test fun `an address of the home is told from one that works anywhere`() {
        for (host in listOf("nas", "192.168.1.4", "10.0.0.2", "172.20.0.1", "nas.local")) assertTrue(host, Invitation.isAtHome("http://$host:8096".toHttpUrl()))
        for (host in listOf("emby.example.com", "172.40.0.1", "100.64.0.3", "8.8.8.8")) assertFalse(host, Invitation.isAtHome("http://$host:8096".toHttpUrl()))
        assertNull(Invitation.address("localhost:8096"))
        assertNull(Invitation.address("http://localhost:8096"))
    }
    @Test fun `nothing missing is written`() {
        val link = Invitation(null, listOf(Invitation.Server(ServerKind.PLEX, "a", null))).link
        assertEquals("""{"servers":[{"id":"a","kind":"plex"}],"v":1}""", okio.ByteString.Companion.run { link.substringAfter("d=").decodeBase64() }!!.utf8())
    }
    @Test fun `the camera reads the code dark or light`() {
        val code = QRCodeWriter().encode(example, BarcodeFormat.QR_CODE, 700, 700)
        fun picture(lit: Int, dark: Int) = RGBLuminanceSource(700, 700, IntArray(700 * 700) { if (code[it % 700, it / 700]) dark else lit })
        assertEquals(example, CodeReader.read(picture(0xFFFFFF, 0x000000)))
        assertEquals(example, CodeReader.read(picture(0x202020, 0xE0E0E0)))
        assertNull(CodeReader.read(RGBLuminanceSource(100, 100, IntArray(100 * 100))))
    }
}
