package app.nocturne.core

import java.io.*
import java.nio.file.Files
import kotlin.test.*

class PlaylistPackageTest {
    private val source = generateSequence(File(System.getProperty("user.dir"))) { it.parentFile }
        .map { File(it, "shared/cases/playlist-transfer/road.nocturneplaylist") }.first(File::isFile)

    @Test fun exportsTheSameVisibleOrderAfterAnExternalDeletion() {
        val files = mapOf("a" to "a.mp3","b" to "b.wav")
        val catalog = listOf("a","b","link").associateWith { Song(it,it) }
        val visible = PlaylistPackage.visibleTracks(listOf("b","removed","a","b"),catalog)
        assertEquals(listOf("b","a","b"), PlaylistPackage.exportOrder(visible,files::get))
        assertNull(PlaylistPackage.exportOrder(visible + catalog.getValue("link"),files::get))
        assertNull(PlaylistPackage.exportOrder(PlaylistPackage.visibleTracks(listOf("removed"),catalog),files::get))
    }

    @Test fun keepsOrderRepeatsNamesAndOriginalBytes() {
        val temp = Files.createTempDirectory("playlist").toFile()
        try {
            val m = source.inputStream().use { PlaylistPackage.read(it, temp) }
            assertEquals("Дорога", m.name)
            assertEquals(listOf(1,0,1), m.order)
            val files = m.files.mapIndexed { i, member -> File(temp,i.toString()).copyTo(File(temp,member.name)) }
            val archive = ByteArrayOutputStream().also { PlaylistPackage.write(m.name, m.order.map(files::get), it) }.toByteArray()
            val out = File(temp,"import").also { it.mkdir() }
            val decoded = PlaylistPackage.read(archive.inputStream(),out)
            assertEquals(m.order.map { m.files[it].sha256 },decoded.order.map { decoded.files[it].sha256 })
            assertEquals(2,decoded.files.size)
        } finally { temp.deleteRecursively() }
    }

    @Test fun rejectsDamagedTruncatedOrExtendedArchives() {
        val temp = Files.createTempDirectory("playlist-bad").toFile()
        try {
            val bytes = source.readBytes()
            for (bad in listOf(bytes.copyOf(bytes.size-1), bytes + 0, bytes.copyOf().also { it[it.lastIndex] = (it.last() + 1).toByte() })) {
                assertFails { PlaylistPackage.read(bad.inputStream(),temp) }
            }
        } finally { temp.deleteRecursively() }
    }
}
