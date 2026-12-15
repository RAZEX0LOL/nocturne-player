package app.nocturne.music

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import app.nocturne.core.*
import kotlinx.coroutines.*
import kotlinx.serialization.json.*
import java.time.Instant
import java.time.ZoneId

/** Журнал общий у экрана и фонового медиасервиса. Все записи проходят последовательно вне UI-потока. */
internal class RecapJournal private constructor(context: Context) : SQLiteOpenHelper(context, "year-in-music.db", null, 1) {
    private val writes = Dispatchers.IO.limitedParallelism(1)
    private val worker = CoroutineScope(SupervisorJob() + writes + CoroutineExceptionHandler { _, error ->
        // Переполненный диск не должен останавливать музыку; детали треков в logcat не пишем.
        android.util.Log.w("NocturneRecap", "Listening history write failed: " + error.javaClass.simpleName)
    })
    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("CREATE TABLE listens (owner TEXT NOT NULL, songId TEXT NOT NULL, started INTEGER NOT NULL, metadata TEXT NOT NULL, millis INTEGER NOT NULL, counted INTEGER NOT NULL, PRIMARY KEY(owner,songId,started))")
        db.execSQL("CREATE INDEX period ON listens(owner,started)")
        db.execSQL("CREATE TABLE remote (owner TEXT NOT NULL, eventId INTEGER NOT NULL, songId TEXT NOT NULL, started INTEGER NOT NULL, PRIMARY KEY(owner,eventId))")
        db.execSQL("CREATE INDEX remote_period ON remote(owner,started)")
        db.execSQL("CREATE TABLE imported (owner TEXT NOT NULL, year INTEGER NOT NULL, PRIMARY KEY(owner,year))")
        db.execSQL("CREATE TABLE tracks (owner TEXT NOT NULL, songId TEXT NOT NULL, metadata TEXT NOT NULL, PRIMARY KEY(owner,songId))")
    }
    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit

    fun add(owner: String, song: Song, started: Long, delta: Long, duration: Long) {
        if (delta <= 0) return
        worker.launch {
            val db = writableDatabase
            db.beginTransaction()
            try {
                db.insertWithOnConflict("listens", null, ContentValues().apply {
                    put("owner", owner); put("songId", song.id); put("started", started)
                    put("metadata", NavidromeClient.describe(song).toString()); put("millis", 0); put("counted", 0)
                }, SQLiteDatabase.CONFLICT_IGNORE)
                val threshold = if (duration > 30_000) minOf((duration + 1) / 2, 240_000) else Long.MAX_VALUE
                db.execSQL("UPDATE listens SET millis=millis+?, counted=(counted OR millis+? >= ?) WHERE owner=? AND songId=? AND started=?",
                    arrayOf(delta, delta, threshold, owner, song.id, started))
                db.setTransactionSuccessful()
            } finally { db.endTransaction() }
        }
    }

    suspend fun listens(account: String?, year: Int, zone: ZoneId) = withContext(writes) {
        val period = YearRecap.range(year, zone)
        val query = "SELECT owner,metadata,started,millis,counted FROM listens WHERE owner IN (?,?) AND started BETWEEN ? AND ?"
        readableDatabase.rawQuery(query, arrayOf(YearRecap.DEVICE, account.orEmpty(), period.first.toString(), period.last.toString())).use { cursor ->
            buildList { while (cursor.moveToNext()) add(RecapListen(cursor.getString(0), decode(cursor.getString(1)), cursor.getLong(2), cursor.getLong(3), cursor.getInt(4) != 0)) }
        }
    }

    suspend fun firstYear(account: String?, zone: ZoneId): Int? = withContext(Dispatchers.IO) {
        readableDatabase.rawQuery("SELECT MIN(started) FROM listens WHERE owner IN (?,?)", arrayOf(YearRecap.DEVICE, account.orEmpty())).use {
            if (it.moveToFirst() && !it.isNull(0)) Instant.ofEpochMilli(it.getLong(0)).atZone(zone).year else null
        }
    }

    suspend fun metadata(account: String, ids: Collection<String>) = withContext(Dispatchers.IO) {
        buildMap {
            for (chunk in ids.distinct().chunked(400)) {
                val query = "SELECT metadata FROM tracks WHERE owner=? AND songId IN (" + chunk.joinToString { "?" } + ")"
                readableDatabase.rawQuery(query, (listOf(account) + chunk).toTypedArray()).use { rows ->
                    while (rows.moveToNext()) { val song = decode(rows.getString(0)); put(song.id, song) }
                }
            }
        }
    }

    suspend fun cache(account: String, songs: List<Song>) = withContext(Dispatchers.IO) {
        val db = writableDatabase
        db.beginTransaction()
        try {
            for (song in songs) db.insertWithOnConflict("tracks", null, ContentValues().apply {
                put("owner", account); put("songId", song.id); put("metadata", NavidromeClient.describe(song).toString())
            }, SQLiteDatabase.CONFLICT_REPLACE)
            db.setTransactionSuccessful()
        } finally { db.endTransaction() }
    }

    suspend fun remote(account: String, year: Int, zone: ZoneId): List<RemoteRecapPlay>? = withContext(Dispatchers.IO) {
        val db = readableDatabase
        if (!db.rawQuery("SELECT 1 FROM imported WHERE owner=? AND year=?", arrayOf(account, year.toString())).use { it.moveToFirst() }) return@withContext null
        val range = YearRecap.range(year, zone)
        db.rawQuery("SELECT eventId,songId,started FROM remote WHERE owner=? AND started BETWEEN ? AND ?",
            arrayOf(account, range.first.toString(), range.last.toString())).use { cursor ->
            buildList { while (cursor.moveToNext()) add(RemoteRecapPlay(cursor.getLong(0), cursor.getString(1), cursor.getLong(2))) }
        }
    }

    suspend fun storeRemote(account: String, year: Int, zone: ZoneId, rows: List<RemoteRecapPlay>) = withContext(Dispatchers.IO) {
        val db = writableDatabase
        val range = YearRecap.range(year, zone)
        db.beginTransaction()
        try {
            db.delete("remote", "owner=? AND started BETWEEN ? AND ?", arrayOf(account, range.first.toString(), range.last.toString()))
            for (play in rows) db.insertWithOnConflict("remote", null, ContentValues().apply {
                put("owner", account); put("eventId", play.id); put("songId", play.songId); put("started", play.startedAt)
            }, SQLiteDatabase.CONFLICT_REPLACE)
            db.insertWithOnConflict("imported", null, ContentValues().apply { put("owner",account); put("year", year) }, SQLiteDatabase.CONFLICT_IGNORE)
            db.setTransactionSuccessful()
        } finally { db.endTransaction() }
    }

    private fun decode(raw: String) = NavidromeClient.song(Json.parseToJsonElement(raw).jsonObject)
    companion object {
        @Volatile private var instance: RecapJournal? = null
        fun get(context: Context) = instance ?: synchronized(this) { instance ?: RecapJournal(context.applicationContext).also { instance = it } }
    }
}

