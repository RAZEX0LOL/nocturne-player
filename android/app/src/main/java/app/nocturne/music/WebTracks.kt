package app.nocturne.music

import android.content.Context
import android.media.MediaMetadataRetriever
import app.nocturne.core.DirectAudioLink
import app.nocturne.core.Song
import app.nocturne.core.validator
import java.io.File
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import okhttp3.OkHttpClient
import org.json.JSONObject

/** Адрес хранится в закрытых данных приложения. В списки и системный медиасеанс попадает только идентификатор. */
internal class WebTracks private constructor(context: Context) {
    enum class Status { online, queued, downloading, saved, failed, removed }
    data class Entry(val link: DirectAudioLink, val status: Status, val changedAt: Long, val duration: Double? = null,
                     val title: String = link.title, val artist: String = link.host, val verified: Boolean = false, val addedAt: Long? = null, val alternate: DirectAudioLink? = null,
                     val received: Long = 0, val expected: Long = 0, val validator: String? = null) {
        val source get() = alternate ?: link
        val percent get() = if (expected > 0) (received.toDouble() / expected * 100).toInt().coerceIn(0,100) else 0
        val song get() = Song(link.id, title, artist, duration = duration, created = addedAt?.let { java.time.Instant.ofEpochMilli(it).toString() })
    }

    private val prefs = context.getSharedPreferences("web-tracks", Context.MODE_PRIVATE)
    private val folder = File(context.noBackupFilesDir, "web-audio").apply { mkdirs() }
    private val http = OkHttpClient()
    private val worker = Mutex()
    val entries = MutableStateFlow(prefs.all.mapNotNull { (_, value) ->
        runCatching {
            val json = JSONObject(value as String)
            val link = requireNotNull(DirectAudioLink.parse(json.getString("url")))
            val stored = Status.valueOf(json.getString("status"))
            val status = when {
                audio(link.id).isFile -> Status.saved
                stored == Status.saved -> Status.failed
                stored == Status.downloading -> Status.queued
                else -> stored
            }
            Entry(link, status, json.optLong("changed"), json.optDouble("duration").takeIf { it.isFinite() && it > 0 },
                json.optString("title", link.title), json.optString("artist", link.host),
                status == Status.saved || json.optBoolean("verified", false), json.optLong("added").takeIf { it > 0 },
                DirectAudioLink.parse(json.optString("source")), part(link.id).length(), json.optLong("expected"),
                json.optString("validator").takeIf { it.isNotBlank() })
        }.getOrNull()
    }.associateBy { it.link.id })

    private fun audio(id: String) = File(folder, id.removePrefix(DirectAudioLink.PREFIX) + ".audio")
    private fun part(id: String) = File(folder, id.removePrefix(DirectAudioLink.PREFIX) + ".part")
    fun path(id: String): String? = entries.value[id]?.takeIf { it.status == Status.saved }?.let { audio(id).absolutePath }
    fun bytes() = folder.listFiles().orEmpty().sumOf { if (it.extension == "audio") it.length() else 0 }
    fun hasJobs() = entries.value.values.any { it.status == Status.queued || it.status == Status.downloading }

    @Synchronized private fun save(entry: Entry, durable: Boolean = false): Entry {
        val json = JSONObject().put("url", entry.link.url).put("status", entry.status.name)
            .put("added", entry.addedAt).put("changed", entry.changedAt).put("title", entry.title).put("artist", entry.artist).put("duration", entry.duration).put("verified", entry.verified)
        json.put("source",entry.alternate?.url).put("expected",entry.expected).put("validator",entry.validator)
        val edit = prefs.edit().putString(entry.link.id, json.toString())
        if (durable) { if (!edit.commit()) throw java.io.IOException() } else edit.apply()
        entries.value = entries.value + (entry.link.id to entry)
        return entry
    }

    @Synchronized private fun register(link: DirectAudioLink) = entries.value[link.id]
        ?: System.currentTimeMillis().let { now -> save(Entry(link, Status.online, now, addedAt = now)) }

    fun prepare(link: DirectAudioLink): Entry {
        val existing = entries.value[link.id]
        if (existing?.status == Status.saved) return existing
        (existing?.source ?: link).open(http, probe = true).close()
        return synchronized(this) {
            val entry = register(link)
            if (entry.verified) entry else save(entry.copy(verified = true))
        }
    }

    private fun isCurrentJob(job: Entry): Boolean = entries.value[job.link.id]?.let {
        it.status == Status.downloading && it.changedAt == job.changedAt
    } == true

    @Synchronized fun recordDuration(id: String, milliseconds: Long) {
        val existing = entries.value[id] ?: return
        if (existing.duration == null && milliseconds > 0) save(existing.copy(duration = milliseconds / 1000.0))
    }

    @Synchronized fun enqueue(link: DirectAudioLink) {
        val entry = register(link)
        if (entry.status in setOf(Status.online, Status.failed, Status.removed))
            save(entry.copy(status = Status.queued, changedAt = System.currentTimeMillis()))
    }

