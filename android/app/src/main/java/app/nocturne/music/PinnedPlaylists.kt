package app.nocturne.music

import android.content.Context
import app.nocturne.core.NavidromeClient
import app.nocturne.core.Playlist
import app.nocturne.core.Song
import kotlinx.serialization.json.*

/** Состав закреплённой подборки должен переживать очистку вытесняемого кэша каталога. */
internal class PinnedPlaylists(context: Context, owner: String) {
    private val prefs = context.getSharedPreferences("pins-" + accountHash(owner), Context.MODE_PRIVATE)
    val ids: Set<String> get() = prefs.all.keys

    data class Snapshot(val playlist: Playlist, val songs: List<Song>)

    fun read(id: String): Snapshot? = prefs.getString(id, null)?.let { encoded ->
        runCatching {
            val json = Json.parseToJsonElement(encoded).jsonObject
            val songs = json.getValue("songs").jsonArray.map { NavidromeClient.song(it.jsonObject) }
            Snapshot(Playlist(id, json.getValue("name").jsonPrimitive.content, songs.size, json["cover"]?.jsonPrimitive?.contentOrNull), songs)
        }.getOrNull()
    }

    fun save(playlist: Playlist, songs: List<Song>) {
        val value = buildJsonObject {
            put("name", playlist.name)
            playlist.coverArt?.let { put("cover", it) }
            put("songs", JsonArray(songs.map(NavidromeClient::describe)))
        }
        prefs.edit().putString(playlist.id, value.toString()).apply()
    }

    fun remove(id: String) = prefs.edit().remove(id).apply()
}
