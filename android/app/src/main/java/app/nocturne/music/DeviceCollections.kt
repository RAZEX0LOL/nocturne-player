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
    }
}
