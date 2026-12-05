package app.nocturne.music

import android.content.Context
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

    fun lists(): List<Playlist> = prefs.all.keys.filter { it.startsWith("local:playlist:") }.mapNotNull { id ->
        read(id)?.let { Playlist(id, it.getValue("name").jsonPrimitive.content, it.getValue("tracks").jsonArray.size) }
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
        val json = buildJsonObject { put("name", name); put("tracks", JsonArray(ids.map(::JsonPrimitive))) }
        prefs.edit().putString(id, json.toString()).apply()
    }

    fun remove(id: String) { prefs.edit().remove(id).apply() }

    fun forgetTrack(id: String) {
        setFavorite(id, false)
        for (list in lists()) {
            val stored = tracks(list.id)
            if (id in stored) save(list.id, list.name, stored.filterNot { it == id })
        }
        for (album in albums()) {
            if (id in album.tracks) save(album.id, album.name, album.tracks.filterNot { it == id })
        }
    }
}
