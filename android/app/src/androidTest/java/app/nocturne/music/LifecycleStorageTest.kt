package app.nocturne.music

import androidx.test.platform.app.InstrumentationRegistry
import app.nocturne.core.*
import java.io.File
import java.util.UUID
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

class LifecycleStorageTest {
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext

    @Test fun importAndExportPortablePlaylistTracksAcrossDevices() = runBlocking {
        val library = LocalLibrary(context)
        val collections = DeviceCollections(context)
        val original = File.createTempFile("shared-playlist-", ".nocturneplaylist",context.cacheDir)
        val output = File(context.getExternalFilesDir(null),"android.nocturneplaylist")
        val previous = library.scan().map { it.id }.toSet()
        val previousLists = collections.lists().map { it.id }.toSet()
        try {
            InstrumentationRegistry.getInstrumentation().context.assets.open("road.nocturneplaylist").use { input ->
                original.outputStream().use { input.copyTo(it) }
            }
            val inspection = library.inspectPlaylist(android.net.Uri.fromFile(original))
            try {
                assertEquals("Дорога",inspection.manifest.name)
                val id = library.installPlaylist(inspection,collections)
                library.scan()
                assertEquals(id,library.installPlaylist(inspection,collections))
                val ids = collections.tracks(id)
                assertEquals(3,ids.size)
                assertEquals(ids.first(),ids.last())
                assertNotEquals(ids[0],ids[1])
                library.exportPlaylist(android.net.Uri.fromFile(output),"Дорога",ids)
                val again = library.inspectPlaylist(android.net.Uri.fromFile(output))
                try {
                    assertEquals(inspection.manifest.order.map { inspection.manifest.files[it].sha256 },again.manifest.order.map { again.manifest.files[it].sha256 })
                } finally { again.staging.deleteRecursively() }
            } finally { inspection.staging.deleteRecursively() }
        } finally {
            original.delete()
            collections.lists().filter { it.id !in previousLists }.forEach { collections.remove(it.id) }
            library.scan().filter { it.id !in previous }.forEach(library::remove)
        }
    }

    @Test fun resumesInterruptedWebTransferOnDevice() = runBlocking {
        val audio = context.assets.open("listening/demo_0.m4a").use { it.readBytes() }
        val server = okhttp3.mockwebserver.MockWebServer()
        val web = WebTracks.get(context)
        val store = DownloadStore.get(context)
        val settings = Settings(context)
        server.enqueue(okhttp3.mockwebserver.MockResponse().setHeader("ETag","\"original\"").setHeader("Content-Type","audio/mp4")
            .setBody(okio.Buffer().write(audio)).setSocketPolicy(okhttp3.mockwebserver.SocketPolicy.DISCONNECT_DURING_RESPONSE_BODY))
        val link = requireNotNull(DirectAudioLink.parse(server.url("/partial.m4a").toString()))
        try {
            web.enqueue(link)
            web.run(store,settings)
            server.takeRequest()
            val failed = requireNotNull(web.entries.value[link.id])
            assertEquals(WebTracks.Status.failed,failed.status)
            assertTrue(failed.received in 1 until audio.size.toLong())
            val offset = failed.received.toInt()
            server.enqueue(okhttp3.mockwebserver.MockResponse().setResponseCode(206).setHeader("ETag","\"original\"")
                .setHeader("Content-Range","bytes $offset-${audio.lastIndex}/${audio.size}")
                .setBody(okio.Buffer().write(audio,offset,audio.size-offset)))
            web.enqueue(link)
            web.run(store,settings)
            val resumed = server.takeRequest()
            assertEquals("bytes=$offset-",resumed.getHeader("Range"))
            assertEquals("\"original\"",resumed.getHeader("If-Range"))
            assertEquals(WebTracks.Status.saved,web.entries.value[link.id]?.status)
            assertArrayEquals(audio,File(requireNotNull(web.path(link.id))).readBytes())
        } finally { web.remove(link.id,false); server.shutdown() }
    }

