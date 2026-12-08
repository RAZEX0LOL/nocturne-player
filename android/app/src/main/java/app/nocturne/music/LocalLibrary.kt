package app.nocturne.music

import android.content.Context
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import java.io.IOException
import java.security.MessageDigest
import java.security.DigestInputStream
import app.nocturne.core.LOCAL_ID_PREFIX
import app.nocturne.core.PlaylistPackage
import app.nocturne.core.Song
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Музыка, которая лежит на самом телефоне (shared/spec/offline.md).
 *
 * Файлы живут в папке приложения `Music`: она видна файловому менеджеру и не требует разрешений
 * на чужие файлы. Добавить туда музыку можно системным выбором файлов или папки — что выбрали,
 * копируется внутрь, чтобы трек не пропал вместе с отозванным доступом.
 */
class LocalLibrary(private val context: Context) {
    private val folder: File = File(context.getExternalFilesDir(null) ?: context.filesDir, "Music").apply { mkdirs() }
    private val covers: File = File(context.cacheDir, "covers").apply { mkdirs() }

    /** Путь к файлу по идентификатору трека — по нему плеер играет без сети. */
    @Volatile private var paths: Map<String, String> = emptyMap()

    fun pathOf(id: String) = paths[id]

    suspend fun scan(): List<Song> = withContext(Dispatchers.IO) {
        val found = mutableMapOf<String, String>()
        val songs = folder.walkTopDown()
            .filter { it.isFile && it.extension.lowercase() in AUDIO_EXTENSIONS }
            .sortedBy { it.path }
            .map { file -> read(file).also { found[it.id] = file.absolutePath } }
            .toList()
        paths = found
        songs.sortedWith(compareBy({ it.album }, { it.track ?: 0 }, { it.title }))
    }

    data class ImportResult(var added: Int = 0, var duplicates: Int = 0, val failed: MutableList<Uri> = mutableListOf())

