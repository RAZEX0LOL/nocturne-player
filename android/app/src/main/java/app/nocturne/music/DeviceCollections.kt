package app.nocturne.music

import android.content.Context
import app.nocturne.core.NavidromeClient
import app.nocturne.core.Song
import app.nocturne.core.isLocalId
import app.nocturne.core.Playlist
import java.util.UUID
import kotlinx.serialization.json.*

/** Порядок и повторы принадлежат плейлисту. Музыкальные файлы остаются в библиотеке устройства. */
internal class DeviceCollections(context: Context) {
    private val prefs = context.getSharedPreferences("device-collections", Context.MODE_PRIVATE)
    val favoriteIds: Set<String> get() = prefs.getStringSet("favorites", emptySet()).orEmpty().toSet()
    fun setFavorite(id: String, on: Boolean) {
        prefs.edit().putStringSet("favorites", if (on) favoriteIds + id else favoriteIds - id).apply()
    }

    fun lists(owner: String? = null): List<Playlist> = prefs.all.keys.filter { it.startsWith("local:playlist:") }.mapNotNull { id ->
        read(id)?.takeIf { it["owner"]?.jsonPrimitive?.contentOrNull?.let { stored -> stored == owner } != false }?.let { Playlist(id, it.getValue("name").jsonPrimitive.content, it.getValue("tracks").jsonArray.size) }
    }.sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it.name })

    private fun read(id: String): JsonObject? = prefs.getString(id, null)?.let {
        runCatching { Json.parseToJsonElement(it).jsonObject }.getOrNull()
    }

    fun tracks(id: String): List<String> = read(id)?.get("tracks")?.jsonArray?.map { it.jsonPrimitive.content }.orEmpty()
    fun create(name: String, ids: List<String>): String = ("local:playlist:" + UUID.randomUUID()).also { save(it, name, ids) }

    data class SavedAlbum(val id: String, val name: String, val tracks: List<String>)

    fun albums(): List<SavedAlbum> = prefs.all.keys.filter { it.startsWith("local:album:") }.mapNotNull { id ->
        val album = read(id) ?: return@mapNotNull null
        val name = album["name"]?.jsonPrimitive?.contentOrNull ?: return@mapNotNull null
        SavedAlbum(id, name, album["tracks"]?.jsonArray.orEmpty().map { it.jsonPrimitive.content }.distinct())
    }.sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it.name })

    fun createAlbum(name: String, ids: List<String>) {
        save("local:album:" + UUID.randomUUID(), name, ids.distinct())
    }

    fun save(id: String, name: String, ids: List<String>) {
        val existing = read(id)
        val json = buildJsonObject {
            existing?.forEach { (key, value) -> put(key, value) }
            put("name", name); put("tracks", JsonArray(ids.map(::JsonPrimitive)))
        }
        prefs.edit().putString(id, json.toString()).apply()
    }

    fun saveRecap(year: Int, name: String, owner: String?, songs: List<Song>) {
        val id = "local:playlist:recap-$year-${owner ?: "device"}"
        val json = buildJsonObject {
            put("name", name)
            put("tracks", JsonArray(songs.map { JsonPrimitive(it.id) }))
            if (owner != null) {
                put("owner", owner)
                put("serverTracks", JsonArray(songs.filterNot { isLocalId(it.id) }.map(NavidromeClient::describe)))
            }
        }
        prefs.edit().putString(id, json.toString()).apply()
    }

    fun serverTracks(id: String, owner: String?): List<Song> {
        val data = read(id) ?: return emptyList()
        if (owner == null || data["owner"]?.jsonPrimitive?.content != owner) return emptyList()
        return data["serverTracks"]?.jsonArray.orEmpty().map { NavidromeClient.song(it.jsonObject) }
    }

    fun remove(id: String) { prefs.edit().remove(id).apply() }

    fun forgetTrack(id: String) {
        setFavorite(id, false)
        for (listId in prefs.all.keys.filter { it.startsWith("local:playlist:") }) {
            val stored = tracks(listId)
            if (id in stored) save(listId, read(listId)?.get("name")?.jsonPrimitive?.content.orEmpty(), stored.filterNot { it == id })
        }
        for (album in albums()) {
            if (id in album.tracks) save(album.id, album.name, album.tracks.filterNot { it == id })
        }
    }
}