    @Test fun queuedDownloadsAreDurableAndOwned() = runBlocking {
        val owner = "test-${UUID.randomUUID()}@https://a"
        val other = "test-${UUID.randomUUID()}@https://b"
        val store = DownloadStore.get(context)
        try {
            store.use(owner)
            store.enqueue(owner, listOf(Song("same", "A")), StreamQuality.mp3High)
            store.use(other)
            store.enqueue(other, listOf(Song("same", "B")), StreamQuality.original)
            assertEquals("B", store.jobs().single().song.title)
            store.use(owner)
            assertEquals("A", store.jobs().single().song.title)
            val payload = File(context.filesDir, "downloads/${accountHash(owner)}/queue.json").readText()
            assertFalse(payload.contains("password"))
            assertFalse(payload.contains("?t="))
            store.remove(Song("same", "A"))
            assertTrue(store.jobs(owner).isEmpty())
            assertEquals("B", store.jobs(other).single().song.title)
        } finally {
            store.use(null)
            File(context.filesDir, "downloads/${accountHash(owner)}").deleteRecursively()
            File(context.filesDir, "downloads/${accountHash(other)}").deleteRecursively()
        }
    }

    @Test fun importIdenticalFilesOnceAndReportUnreadableDocuments() = runBlocking {
        if (android.os.Build.VERSION.SDK_INT < 29) return@runBlocking
        val resolver = context.contentResolver
        val label = UUID.randomUUID().toString() + ".wav"
        val created = mutableListOf<android.net.Uri>()
        val library = LocalLibrary(context)
        val oldIds = library.scan().map { it.id }.toSet()
        try {
            fun document(fill: Byte): android.net.Uri {
                val uri = requireNotNull(resolver.insert(android.provider.MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                    android.content.ContentValues().apply {
                        put(android.provider.MediaStore.MediaColumns.DISPLAY_NAME, label)
                        put(android.provider.MediaStore.MediaColumns.MIME_TYPE, "audio/wav")
                        put(android.provider.MediaStore.MediaColumns.RELATIVE_PATH, "Download/Nocturne-$fill")
                    }))
                created += uri
                requireNotNull(resolver.openOutputStream(uri)).use { it.write(label.toByteArray() + ByteArray(100) { fill }) }
                return uri
            }
            val first = document(1)
            val second = document(2)
            assertNotEquals(first, second)
            val imported = library.import(listOf(first, second))
            assertEquals(imported.toString(), 2, imported.added)
            val again = library.import(listOf(first, second))
            assertEquals(0, again.added)
            assertEquals(2, again.duplicates)
            assertTrue(again.failed.isEmpty())
            resolver.delete(first, null, null)
            assertEquals(listOf(first), library.import(listOf(first)).failed)
        } finally {
            created.forEach { resolver.delete(it, null, null) }
            library.scan().filter { it.id !in oldIds }.forEach(library::remove)
        }
    }

    @Test fun sameIdsInCachedCatalogsRemainIndependent() {
        val a = "cache-${UUID.randomUUID()}@https://a"
        val b = "cache-${UUID.randomUUID()}@https://b"
        try {
            CatalogCache(context, a).write("getAlbum", buildJsonObject { put("title", "A") })
            CatalogCache(context, b).write("getAlbum", buildJsonObject { put("title", "B") })
            assertEquals("A", CatalogCache(context, a).read("getAlbum")?.get("title")?.jsonPrimitive?.content)
            assertEquals("B", CatalogCache(context, b).read("getAlbum")?.get("title")?.jsonPrimitive?.content)
        } finally {
            File(context.filesDir, "catalog/${accountHash(a)}").deleteRecursively()
            File(context.filesDir, "catalog/${accountHash(b)}").deleteRecursively()
        }
    }

    @Test fun restoredQueueKeepsDuplicateEntryAndSubmittedSession() {
        val snapshots = QueueSnapshots(context)
        val songs = listOf(Song("same", "First"), Song("other", "Other"), Song("same", "Third"))
        val source = app.nocturne.core.CollectionTrack("playlist", "p", "Mix", 1)
        val queue = PlaybackQueue(songs, 2, false, listOf(null, null, source))
        val session = ListeningSession("a", "same", "play", 1000, true)
        snapshots.save(QueueSnapshots.Snapshot("a", queue.natural.map { it.song }, "same", false, PlaybackQueue.Repeat.off, 151000, 1000, true, session, queue.snapshot()))
        val restored = requireNotNull(QueueSnapshots(context).load())
        val restoredQueue = PlaybackQueue.restore(requireNotNull(restored.queueState))
        assertEquals(2, restoredQueue.position)
        assertEquals("Third", restoredQueue.current?.song?.title)
        assertEquals(source, restoredQueue.current?.source)
        assertEquals(2, restoredQueue.current?.source?.row(songs, "same"))
        assertEquals(session, restored.listening)
        assertNull(restored.listening?.claim("a", 300.0, 151.0))
        snapshots.clear()
    }
}
