package app.nocturne.core

import java.text.Normalizer
import java.time.Instant
import java.util.Locale

enum class SongOrder(val label: String) {
    original("Порядок альбома"), title("По названию"), artist("По исполнителю"), duration("По длительности"), newest("Сначала новые");
    fun apply(songs: List<Song>, query: String): List<Song> = entries(songs, query).map { it.value }
    fun entries(songs: List<Song>, query: String, durationOf: (Song) -> Double? = { it.duration }): List<IndexedValue<Song>> {
        fun text(value: String) = Normalizer.normalize(value, Normalizer.Form.NFD).replace(Regex("\\p{M}+"), "").lowercase(Locale.ROOT)
        val needle = text(query.trim())
        val found = songs.withIndex().filter { (_, song) -> needle.isEmpty() || text("${song.title} ${song.artist} ${song.album}").contains(needle) }
        return when (this) {
            original -> found
            title -> found.sortedBy { text(it.value.title) }
            artist -> found.sortedBy { text(it.value.artist) }
            duration -> found.sortedBy { durationOf(it.value) ?: 0.0 }
            newest -> found.sortedByDescending { runCatching { Instant.parse(it.value.created).toEpochMilli() }.getOrDefault(Long.MIN_VALUE) }
        }
    }
}
