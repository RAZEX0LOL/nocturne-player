package app.nocturne.core

import java.io.IOException
import java.time.Duration
import java.time.LocalDate
import java.time.ZoneId
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.serialization.json.*
import okhttp3.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody

data class RemoteRecapPlay(val id: Long, val songId: String, val startedAt: Long)

/** У событий Navidrome есть время начала, но нет фактически прослушанной длительности. */
class RecapRemote(private val credentials: Credentials) {
    private val catalog = NavidromeClient(credentials, http)

    suspend fun plays(year: Int, zone: ZoneId = ZoneId.systemDefault()): List<RemoteRecapPlay> {
        val firstDay = LocalDate.of(year, 1, 1)
        val first = firstDay.atStartOfDay(zone).toEpochSecond()
        val last = firstDay.plusYears(1).atStartOfDay(zone).toEpochSecond() - 1
        val server = catalog.request("ping")
        val type = server["type"]?.jsonPrimitive?.contentOrNull
        if (!type.equals("navidrome", ignoreCase = true)) throw MusicException("История Navidrome недоступна.")
        val login = buildJsonObject { put("username", credentials.username); put("password", credentials.password) }
        val base = credentials.server
        val token = json(Request.Builder().url(base.newBuilder().addPathSegments("auth/login").build())
            .post(login.toString().toRequestBody("application/json".toMediaType())).build())
            .jsonObject["token"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotBlank() }
            ?: throw MusicException("История Navidrome недоступна.")

        val rows = mutableMapOf<Long, RemoteRecapPlay>()
        var offset = 0
        while (true) {
            val url = base.newBuilder().addPathSegments("api/scrobble")
                .addQueryParameter("from", first.toString()).addQueryParameter("to", last.toString())
                .addQueryParameter("_sort", "id").addQueryParameter("_order", "ASC")
                .addQueryParameter("_start", offset.toString()).addQueryParameter("_end", (offset + 500).toString()).build()
            val page = json(Request.Builder().url(url).header("X-ND-Authorization", "Bearer $token").build()).jsonArray
            if (page.isEmpty()) return rows.values.toList()
            val previousSize = rows.size
            for (record in page) {
                val obj = record.jsonObject
                val id = obj.getValue("id").jsonPrimitive.long
                val time = obj.getValue("submissionTime").jsonPrimitive.long
                val songId = obj.getValue("mediaFileId").jsonPrimitive.content
                if (time !in first..last || songId.isBlank()) throw MusicException("Сервер вернул неожиданный ответ.")
                rows[id] = RemoteRecapPlay(id, songId, time * 1000)
            }
            // Некоторые прокси возвращают одну и ту же страницу при любом смещении.
            if (rows.size == previousSize) throw MusicException("Сервер вернул неожиданный ответ.")
            offset += page.size
        }
    }

    private suspend fun song(id: String): Song? = try {
        catalog.request("getSong", mapOf("id" to id))["song"]?.jsonObject
            ?.let(NavidromeClient::song)?.takeIf { it.id == id }
    } catch (error: MusicException) {
        if (error.values["code"] == "70" || error.values["status"] == "404") null else throw error
    }

    suspend fun songs(ids: Set<String>): Map<String, Song> {
        val missing = ids.toMutableSet()
        val found = mutableMapOf<String, Song>()
        var offset = 0
        val seen = mutableSetOf<String>()
        // Для большой истории дешевле прочитать каталог страницами, чем запрашивать каждую песню.
        while (missing.size > 60) {
            val page = catalog.request("search3", mapOf("query" to "", "songCount" to "500",
                "songOffset" to offset.toString(), "albumCount" to "0", "artistCount" to "0"))
            val entries = page["searchResult3"]?.jsonObject?.get("song")?.jsonArray.orEmpty()
            val before = seen.size
            for (entry in entries) {
                val info = entry.jsonObject
                val id = info["id"]?.jsonPrimitive?.contentOrNull ?: continue
                seen.add(id)
                if (missing.remove(id)) found[id] = NavidromeClient.song(info)
            }
            if (seen.size == before) break
            offset += entries.size
        }
        for (group in missing.chunked(6)) {
            coroutineScope { group.map { id -> async { song(id) } }.awaitAll() }
                .filterNotNull().associateByTo(found) { it.id }
        }
        return found
    }

    private suspend fun json(request: Request): JsonElement = suspendCancellableCoroutine { continuation ->
        val call = http.newCall(request)
        continuation.invokeOnCancellation { call.cancel() }
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                if (continuation.isActive) continuation.resumeWithException(MusicException("История Navidrome недоступна.", MusicException.Kind.network))
            }
            override fun onResponse(call: Call, response: Response) {
                response.use {
                    if (!continuation.isActive) return
                    try {
                        if (!it.isSuccessful) throw IOException()
                        continuation.resume(Json.parseToJsonElement(it.body?.string().orEmpty()))
                    } catch (_: Exception) {
                        continuation.resumeWithException(MusicException("История Navidrome недоступна."))
                    }
                }
            }
        })
    }

    private companion object {
        // Адрес из Location не должен получить ни пароль, ни токен исходного сервера.
        val http = OkHttpClient.Builder().callTimeout(Duration.ofSeconds(25))
            .followRedirects(false).followSslRedirects(false).build()
    }
}
