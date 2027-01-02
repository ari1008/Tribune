// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import com.ari1008.tribune.data.EmbyJson
import com.ari1008.tribune.data.PlexAnswer
import com.ari1008.tribune.data.PlexJson
import com.ari1008.tribune.data.PlexMapper
import com.ari1008.tribune.live.LiveItems
import com.ari1008.tribune.live.LiveRequest
import com.ari1008.tribune.live.LiveSource
import com.ari1008.tribune.live.PlexChannels
import com.ari1008.tribune.photos.PlaceNames
import com.ari1008.tribune.requests.SeerrFinder
import com.ari1008.tribune.tailnet.Detour
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ServerLiveTest {
    private fun json(text: String) = Json.parseToJsonElement(text).jsonObject

    @Test fun aServerIsASourceOfItsOwn() {
        assertEquals("abc|u1", LiveSource.ofServer("abc|u1").server)
        assertNull(LiveSource.playlist("http://liste.test/a.m3u", "")!!.server)
    }

    @Test fun embySaysItInCapitals() {
        assertEquals("903", EmbyJson.decodeFromString<LiveItems>("""{"Items":[{"Id":"903","Name":"Trois","ChannelNumber":"3","ImageTags":{}}]}""").items.single().id)
        val asked = EmbyJson.encodeToString(LiveRequest("u1"))
        for (part in listOf("\"UserId\":\"u1\"", "\"AutoOpenLiveStream\":true", "\"Protocol\":\"hls\"", "\"DirectPlayProfiles\":[{\"Type\":\"Video\"}]")) assertTrue(part, part in asked)
    }

    @Test fun thePlexGuideIsFoundByTheLineup() {
        assertEquals("tv.plex.providers.epg.xmltv:28", PlexChannels.guide("lineup://tv.plex.providers.epg.xmltv/liste#Demo", "28"))
        assertEquals("tv.plex.providers.epg.cloud:3", PlexChannels.guide("lineup://tv.plex.providers.epg.cloud#x", "3"))
        assertNull(PlexChannels.guide("", "3"))
    }

    @Test fun aPlexProgrammeIsOnSeveralTimes() {
        val found = PlexChannels.airings(listOf(json("""{"Metadata":[{"title":"Un soir","grandparentTitle":"Le Phare","Genre":[{"tag":"Drame"}],"Media":[{"channelIdentifier":"un","beginsAt":200,"endsAt":"300"},{"channelIdentifier":"un","beginsAt":"100","endsAt":200},{"channelIdentifier":"deux","beginsAt":5,"endsAt":5}]}]}"""))) { null }
        assertEquals(setOf("un"), found.keys)
        assertEquals(listOf(100_000L, 200_000L), found.getValue("un").map { it.start })
        assertEquals("Le Phare" to "Un soir", found.getValue("un")[0].let { it.title to it.subtitle })
    }

    @Test fun theTunedSessionIsNotItsListOfPieces() {
        assertEquals("/livetv/sessions/x", PlexChannels.sessionPath(json("""{"a":[{"Part":{"key":"/livetv/sessions/x/1/index.m3u8"}},{"Video":{"key":"/livetv/sessions/x"}}]}""")))
        assertEquals("/livetv/sessions/u9", PlexChannels.sessionPath(json("""{"b":{"Media":[{"uuid":"u9"}]}}""")))
        assertNull(PlexChannels.sessionPath(json("""{"status":-1,"message":"Could not tune"}""")))
    }

    @Test fun onlyAGrantIsPlayedAsItCame() {
        val part = """"Metadata":{"Media":[{"Part":[{"decision":"directplay","key":"/livetv/sessions/x/1/index.m3u8"}]}]}"""
        assertEquals("/livetv/sessions/x/1/index.m3u8", PlexChannels.direct(json("""{"mdeDecisionCode":1000,$part}""")))
        assertNull(PlexChannels.direct(json("""{"mdeDecisionCode":1001,$part}""")))
    }

    @Test fun criticsWithoutWordsAreLeftOut() {
        val item = PlexJson.decodeFromString<PlexAnswer>("""{"MediaContainer":{"Metadata":[{"ratingKey":"1","type":"movie","title":"A","Review":[{"tag":"C","source":"Q","image":"rottentomatoes://image.review.rotten","text":" Long. "},{"tag":"V","text":" "}]}]}}""").box.items.single()
        val one = PlexMapper.detail(item)!!.reviews.single()
        assertEquals(listOf("C", "Q", false, "Long."), listOf(one.critic, one.outlet, one.isGood, one.text))
    }

    @Test fun aPlaceIsNamedOnceAndNeverExactly() {
        assertEquals("Paris, France", PlaceNames.name("Paris", "Paris", "France"))
        assertNull(PlaceNames.name(null, "", null))
        assertEquals(48.857, PlaceNames.near(48.856613), 0.0)
    }

    @Test fun seerrIsLookedForAtHomeOnly() {
        val servers = listOf("https://192-168-1-20.0123abcdef.plex.direct:32400", "http://nas:8096", "https://films.example.com", "http://192.168.1.20:8096", "https://82-64-1-2.0123abcdef.plex.direct:32400", "http://127.0.0.1:1")
        assertEquals(listOf("192.168.1.20", "nas", "100.64.0.1"), SeerrFinder.hosts(servers, listOf("100.64.0.1")))
        for (host in listOf("100.128.0.1", "172.32.0.1", "8.8.8.8", "localhost", "ts.net.example.com")) assertTrue(host, !SeerrFinder.isPrivate(host))
    }

    @Test fun aSocketTakesTheDoorItIsGiven() = ServerSocket(0, 5, InetAddress.getByName("127.0.0.1")).use { door ->
        val asked = mutableListOf<String>()
        val sockets = Detour { address, port -> asked += "${address.hostAddress}:$port"; if (port == 15055) door.localPort else 0 }
        sockets.createSocket().use { it.connect(InetSocketAddress(InetAddress.getByName("100.64.0.1"), 15055), 2000); assertEquals(door.localPort, it.port) }
        sockets.createSocket().use { it.connect(InetSocketAddress(InetAddress.getByName("127.0.0.1"), door.localPort), 2000) }
        assertEquals(listOf("100.64.0.1:15055", "127.0.0.1:${door.localPort}"), asked)
    }
}
