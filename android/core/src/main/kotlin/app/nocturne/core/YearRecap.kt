package app.nocturne.core

import java.time.Instant
import java.time.LocalDate
import java.time.Month
import java.time.ZoneId

/** Время хранится в миллисекундах. Сетевой скроббл даёт голос в рейтинге, но не длительность. */
data class RecapListen(val owner: String, val song: Song, val startedAt: Long, val millis: Long, val counted: Boolean)
data class RankedTrack(val id: String, val count: Int, val latest: Long)
data class RecapMonth(val number: Int, val count: Int, val leader: RankedTrack)
data class YearRecap(
    val year: Int, val tracks: List<RankedTrack>, val months: List<RecapMonth>,
    val plays: Int, val days: Int, val measuredMillis: Long,
    val first: LocalDate?, val last: LocalDate?,
    val artist: String?, val artists: Int?,
) {
    companion object {
        const val DEVICE = "device"
        fun seasonYear(date: LocalDate): Int? = date.year.takeIf { date.month == Month.DECEMBER }

        fun range(year: Int, zone: ZoneId): LongRange {
            val start = LocalDate.of(year, 1, 1)
            return start.atStartOfDay(zone).toInstant().toEpochMilli() until start.plusYears(1).atStartOfDay(zone).toInstant().toEpochMilli()
        }
        fun build(year: Int, zone: ZoneId, account: String?, local: List<RecapListen>, remote: List<RemoteRecapPlay>, songs: Map<String, Song>): YearRecap {
            val range = range(year, zone)
            val rows = local.filter { (it.owner == DEVICE || it.owner == account) && it.startedAt in range && !isRadio(it.song.id) }
            val counted = rows.filter { it.counted }
            val overlap = counted.filter { it.owner == account }.groupingBy { it.song.id to it.startedAt / 1000 }.eachCount().toMutableMap()
            val marks = counted.map { it.song.id to it.startedAt }.toMutableList()
            if (account != null) {
                for (play in remote.distinctBy { it.id }) {
                    if (play.startedAt !in range || isLocalId(play.songId) || isRadio(play.songId)) continue
                    val key = play.songId to play.startedAt / 1000
                    val left = overlap.getOrDefault(key, 0)
                    if (left > 0) overlap[key] = left - 1 else marks.add(play.songId to play.startedAt)
                }
            }
            val ordering = compareByDescending<RankedTrack> { it.count }.thenByDescending { it.latest }.thenBy { it.id }
            fun ranking(entries: List<Pair<String, Long>>) = entries.groupBy { it.first }.map { (id, occurrences) ->
                RankedTrack(id, occurrences.size, occurrences.maxOf { it.second })
            }.sortedWith(ordering)
            fun day(time: Long) = Instant.ofEpochMilli(time).atZone(zone).toLocalDate()
            val activeDays = marks.mapTo(mutableSetOf()) { day(it.second) }
            val dates = activeDays + rows.filter { it.millis > 0 }.map { day(it.startedAt) }
            val tracks = ranking(marks)
            val artistsKnown = marks.isNotEmpty() && tracks.all { !songs[it.id]?.artist.isNullOrBlank() && songs[it.id]?.artist != "Неизвестный исполнитель" }
            val artists = if (artistsKnown) ranking(marks.map { songs.getValue(it.first).artist to it.second }) else emptyList()
            val months = marks.groupBy { day(it.second).monthValue }.toSortedMap().map { (month, entries) ->
                RecapMonth(month, entries.size, ranking(entries).first())
            }
            return YearRecap(year, tracks, months, marks.size, activeDays.size, rows.sumOf { it.millis }, dates.minOrNull(), dates.maxOrNull(),
                artists.firstOrNull()?.id, artists.size.takeIf { artistsKnown })
        }
        fun isRadio(id: String) = id.startsWith("radio:") || id.startsWith("radio-")
    }
}