    @Synchronized fun replaceSource(id: String, link: DirectAudioLink) {
        val entry = entries.value[id]?.takeIf { it.status == Status.failed } ?: return
        part(id).delete()
        save(entry.copy(alternate = link, status = Status.queued, expected = 0, received = 0, validator = null, changedAt = System.currentTimeMillis()))
    }

    @Synchronized fun remove(id: String, copyOnly: Boolean) {
        val entry = entries.value[id] ?: return
        part(id).delete()
        val file = audio(id)
        if (file.exists() && !file.delete()) throw java.io.IOException()
        if (copyOnly) save(entry.copy(status = Status.removed, received = 0, expected = 0, validator = null, changedAt = System.currentTimeMillis()))
        else {
            prefs.edit().remove(id).apply()
            entries.value = entries.value - id
        }
    }

    suspend fun run(store: DownloadStore, settings: Settings) = worker.withLock {
        while (store.allowedNetwork(settings, false)) {
            val next = synchronized(this) {
                val job = entries.value.values.filter { it.status == Status.queued }.minByOrNull { it.changedAt }
                job?.let { save(it.copy(status = Status.downloading)) }
            } ?: break
            val partial = part(next.link.id)
            try {
                val limit = if (settings.downloadLimitMB <= 0) Long.MAX_VALUE
                    else settings.downloadLimitMB * 1024L * 1024L - store.totalBytes()
                val resume = next.validator?.let { DirectAudioLink.Resume(partial.length(),it,next.expected) }
                next.source.openTransfer(http,resume).use { response ->
                    val body = requireNotNull(response.body)
                    val append = response.code == 206
                    val expected = if (append) requireNotNull(response.header("Content-Range")?.substringAfterLast('/')?.toLongOrNull()) else body.contentLength()
                    require(expected <= limit)
                    val validator = response.validator()
                    var written = if (append) partial.length() else 0L
                    val output = synchronized(this) {
                        check(isCurrentJob(next))
                        val file = java.io.FileOutputStream(partial,append)
                        // До записи новых байтов новая метка должна попасть на диск. После прерывания
                        // нельзя совместить хвост старого файла с началом нового.
                        val entry = next.copy(received = written,expected = expected,validator = validator)
                        try { save(entry, durable = true) } catch (failure: Exception) { file.close(); throw failure }
                        file
                    }
                    output.use { out -> body.byteStream().use { input ->
                        val buffer = ByteArray(64 * 1024)
                        var lastReported = 0L
                        while (true) {
                            currentCoroutineContext().ensureActive()
                            val count = input.read(buffer)
                            if (count < 0) break
                            written += count
                            check(written <= limit && isCurrentJob(next) && store.allowedNetwork(settings, false))
                            out.write(buffer,0,count)
                            val now = android.os.SystemClock.elapsedRealtime()
                            if (now - lastReported > 500) synchronized(this) {
                                if (isCurrentJob(next)) entries.value = entries.value + (next.link.id to entries.value.getValue(next.link.id).copy(received=written))
                                lastReported = now
                            }
                        }
                    } }
                    require(written > 0 && (expected < 0 || expected == written))
                }
                val reader = MediaMetadataRetriever()
                val ready = try {
                    reader.setDataSource(partial.absolutePath)
                    require(reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes")
                    next.copy(received = 0, expected = 0, validator = null, status = Status.saved, verified = true, changedAt = System.currentTimeMillis(),
                        duration = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()?.div(1000.0),
                        title = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_TITLE)?.takeIf(String::isNotBlank) ?: next.title,
                        artist = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ARTIST)?.takeIf(String::isNotBlank) ?: next.artist)
                } finally {
                    // Android 8 и 9 поддерживают release(), а AutoCloseable добавлен с Android 10.
                    reader.release()
                }
                synchronized(this) {
                    if (isCurrentJob(next)) {
                        check(partial.renameTo(audio(next.link.id)))
                        save(ready)
                    }
                }
            } catch (failure: Exception) {
                synchronized(this) {
                    if (isCurrentJob(next)) {
                        val current = entries.value.getValue(next.link.id)
                        val keep = current.validator != null && partial.length() > 0 && (current.expected < 0 || partial.length() < current.expected)
                        if (!keep) partial.delete()
                        val retry = failure is CancellationException || !store.allowedNetwork(settings, false)
                        save(current.copy(received = partial.length(), expected = if (keep) current.expected else 0, validator = if (keep) current.validator else null, status = if (retry) Status.queued else Status.failed, changedAt = System.currentTimeMillis()))
                    }
                }
                if (failure is CancellationException) throw failure
            }
        }
    }

    companion object {
        @Volatile private var instance: WebTracks? = null
        fun get(context: Context): WebTracks = instance ?: synchronized(this) {
            instance ?: WebTracks(context.applicationContext).also { instance = it }
        }
    }
}