internal class RecapRecorder(private val journal: RecapJournal, private val player: Player) : Player.Listener {
    private val handler = Handler(Looper.getMainLooper())
    private var since: Long? = null
    private var owner: String? = null
    private var song: Song? = null
    private var entry: String? = null
    private var started = 0L
    private var duration = 0L
    private val checkpoint = object : Runnable {
        override fun run() { flush(); update(); }
    }

    private fun flush() {
        handler.removeCallbacks(checkpoint)
        val from = since ?: return
        since = null
        owner?.let { account -> song?.let { journal.add(account, it, started, SystemClock.elapsedRealtime() - from, duration) } }
    }

    private fun update() {
        if (!player.isPlaying || owner == null || song == null || since != null) return
        if (player.duration > 0) duration = player.duration
        if (started == 0L) started = System.currentTimeMillis()
        current = Triple(checkNotNull(owner), checkNotNull(song).id, started)
        since = SystemClock.elapsedRealtime()
        handler.postDelayed(checkpoint, 10_000)
    }

    override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
        flush()
        val extras = mediaItem?.mediaMetadata?.extras
        val nextOwner = extras?.getString("recapOwner")
        val key = extras?.getString("recapEntry")
        val preserved = reason == Player.MEDIA_ITEM_TRANSITION_REASON_PLAYLIST_CHANGED && key != null && key == entry && owner == nextOwner
        if (!preserved) {
            started = extras?.getLong("recapResume")?.takeIf { it > 0 && reason == Player.MEDIA_ITEM_TRANSITION_REASON_PLAYLIST_CHANGED } ?: 0L
        }
        entry = key
        owner = nextOwner
        song = mediaItem?.let { item ->
            val meta = item.mediaMetadata
            Song(item.mediaId, meta.title?.toString().orEmpty(), meta.artist?.toString().orEmpty(),
                meta.albumTitle?.toString().orEmpty(), extras?.getString("coverId"), extras?.getLong("durationMillis")?.takeIf { it > 0 }?.div(1000.0))
        }
        current = null
        duration = extras?.getLong("durationMillis") ?: 0
        update()
    }

    override fun onIsPlayingChanged(isPlaying: Boolean) { if (isPlaying) update() else flush() }
    fun close() { flush(); player.removeListener(this); current = null }

    companion object {
        @Volatile private var current: Triple<String,String,Long>? = null
        fun startOf(owner: String, song: String): Long? = current?.takeIf { it.first == owner && it.second == song }?.third
    }
}
