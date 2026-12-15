package app.nocturne.core

import java.io.IOException
import java.time.Instant
import kotlin.test.*
import kotlinx.coroutines.runBlocking
import okhttp3.Protocol
import okhttp3.Response

class RecapSeasonClockTest {
    @Test fun trustOnlyServerAndExpireAfterDayOrUtcMidnight(): Unit = runBlocking {
        var elapsed = 600L
        var online = true
        var serverTime = Instant.parse("2026-11-30T23:58:00Z")
        var requests = 0
        val clock = RecapSeasonClock({ elapsed }) {
            requests++
            if (!online) throw IOException()
            serverTime
        }
        assertNull(clock.cached())
        assertNull(clock.verify()?.year)
        elapsed += 120_000L
        assertNull(clock.cached())
        serverTime = Instant.parse("2026-12-01T00:00:00Z")
        assertEquals(2026, clock.verify()?.year)
        online = false
        elapsed += 86_399_999L
        assertEquals(2026, clock.verify()?.year)
        assertEquals(2, requests)
        elapsed++
        assertNull(clock.cached())
        assertFailsWith<IOException> { clock.verify() }
        online = true
        serverTime = Instant.parse("2026-12-31T23:59:00Z")
        assertEquals(2026, clock.verify()?.year)
        elapsed += 60_000L
        assertNull(clock.cached())
        serverTime = Instant.parse("2027-01-01T00:00:00Z")
        assertNull(clock.verify()?.year)
        val newProcess = RecapSeasonClock({ elapsed }) { throw IOException() }
        assertNull(newProcess.cached())
        assertFailsWith<IOException> { newProcess.verify() }
    }

    @Test fun slowResponseCannotExtendDecemberPastMidnight() = runBlocking {
        var elapsed = 300L
        val clock = RecapSeasonClock({ elapsed }) {
            elapsed += 4000
            Instant.parse("2026-12-31T23:59:57Z")
        }
        assertNull(clock.verify())
    }

    @Test fun acceptsOnlyFresh204WithSingleStrictUtcDate() {
        val expected = Instant.parse("2026-12-15T12:00:00Z")
        val date = "Tue, 15 Dec 2026 12:00:00 GMT"
        val request = RecapTimeService.request()
        assertTrue(request.url.isHttps)
        assertEquals("nocturne.razex.online", request.url.host)
        assertEquals("/recap-time", request.url.encodedPath)
        assertEquals(setOf("v"), request.url.queryParameterNames)
        assertNotEquals(request.url, RecapTimeService.request().url)
        assertNull(request.header("Cookie"))
        assertNull(request.header("Authorization"))
        assertTrue(request.cacheControl.noStore)
        fun response(status: Int = 204, dates: List<String> = listOf(date), age: String? = null): Response {
            val builder = Response.Builder().protocol(Protocol.HTTP_1_1).request(request).code(status).message("time")
            dates.forEach { builder.addHeader("Date", it) }
            age?.let { builder.addHeader("Age", it) }
            return builder.build()
        }
        assertEquals(expected, RecapTimeService.time(response()))
        assertEquals(expected, RecapTimeService.time(response(age = "0")))
        for (invalid in listOf(response(200), response(302), response(dates = emptyList()), response(dates = listOf(date, date)),
                response(dates = listOf("Mon, 15 Dec 2026 12:00:00 GMT")), response(dates = listOf("garbage")),
                response(age = "45"), response(age = "1.5"))) {
            assertFails { RecapTimeService.time(invalid) }
        }
    }
}