    suspend fun import(uris: List<Uri>): ImportResult = withContext(Dispatchers.IO) {
        val result = ImportResult()
        val bySize = folder.walkTopDown().filter { it.isFile && it.extension.lowercase() in AUDIO_EXTENSIONS }
            .groupByTo(mutableMapOf()) { it.length() }
        val digests = mutableMapOf<File, ByteArray>()
        fun copy(uri: Uri, target: File, name: String?) {
            try {
                val filename = safeName(name ?: displayName(uri))
                if (filename.substringAfterLast('.', "").lowercase() !in AUDIO_EXTENSIONS) return
                val temp = File.createTempFile(".import-", ".part", target)
                try {
                    val hash = MessageDigest.getInstance("SHA-256")
                    val source = context.contentResolver.openInputStream(uri) ?: throw IOException()
                    DigestInputStream(source, hash).use { input -> temp.outputStream().use { output -> input.copyTo(output) } }
                    val digest = hash.digest()
                    val candidates = bySize.getOrPut(temp.length()) { mutableListOf() }
                    val duplicate = candidates.any { candidate ->
                        val existing = digests.getOrPut(candidate) {
                            val checksum = MessageDigest.getInstance("SHA-256")
                            DigestInputStream(candidate.inputStream(), checksum).use { stream ->
                                val buffer = ByteArray(64 * 1024)
                                while (stream.read(buffer) >= 0) { }
                            }
                            checksum.digest()
                        }
                        existing.contentEquals(digest)
                    }
                    if (duplicate) result.duplicates++ else {
                        val dest = unique(File(target, filename))
                        if (!temp.renameTo(dest)) throw IOException()
                        digests[dest] = digest
                        candidates += dest
                        result.added++
                    }
                } finally { temp.delete() }
            } catch (_: Exception) { result.failed += uri }
        }
        fun visit(tree: Uri, id: String, target: File) {
            if (!target.isDirectory && !target.mkdirs()) throw IOException()
            val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id)
            val columns = arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID, OpenableColumns.DISPLAY_NAME,
                DocumentsContract.Document.COLUMN_MIME_TYPE)
            val cursor = context.contentResolver.query(children, columns, null, null, null) ?: throw IOException()
            cursor.use {
                while (it.moveToNext()) {
                    val child = it.getString(0)
                    val name = safeName(it.getString(1))
                    if (it.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR) {
                        visit(tree, child, File(target, name))
                    } else copy(DocumentsContract.buildDocumentUriUsingTree(tree, child), target, name)
                }
            }
        }
        for (uri in uris.distinct()) {
            try {
                if (DocumentsContract.isTreeUri(uri) && uri.pathSegments.size == 2) {
                    val id = DocumentsContract.getTreeDocumentId(uri)
                    val root = DocumentsContract.buildDocumentUriUsingTree(uri, id)
                    visit(uri, id, File(folder, safeName(displayName(root))))
                } else copy(uri, folder, null)
            } catch (_: Exception) { result.failed += uri }
        }
        result
    }

    internal data class PlaylistImport(val manifest: PlaylistPackage.Manifest, val staging: File)

    internal suspend fun inspectPlaylist(uri: Uri): PlaylistImport = withContext(Dispatchers.IO) {
        val temp = java.nio.file.Files.createTempDirectory(context.cacheDir.toPath(), "playlist-").toFile()
        try {
            val stream = context.contentResolver.openInputStream(uri) ?: throw IOException()
            val manifest = stream.use { PlaylistPackage.read(it, temp) }
            PlaylistImport(manifest, temp)
        } catch (e: Exception) { temp.deleteRecursively(); throw e }
    }

    internal suspend fun installPlaylist(item: PlaylistImport, collections: DeviceCollections): String = withContext(Dispatchers.IO) {
        val m = item.manifest
        val sizes = m.files.mapTo(mutableSetOf()) { it.size }
        val existing = folder.walkTopDown().filter { it.isFile && it.extension.lowercase() in AUDIO_EXTENSIONS && it.length() in sizes }
            .associateByTo(mutableMapOf()) { PlaylistPackage.digest(it) }
        val added = mutableListOf<File>()
        try {
            val ids = m.files.mapIndexed { index, member ->
                val file = existing.getOrPut(member.sha256) {
                    val destination = unique(File(folder, member.name))
                    val tmp = File.createTempFile(".playlist-", ".part", folder)
                    try {
                        File(item.staging, index.toString()).copyTo(tmp, overwrite = true)
                        if (!tmp.renameTo(destination)) throw IOException()
                        added += destination
                        destination
                    } finally { tmp.delete() }
                }
                LOCAL_ID_PREFIX + stableHash(file.relativeTo(folder).path)
            }
            val order = m.order.map(ids::get)
            collections.lists().firstOrNull { it.name == m.name && collections.tracks(it.id) == order }?.id
                ?: collections.create(m.name, order)
        } catch (e: Exception) { added.forEach { it.delete() }; throw e }
    }

    internal suspend fun exportPlaylist(uri: Uri, name: String, ids: List<String>) = withContext(Dispatchers.IO) {
        val sources = ids.map { id -> pathOf(id)?.let(::File) ?: throw IOException() }
        val temporary = File.createTempFile("playlist-", ".tmp", context.cacheDir)
        try {
            temporary.outputStream().use { PlaylistPackage.write(name,sources,it) }
            val target = context.contentResolver.openOutputStream(uri,"wt") ?: throw IOException()
            target.use { out -> temporary.inputStream().use { it.copyTo(out) } }
        } finally { temporary.delete() }
    }

    private fun safeName(name: String?): String =
        name?.takeIf { it.isNotBlank() && it !in setOf(".", "..") && '/' !in it && '\\' !in it } ?: throw IOException()

    private fun displayName(uri: Uri): String? =
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        }

    fun remove(song: Song): Boolean {
        val path = paths[song.id] ?: return false
        return File(path).delete()
    }

    private fun unique(file: File): File {
        if (!file.exists()) return file
        val base = file.nameWithoutExtension
        val extension = if (file.extension.isEmpty()) "" else ".${file.extension}"
        return generateSequence(2) { it + 1 }.map { File(file.parentFile, "$base $it$extension") }.first { !it.exists() }
    }

    /** Читает теги; чего нет в тегах — берём из имени файла и папки, как на iPhone. */
    private fun read(file: File): Song {
        val relative = file.relativeTo(folder).path
        val id = LOCAL_ID_PREFIX + stableHash(relative)
        val (numberFromName, titleFromName) = splitTrackNumber(file.nameWithoutExtension)
        val folderName = file.parentFile?.takeIf { it != folder }?.name

        var title = titleFromName
        var artist: String? = null
        var album = folderName
        var track = numberFromName
        var duration: Double? = null
        var cover: String? = null

        runCatching {
            MediaMetadataRetriever().use { reader ->
                reader.setDataSource(file.absolutePath)
                reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_TITLE)?.trim()?.takeIf { it.isNotEmpty() }?.let { title = it }
                artist = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ARTIST)?.trim()?.takeIf { it.isNotEmpty() }
                reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ALBUM)?.trim()?.takeIf { it.isNotEmpty() }?.let { album = it }
                reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_CD_TRACK_NUMBER)
                    ?.substringBefore('/')?.trim()?.toIntOrNull()?.let { track = it }
                reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
                    ?.takeIf { it > 0 }?.let { duration = it / 1000.0 }
                reader.embeddedPicture?.let { picture ->
                    val target = File(covers, "${stableHash(relative)}.img")
                    if (target.exists() || runCatching { target.writeBytes(picture) }.isSuccess) cover = target.absolutePath
                }
            }
        }

        return Song(
            id = id,
            title = title,
            artist = artist ?: "Неизвестный исполнитель",
            album = album.orEmpty(),
            coverArt = cover?.let { FILE_COVER_PREFIX + it },
            duration = duration,
            track = track,
            suffix = file.extension.lowercase(), size = file.length(),
            // Импорт создаёт копию в каталоге приложения. Её дата сохраняется при повторном сканировании.
            created = file.lastModified().takeIf { it > 0 }?.let { java.time.Instant.ofEpochMilli(it).toString() },
        )
    }

    companion object {
        val AUDIO_EXTENSIONS = setOf("mp3", "m4a", "m4b", "aac", "flac", "wav", "ogg", "opus", "aif", "aiff")
        /** Обложка своего файла: путь на диске, а не идентификатор на сервере. */
        const val FILE_COVER_PREFIX = "file:"

        /** FNV-1a: одинаковый идентификатор при каждом запуске, в отличие от hashCode. */
        fun stableHash(text: String): String {
            var hash = -0x340d631b7bdddcdbL
            for (byte in text.toByteArray()) {
                hash = hash xor (byte.toLong() and 0xff)
                hash *= 0x100000001b3L
            }
            return java.lang.Long.toHexString(hash).padStart(16, '0')
        }

        /** «03 - Название» → (3, «Название»): ведущее число в имени файла — номер трека. */
        fun splitTrackNumber(name: String): Pair<Int?, String> {
            val digits = name.takeWhile { it.isDigit() }
            if (digits.length !in 1..3) return null to name
            val rest = name.drop(digits.length).trimStart(' ', '.', '-', '_')
            return if (rest.isEmpty()) null to name else digits.toIntOrNull() to rest
        }
    }
}
