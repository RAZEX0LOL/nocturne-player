package app.nocturne.core

import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import kotlin.test.*

class TransferRecoveryTest {
    @Test fun matchesTheRangeAndRefetchesWhenTheFileChanged() {
        MockWebServer().use { server ->
            val link = requireNotNull(DirectAudioLink.parse(server.url("/audio").toString()))
            val saved = DirectAudioLink.Resume(4,"\"audio-1\"",8)
            server.enqueue(MockResponse().setResponseCode(206).setHeader("ETag",saved.validator)
                .setHeader("Content-Range","bytes 4-7/8").setBody("tail"))
            link.openTransfer(OkHttpClient(),saved).use { assertEquals("tail",it.body!!.string()) }
            server.takeRequest().let { assertEquals("bytes=4-",it.getHeader("Range")); assertEquals(saved.validator,it.getHeader("If-Range")) }
            server.enqueue(MockResponse().setResponseCode(206).setHeader("ETag","\"changed\"")
                .setHeader("Content-Range","bytes 4-7/8").setBody("tail"))
            server.enqueue(MockResponse().setHeader("Content-Type","audio/mpeg").setBody("ID3abcde"))
            link.openTransfer(OkHttpClient(), saved).use { assertEquals(200,it.code); assertEquals("ID3abcde",it.body!!.string()) }
            server.takeRequest()
            assertNull(server.takeRequest().getHeader("Range"))
        }
    }

    @Test fun signInExplainsPathAndAuthenticationFailures() = runBlocking {
        MockWebServer().use { server ->
            val api = NavidromeClient(Credentials(server.url("/wrong/").toString(),"demo","test"),retryDelaysSeconds=emptyList())
            server.enqueue(MockResponse().setHeader("Content-Type","text/html").setBody("<html/>"))
            assertTrue(assertFailsWith<MusicException> { api.request("ping") }.message!!.contains("путь"))
            server.enqueue(MockResponse().setResponseCode(404))
            assertTrue(assertFailsWith<MusicException> { api.request("ping") }.message!!.contains("путь"))
            server.enqueue(MockResponse().setResponseCode(401))
            assertEquals(MusicException.Kind.auth,assertFailsWith<MusicException> { api.request("ping") }.kind)
        }
    }
}
