package app.nocturne.core

import java.net.URI
import java.security.MessageDigest
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response

data class DirectAudioLink private constructor(val url: String, val id: String, val host: String, val title: String) {
    companion object {
        const val PREFIX = "local:web:"

        fun parse(input: String): DirectAudioLink? {
            val url = input.trim().substringBefore('#')
            val uri = runCatching { URI(url) }.getOrNull() ?: return null
            val http = url.toHttpUrlOrNull() ?: return null
            if (uri.scheme?.lowercase() !in setOf("http", "https") || uri.rawAuthority.isNullOrBlank() ||
                uri.rawUserInfo != null || uri.rawAuthority.contains('@')) return null
            val hash = MessageDigest.getInstance("SHA-256").digest(url.toByteArray(Charsets.UTF_8))
                .joinToString("") { "%02x".format(it) }
            val name = http.pathSegments.lastOrNull().orEmpty().filterNot(Char::isISOControl).trim()
            return DirectAudioLink(url, PREFIX + hash, http.host, name.ifBlank { http.host })
        }
    }

    data class Resume(val offset: Long, val validator: String, val expected: Long)

    /** Независимая сверка If-Range и границ защищает частичный файл при замене объекта на сервере. */
    fun openTransfer(client: OkHttpClient, resume: Resume?): Response {
        if (resume == null || resume.offset <= 0 || resume.expected > 0 && resume.offset >= resume.expected) return open(client)
        val request = Request.Builder().url(url).header("Range", "bytes=${resume.offset}-")
            .header("Accept-Encoding", "identity").header("If-Range",resume.validator).build()
        val call = client.newCall(request)
        call.timeout().timeout(600L,java.util.concurrent.TimeUnit.SECONDS)
        val response = call.execute()
        val total = response.header("Content-Range")?.substringAfterLast('/')?.toLongOrNull() ?: -1
        val expectedRange = "bytes ${resume.offset}-${total - 1}/$total"
        if (response.code == 206 && total > resume.offset && (resume.expected < 0 || total == resume.expected) && response.header("Content-Range").equals(expectedRange, true) &&
            response.validator() == resume.validator && response.header("Content-Encoding","identity") == "identity" &&
            response.body?.contentLength()?.let { it < 0 || it == total - resume.offset } == true) return response
        if (response.code == 200) {
            try {
                require(isAudio(response.peekBody(512).bytes(), response.header("Content-Type").orEmpty()))
                return response
            } catch (e: Exception) { response.close(); throw e }
        }
        val retry = response.code == 206 || response.code == 416
        response.close()
        if (retry) return open(client)
        throw java.io.IOException()
    }

    /** Проверяем реальные байты, поскольку даже URL с окончанием .mp3 может вести на форму входа. */
    fun open(client: OkHttpClient, probe: Boolean = false): Response {
        val request = Request.Builder().url(url).header("Accept-Encoding","identity").apply { if (probe) header("Range", "bytes=0-511") }.build()
        val call = client.newCall(request)
        call.timeout().timeout(if (probe) 15L else 600L, java.util.concurrent.TimeUnit.SECONDS)
        val response = call.execute()
        try {
            require(response.code == 200 || probe && response.code == 206)
            val bytes = response.peekBody(512).bytes()
            require(isAudio(bytes, response.header("Content-Type").orEmpty()))
            return response
        } catch (failure: Exception) {
            response.close()
            throw failure
        }
    }
}

private fun isAudio(bytes: ByteArray, contentType: String): Boolean {
    if (bytes.size < 4) return false
    val mime = contentType.substringBefore(';').trim().lowercase()
    val prefix = bytes.toString(Charsets.ISO_8859_1)
    val text = bytes.toString(Charsets.UTF_8).trimStart('\uFEFF', ' ', '\r', '\n', '\t')
    if (text.startsWith("<") || text.startsWith("{") || text.startsWith("[") || text.startsWith("#") ||
        mime.startsWith("text/") || mime.startsWith("video/") || "html" in mime || "json" in mime || "mpegurl" in mime || "scpls" in mime) return false
    return prefix.startsWith("ID3") || prefix.startsWith("OggS") || prefix.startsWith("fLaC") ||
        prefix.startsWith("RIFF") && prefix.startsWith("WAVE", 8) ||
        prefix.startsWith("FORM") && (prefix.startsWith("AIFF", 8) || prefix.startsWith("AIFC", 8)) ||
        prefix.startsWith("ftyp", 4) || (bytes[0].toInt() and 255) == 255 && (bytes[1].toInt() and 224) == 224
}


/** Только сильная метка или дата могут использоваться для If-Range. */
fun Response.validator(): String? = header("ETag")?.takeIf { it.startsWith('"') && it.endsWith('"') }
    ?: header("Last-Modified")?.takeIf { headers.getDate("Last-Modified") != null }
