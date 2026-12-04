package app.nocturne.core

import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import kotlin.test.*

class DirectAudioLinkTest {
    @Test fun identityPreservesTheRequestedResource() {
        val link = assertNotNull(DirectAudioLink.parse(" https://example.org/Music%20One.mp3?a=1#listen "))
        assertEquals("Music One.mp3", link.title)
        assertEquals("example.org", link.host)
        assertEquals("https://example.org/Music%20One.mp3?a=1", link.url)
        assertEquals(link.id, DirectAudioLink.parse(link.url + "#later")?.id)
        assertNotEquals(link.id, DirectAudioLink.parse(link.url.replace("a=1", "a=2"))?.id)
        assertNotEquals(link.id, DirectAudioLink.parse(link.url.replace("/Music", "/music"))?.id)
        listOf("file:///song.mp3", "javascript:void(0)", "http:demo.mp3", "https://me:pass@example.org/file.wav")
            .forEach { assertNull(DirectAudioLink.parse(it)) }
    }

    @Test fun verifiesBytesAcrossRedirectsAndRejectsDisguisedPages() {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setResponseCode(302).setHeader("Location", "/audio"))
            server.enqueue(MockResponse().setHeader("Content-Type", "application/octet-stream").setBody("RIFF1234WAVEpayload"))
            server.enqueue(MockResponse().setHeader("Content-Type", "audio/mpeg").setBody(" \n<html>Sign in</html>"))
            server.enqueue(MockResponse().setHeader("Content-Type", "audio/x-mpegurl").setBody("#EXTM3U\n/audio"))
            server.start()
            val link = assertNotNull(DirectAudioLink.parse(server.url("/song.mp3").toString()))
            val http = OkHttpClient()
            link.open(http, probe = true).use { assertTrue(it.isSuccessful) }
            assertEquals("bytes=0-511", server.takeRequest().getHeader("Range"))
            assertFails { link.open(http).use {} }
            assertFails { link.open(http).use {} }
        }
    }
}
