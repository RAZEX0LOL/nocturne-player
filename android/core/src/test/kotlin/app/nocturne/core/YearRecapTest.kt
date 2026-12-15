package app.nocturne.core

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import kotlin.test.*

class YearRecapTest {
    @Test fun recapOpensAndClosesAtLocalMidnight() {
        val firstMinute = Instant.parse("2026-11-30T20:00:00Z").atZone(zone)
        val nextYear = Instant.parse("2026-12-31T20:00:00Z").atZone(zone)
        assertNull(YearRecap.seasonYear(firstMinute.minusNanos(1).toLocalDate()))
        assertEquals(2026, YearRecap.seasonYear(firstMinute.toLocalDate()))
        assertEquals(2026, YearRecap.seasonYear(nextYear.minusNanos(1).toLocalDate()))
        assertNull(YearRecap.seasonYear(nextYear.toLocalDate()))
        assertNull(YearRecap.seasonYear(LocalDate.of(2028, 2, 29)))
        assertEquals(2027, YearRecap.seasonYear(LocalDate.of(2027, 12, 1)))
    }

    private val zone = ZoneId.of("Europe/Saratov")
    private val start = Instant.parse("2025-12-31T20:00:00Z").toEpochMilli()
    private val a = Song("one","Same title","Artist A")
    private val b = Song("two","Same title","Artist B")
    private val local = Song("local:one","Local","Artist C")
    @Test fun combinesSourcesWithinLocalYearWithoutDoubleCountingOrEstimatingTime() {
        val records = listOf(RecapListen("a",a,start + 100,48_000,true),RecapListen("a",b,start + 50_000,20_000,false),
            RecapListen("b",b,start,80_000,true),RecapListen(YearRecap.DEVICE,local,start + 90_000,64_000,true))
        val remote = listOf(RemoteRecapPlay(1,a.id,start),RemoteRecapPlay(1,a.id,start),RemoteRecapPlay(2,a.id,start),
            RemoteRecapPlay(3,b.id,start - 1000), RemoteRecapPlay(4,b.id,start + 86_400_000))
        val result = YearRecap.build(2026,zone,"a",records,remote,listOf(a,b,local).associateBy { it.id })
        assertEquals(4,result.plays)
        assertEquals(2,result.days)
        assertEquals(132_000L,result.measuredMillis)
        assertEquals(listOf("one","two","local:one"),result.tracks.map { it.id })
        assertEquals("Artist A",result.artist)
        assertEquals(1,result.months.single().number)
        assertEquals(1,YearRecap.build(2026,zone,null,records,remote,emptyMap()).plays)
    }
}
