package app.nocturne.core

import java.io.*
import java.nio.ByteBuffer
import java.security.DigestInputStream
import java.security.MessageDigest
import kotlinx.serialization.json.*

/** Переносит оригиналы без адресов и идентификаторов библиотеки. Файлы читаются потоково. */
object PlaylistPackage {
    private val magic = "NCTPL001".toByteArray(Charsets.US_ASCII)
    private const val maxManifest = 4 * 1024 * 1024
    private const val maxTracks = 10_000
    val extensions = setOf("mp3","m4a","m4b","aac","flac","wav","aif","aiff")
    data class Member(val name: String, val size: Long, val sha256: String)
    data class Manifest(val name: String, val files: List<Member>, val order: List<Int>)

    fun visibleTracks(stored: List<String>, catalog: Map<String,Song>) = stored.mapNotNull(catalog::get)

    fun exportOrder(visible: List<Song>, pathOf: (String) -> String?): List<String>? {
        if (visible.isEmpty()) return null
        return visible.map { song ->
            val path = pathOf(song.id) ?: return null
            if (File(path).extension.lowercase() !in extensions) return null
            song.id
        }
    }

    fun digest(file: File): String {
        val hash = MessageDigest.getInstance("SHA-256")
        DigestInputStream(file.inputStream(), hash).use { stream ->
            val buffer = ByteArray(64 * 1024)
            while (stream.read(buffer) != -1) { }
        }
        return hash.digest().hex()
    }
    private fun ByteArray.hex() = joinToString("") { "%02x".format(it) }
    fun portable(name: String): Boolean {
        val reserved = setOf("CON","PRN","NUL","AUX") + (1..9).flatMap { listOf("COM$it","LPT$it") }
        return name.isNotBlank() && name.toByteArray().size <= 255 && !name.startsWith('.') &&
            !name.endsWith(' ') && !name.endsWith('.') && name.substringBefore('.').uppercase() !in reserved &&
            name.none { it.isISOControl() || it in "<>:\"/\\|?*" }
    }
    private fun validate(m: Manifest) {
        require(m.name.isNotBlank() && m.name.none(Char::isISOControl))
        require(m.files.size in 1..maxTracks && m.order.size in 1..maxTracks && m.order.all { it in m.files.indices })
        require(m.files.indices.all(m.order.toHashSet()::contains))
        require(m.files.distinctBy { it.sha256 }.size == m.files.size)
        m.files.forEach { f ->
            require(portable(f.name) &&
                    f.name.substringAfterLast('.', "").lowercase() in extensions && f.size > 0 &&
                    f.sha256.matches(Regex("[0-9a-f]{64}")))
        }
    }

    fun write(name: String, tracks: List<File>, output: OutputStream) {
        require(tracks.size <= maxTracks)
        val members = mutableListOf<Member>()
        val sources = mutableListOf<File>()
        val fingerprints = mutableMapOf<File, String>()
        val indices = mutableMapOf<String, Int>()
        val order = tracks.map { file ->
            val hash = fingerprints.getOrPut(file) { digest(file) }
            indices.getOrPut(hash) {
                require(file.extension.lowercase() in extensions)
                val safeName = file.name.takeIf(::portable) ?: "Track-${members.size+1}.${file.extension.lowercase()}"
                members += Member(safeName, file.length(), hash)
                sources += file
                members.lastIndex
            }
        }
        val manifest = Manifest(name,members,order)
        validate(manifest)
        val header = buildJsonObject {
            put("name", name)
            putJsonArray("files") { members.forEach { f -> addJsonObject {
                put("name", f.name); put("size", f.size); put("sha256", f.sha256)
            } } }
            put("order", JsonArray(order.map(::JsonPrimitive)))
        }.toString().toByteArray()
        require(header.size <= maxManifest)
        val data = DataOutputStream(BufferedOutputStream(output))
        data.write(magic); data.writeInt(header.size); data.write(header)
        sources.forEachIndexed { index, file ->
            val hash = MessageDigest.getInstance("SHA-256")
            val size = DigestInputStream(file.inputStream(), hash).use { it.copyTo(data) }
            require(size == members[index].size && hash.digest().hex() == members[index].sha256)
        }
        data.flush()
    }

    /** Только временный каталог вызывающей стороны меняется до успешной проверки последнего байта. */
    fun read(input: InputStream, staging: File): Manifest {
        val data = DataInputStream(BufferedInputStream(input))
        val prefix = ByteArray(magic.size).also(data::readFully)
        require(prefix.contentEquals(magic))
        val length = data.readInt()
        require(length in 1..maxManifest)
        val json = Charsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(ByteArray(length).also(data::readFully))).toString()
        val obj = Json.parseToJsonElement(json).jsonObject
        fun string(o: JsonObject, key: String) = o.getValue(key).jsonPrimitive.also { require(it.isString) }.content
        val manifest = Manifest(string(obj,"name"), obj.getValue("files").jsonArray.map { element ->
            val f = element.jsonObject
            Member(string(f,"name"), f.getValue("size").jsonPrimitive.also { require(!it.isString) }.long,string(f,"sha256"))
        }, obj.getValue("order").jsonArray.map { it.jsonPrimitive.also { p -> require(!p.isString) }.int })
        validate(manifest)
        val buffer = ByteArray(64 * 1024)
        manifest.files.forEachIndexed { index, f ->
            val hash = MessageDigest.getInstance("SHA-256")
            File(staging,index.toString()).outputStream().use { out ->
                var remaining = f.size
                while (remaining > 0) {
                    val count = minOf(remaining,buffer.size.toLong()).toInt()
                    data.readFully(buffer,0,count)
                    out.write(buffer,0,count); hash.update(buffer,0,count); remaining -= count
                }
            }
            require(hash.digest().hex() == f.sha256)
        }
        require(data.read() == -1)
        return manifest
    }
}
