package app.nocturne.core

data class Album(
    val id: String, val name: String, val artist: String = "Неизвестный исполнитель",
    val coverArt: String? = null, val songCount: Int = 0, val year: Int? = null, val starred: Boolean = false,
)
data class Song(
    val id: String, val title: String, val artist: String = "Неизвестный исполнитель",
    val album: String = "", val coverArt: String? = null,
    /** Дробная: сервер отдаёт длительность с долями секунды. */
    val duration: Double? = null,
    val track: Int? = null, val starred: Boolean = false, val userRating: Int? = null,
    val replayGain: ReplayGain? = null,
    /** Для «Авто» выравнивания громкости: альбом подряд узнаётся по соседям с тем же альбомом. */
    val albumId: String? = null,
    val suffix: String? = null, val bitRate: Int? = null, val samplingRate: Int? = null,
    val bitDepth: Int? = null, val size: Long? = null, val created: String? = null,
    val measuredCopySeconds: Double? = null, val changed: String? = null, val updated: String? = null,
) {
    fun measuredDuration(copy: Song?): Double? {
        if (copy == null || id != copy.id || size != copy.size || created != copy.created ||
            suffix != copy.suffix || duration != copy.duration || changed != copy.changed || updated != copy.updated) return null
        return copy.measuredCopySeconds?.takeIf { it.isFinite() && it > 0 }
    }
    fun displayDuration(copy: Song?) = measuredDuration(copy) ?: duration
}

/** Теги громкости OpenSubsonic, в децибелах. */
data class ReplayGain(
    val trackGain: Double? = null, val albumGain: Double? = null,
    val trackPeak: Double? = null, val albumPeak: Double? = null,
)
data class Artist(val id: String, val name: String, val albumCount: Int = 0, val coverArt: String? = null)
data class Playlist(val id: String, val name: String, val songCount: Int = 0, val coverArt: String? = null)
data class SearchResult(val albums: List<Album> = emptyList(), val songs: List<Song> = emptyList(), val artists: List<Artist> = emptyList(), val playlists: List<Playlist> = emptyList())

/**
 * Очередь, сохранённая на сервере каким-то из устройств: начал на компьютере — продолжил на телефоне.
 * changedBy — имя клиента (параметр `c`): NocturneAndroid, Nocturne (iPhone), NocturneDesktop.
 */
data class RemoteQueue(
    val songs: List<Song>, val currentId: String?, val positionMillis: Long,
    /** Когда сохранена, мс с 1970 года. */
    val changedAt: Long, val changedBy: String, val currentIndex: Int? = null,
) {
    val positionInQueue: Int get() = currentIndex ?: songs.indexOfFirst { it.id == currentId }.coerceAtLeast(0)
}

/** Строка текста песни; start в миллисекундах, если текст синхронный. */
data class LyricLine(val start: Int?, val value: String)

/** Текст песни целиком: у синхронного подсвечивается строка и по ней можно перематывать. */
data class Lyrics(val synced: Boolean, val lines: List<LyricLine>)

/**
 * Ошибка, которую не стыдно показать человеку. Вид ошибки — отдельным полем, а не по тексту
 * сообщения: по нему приложение решает, это неверный пароль или просто нет связи.
 */
class MusicException(
    message: String,
    val kind: Kind = Kind.server,
    /** Подстановки для сообщения: число из ответа сервера подставляется там, где текст переводят. */
    val values: Map<String, String> = emptyMap(),
) : Exception(message) {
    enum class Kind { auth, server, network, address }
}

object DemoLibrary {
    val albums = listOf(
        Album("demo-0", "Параллели", "Свет внутри", "demo-0", 5, 2025),
        Album("demo-1", "Тихие дни", "Корали", "demo-1", 5, 2024),
        Album("demo-2", "Где-то дальше", "Монолит", "demo-2", 5, 2025),
        Album("demo-3", "Поздний июль", "Небо рядом", "demo-3", 5, 2024),
        Album("demo-4", "Afterglow", "North Coast", "demo-4", 5, 2025),
        Album("demo-5", "Сны на повторе", "Каменные реки", "demo-5", 5, 2023),
    )
    fun songs(album: Album) = listOf("Первый свет", "Между нами", "Тишина", "Afterglow", "Остаться").mapIndexed { index, title ->
        Song("${album.id}-$index", title, album.artist, album.name, album.coverArt, if (index == 4) 24.0 else 24.102, albumId = album.id)
    }
}
