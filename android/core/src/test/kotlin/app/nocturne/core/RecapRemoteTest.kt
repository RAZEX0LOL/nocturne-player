package app.nocturne.core

import java.time.ZoneId
import java.time.ZonedDateTime
import kotlin.test.*
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer

class RecapRemoteTest {
    private fun response(json: String) = MockResponse().setHeader("Content-Type", "application/json").setBody(json)
    private val ping = """{"subsonic-response":{"status":"ok","type":"navidrome","serverVersion":"0.64.0"}}"""
    private fun remote(server: MockWebServer) = RecapRemote(Credentials(server.url("/music/").toString(), "listener", "test-only"))

    @Test fun queriesTheLocalYearAndMergesOverlappingPagesByServerId() = runBlocking {
        MockWebServer().use { server ->
            val zone = ZoneId.of("Europe/Saratov")
            val first = ZonedDateTime.of(2026,1,1,0,0,0,0,zone).toEpochSecond()
            val event = """{"id":7,"mediaFileId":"t0","submissionTime":$first}"""
            val repeat = """{"id":8,"mediaFileId":"t0","submissionTime":$first}"""
            server.enqueue(response(ping))
            server.enqueue(response("""{"token":"test-token"}"""))
            server.enqueue(response("[$event]"))
            server.enqueue(response("[$event,$repeat]"))
            server.enqueue(response("[]"))
            assertEquals(listOf(7L,8L), remote(server).plays(2026,zone).map { it.id })
            assertEquals("/music/rest/ping.view", server.takeRequest().requestUrl!!.encodedPath)
            assertEquals("/music/auth/login", server.takeRequest().path)
            val page = server.takeRequest()
            assertEquals("Bearer test-token", page.getHeader("X-ND-Authorization"))
            assertEquals("/music/api/scrobble", page.requestUrl!!.encodedPath)
            assertEquals(first.toString(), page.requestUrl!!.queryParameter("from"))
            assertEquals((first + 365L * 86400 - 1).toString(), page.requestUrl!!.queryParameter("to"))
            assertEquals("1", server.takeRequest().requestUrl!!.queryParameter("_start"))
            assertEquals("3", server.takeRequest().requestUrl!!.queryParameter("_start"))
        }
    }

    @Test fun unsupportedServerDoesNotReceiveNativeLogin() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(response("""{"subsonic-response":{"status":"ok","type":"other"}}"""))
            assertFailsWith<MusicException> { remote(server).plays(2026) }
            assertEquals(1, server.requestCount)
        }
    }

    @Test fun largePlaylistsResolveBeyondTheFirstPageOfTheCatalog() = runBlocking {
        MockWebServer().use { server ->
            val ids = (1..130).map { "track-$it" }
            for (page in ids.chunked(70)) {
                val songs = page.joinToString(",") { """{"id":"$it","title":"$it"}""" }
                server.enqueue(response("""{"subsonic-response":{"status":"ok","searchResult3":{"song":[$songs]}}}"""))
            }
            // Старинная песня пропала из каталога, хотя отметка о прослушивании осталась.
            server.enqueue(response("""{"subsonic-response":{"status":"failed","error":{"code":70}}}"""))
            assertEquals(ids.toSet(), remote(server).songs((ids + "removed").toSet()).keys)
            assertEquals("0", server.takeRequest().requestUrl!!.queryParameter("songOffset"))
            assertEquals("70", server.takeRequest().requestUrl!!.queryParameter("songOffset"))
            assertEquals("removed", server.takeRequest().requestUrl!!.queryParameter("id"))
        }
    }

    @Test fun nativeTokenDoesNotFollowRedirects() = runBlocking {
        MockWebServer().use { server ->
            MockWebServer().use { other ->
                server.enqueue(response(ping))
                server.enqueue(response("""{"token":"private"}"""))
                server.enqueue(MockResponse().setResponseCode(307).setHeader("Location", other.url("/elsewhere")))
                assertFailsWith<MusicException> { remote(server).plays(2026) }
                assertEquals(0, other.requestCount)
            }
        }
    }
}
