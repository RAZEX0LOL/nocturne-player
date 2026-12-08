package app.nocturne.music

import android.content.Context
import android.os.SystemClock
import app.nocturne.core.Song
import java.security.MessageDigest
import org.json.JSONArray
import org.json.JSONObject

/** В общие данные MediaSession попадает только отпечаток записи, без адреса и логина. */
internal fun durationKey(account: String, song: Song): String? {
    if ((song.size ?: 0) <= 0 && listOf(song.created,song.changed,song.updated).all { it.isNullOrBlank() }) return null
    val values = JSONArray(listOf(account, song.id, song.size, song.created, song.suffix, song.duration, song.changed, song.updated, song.bitRate, song.samplingRate))
    return MessageDigest.getInstance("SHA-256").digest(values.toString().toByteArray()).joinToString("") { "%02x".format(it) }
}

internal object PlaybackEvidence {
    private val events = ArrayDeque<Pair<Long, String>>()

    @Synchronized fun event(value: String) {
        val now = SystemClock.elapsedRealtime()
        prune(now)
        events.addLast(now to value)
        if (events.size > 128) events.removeFirst()
    }

    private fun prune(now: Long) {
        while (events.firstOrNull()?.first?.let { now - it > 30_000 } == true) events.removeFirst()
    }

    @Synchronized fun capture(context: Context, position: Long, playing: Boolean, effects: Boolean, fade: Float, output: AudioOutputInfo): String {
        val now = SystemClock.elapsedRealtime()
        prune(now)
        val report = JSONObject().apply {
            put("version", BuildConfig.VERSION_NAME); put("platform", "Android"); put("positionMs", position)
            put("playWhenReady", playing); put("eqEnabled", effects); put("fadeSeconds", fade.toDouble())
            put("routes", JSONArray(output.routes.map { it.name }))
            put("playerVolume", output.playerVolume.toDouble()); output.systemVolume?.let { put("systemVolume", it.toDouble()) }
            put("events", JSONArray(events.map { (time, event) ->
                JSONObject().put("msBeforeReport", now-time).put("event", event)
            }))
        }.toString(2)
        context.getSharedPreferences("audio-incident",Context.MODE_PRIVATE).edit().putString("last",report).apply()
        return report
    }
}
