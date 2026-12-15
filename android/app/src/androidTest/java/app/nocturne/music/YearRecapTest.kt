package app.nocturne.music

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import androidx.activity.compose.setContent
import android.os.SystemClock
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.Lifecycle
import androidx.test.platform.app.InstrumentationRegistry
import app.nocturne.core.RecapSeasonClock
import app.nocturne.core.YearRecap
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest

class YearRecapTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val context get() = instrumentation.targetContext
    // Проверяем настоящую навигацию независимо от месяца, в котором запускается CI.
    private fun useCalendar(
        wall: () -> Instant = { Instant.parse("2026-12-15T00:00:00Z") },
        clock: RecapSeasonClock = RecapSeasonClock(SystemClock::elapsedRealtime) { Instant.parse("2026-12-15T00:00:00Z") },
    ): MusicViewModel {
        return compose.runOnIdle {
            val activity = compose.activity
            val model = ViewModelProvider(activity)[MusicViewModel::class.java]
            activity.setContent {
                NocturneTheme {
                    RecapSeasonProvider(model, clock, wall) { NocturneApp(model) {} }
                }
            }
            model
        }
    }

    private fun click(tag: String) = compose.onNodeWithTag(tag).performScrollTo().performClick()
    private fun shot(name: String) {
        compose.waitForIdle()
        val frame = compose.onNodeWithTag("recap_root").captureToImage().asAndroidBitmap()
        File(context.getExternalFilesDir(null),"recap-$name.png").outputStream().use { frame.compress(Bitmap.CompressFormat.PNG,100,it) }
    }

    @Test fun serverHistoryMonthsRankedPlaylistAndShareImage() {
        val model = useCalendar()
        compose.waitUntil(20_000) { !model.checkingFirstLaunch }
        val host = InstrumentationRegistry.getArguments().getString("mockServer", "http://10.0.2.2:4533").trimEnd('/') + "/recap-android"
        compose.runOnIdle { model.settings.chooseLanguage(AppLanguage.ru); model.connect(host,"test","demo") {} }
        compose.waitUntil(60_000) { model.client?.credentials?.server?.encodedPath?.startsWith("/recap-android") == true && !model.offline }
        compose.onNodeWithContentDescription(tr("Настройки")).performClick()
        click("settings_statistics")
        click("settings_recap_entry")
        click("recap_sync")
        compose.waitUntil(45_000) {
            compose.onAllNodesWithContentDescription("Прослушиваний: 4").fetchSemanticsNodes().isNotEmpty() &&
                compose.onAllNodes(hasTestTag("recap_sync") and isEnabled()).fetchSemanticsNodes().isNotEmpty()
        }
        compose.onAllNodesWithText("Тестовый трек 1").onLast().assertExists()
        compose.onNodeWithContentDescription("Дней с музыкой: 7").assertExists()
        shot("track")
        click("recap_page_1")
        compose.onNodeWithText("Похожий трек").assertExists()
        shot("months")
        click("recap_page_2")
        click("recap_save")
        val list = compose.runOnIdle { model.devicePlaylists.single { it.name == "Мой 2026" } }
        assertEquals(3,list.songCount)
        assertEquals(listOf("t0","s9","t2"),DeviceCollections(context).tracks(list.id))
        assertTrue(DeviceCollections(context).lists("different-account").none { it.id == list.id })
        shot("playlist")
        val start = System.currentTimeMillis()
        click("recap_share")
        val folder = File(context.cacheDir,"year-in-music")
        compose.waitUntil(15_000) { folder.listFiles()?.any { it.extension == "png" && it.lastModified() >= start && it.length() > 0 } == true }
        val file = folder.listFiles()!!.filter { it.extension == "png" }.maxBy { it.lastModified() }
        val image = BitmapFactory.decodeFile(file.path)
        assertEquals(1080,image.width); assertEquals(1920,image.height); image.recycle()
        file.copyTo(File(context.getExternalFilesDir(null),"recap-share.png"),overwrite=true)
    }

    @Test fun recapPosterIncludesTheDisplayedAlbumArtwork() {
        val model = useCalendar()
        compose.waitUntil(20_000) { !model.checkingFirstLaunch }
        val host = InstrumentationRegistry.getArguments().getString("mockServer", "http://10.0.2.2:4533").trimEnd('/') + "/recap-art"
        compose.runOnIdle { model.settings.chooseLanguage(AppLanguage.ru); model.connect(host, "test", "demo") {} }
        compose.waitUntil(45_000) { model.client?.credentials?.server?.encodedPath?.endsWith("recap-art") == true && !model.offline }
        click("recap_entry")
        click("recap_sync")
        val artwork = compose.onNodeWithTag("recap_album_art", useUnmergedTree = true)
        compose.waitUntil(45_000) { compose.onAllNodesWithTag("recap_album_art", useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithTag("recap_chapters").performScrollTo()
        shot("gallery-track")
        val tile = artwork.performScrollTo().captureToImage().asAndroidBitmap().copy(Bitmap.Config.ARGB_8888, false)
        click("recap_page_1")
        shot("gallery-months")
        click("recap_page_2")
        shot("gallery-playlist")
        val started = System.currentTimeMillis()
        click("recap_share")
        val folder = File(context.cacheDir, "year-in-music")
        fun exported() = folder.listFiles().orEmpty().filter { it.extension == "png" && it.lastModified() >= started }.maxByOrNull { it.lastModified() }
        compose.waitUntil(15_000) { exported() != null }
        val file = requireNotNull(exported())
        val poster = BitmapFactory.decodeFile(file.path)
        try {
            assertEquals(1080, poster.width)
            assertEquals(1920, poster.height)
            // Сравниваем центральные пиксели обложки из настоящего Compose UI с теми же точками в PNG.
            for (relative in listOf(.25f, .5f, .75f)) {
                val shown = tile.getPixel((tile.width * relative).toInt(), (tile.height * .5f).toInt())
                val shared = poster.getPixel(70 + (264 * relative).toInt(), 838)
                for (offset in listOf(0, 8, 16)) {
                    assertTrue(kotlin.math.abs(((shown shr offset) and 255) - ((shared shr offset) and 255)) < 45)
                }
            }
        } finally { tile.recycle(); poster.recycle() }
        file.copyTo(File(context.getExternalFilesDir(null), "recap-gallery-share.png"), overwrite = true)
    }

    @Test fun posterShowsBothArtistCountAndMeasuredTimeAndPreservesArtistNames() {
        val language = appLanguage
        val date = LocalDate.of(2026, 12, 12)
        val song = app.nocturne.core.Song("recap-test", "Test single", "Настройки")
        val report = YearRecap(2026, emptyList(), emptyList(), 42, 18, 123 * 60_000L, date, date, song.artist, 3)
        val bitmap = Bitmap.createBitmap(1080, 1920, Bitmap.Config.ARGB_8888)
        try {
            compose.runOnIdle { appLanguage = AppLanguage.en }
            assertEquals("Unknown artist", recapArtistName("Неизвестный исполнитель"))
            assertEquals("Настройки", recapArtistName(song.artist))
            drawRecapPoster(context, Canvas(bitmap), report, song, null, false)
            // Проверяем цифры и подписи в обеих нижних ячейках. Линии-разделители лежат за пределами выборки.
            fun containsText(left: Int, top: Int, width: Int, height: Int): Boolean =
                (top until top + height step 2).any { y ->
                    (left until left + width step 2).any { x -> android.graphics.Color.red(bitmap.getPixel(x, y)) > 130 }
                }
            for (x in listOf(70, 544)) {
                assertTrue("Missing metric value at x=$x", containsText(x, 1617, 420, 68))
                assertTrue("Missing metric label at x=$x", containsText(x, 1688, 420, 50))
            }
            val namePixels = IntArray(944 * 140)
            bitmap.getPixels(namePixels, 0, 944, 70, 1190, 944, 140)
            drawRecapPoster(context, Canvas(bitmap), report, song.copy(artist = "Settings"), null, false)
            val englishNamePixels = IntArray(namePixels.size)
            bitmap.getPixels(englishNamePixels, 0, 944, 70, 1190, 944, 140)
            assertFalse("Two different artists must keep distinct names on the PNG", namePixels.contentEquals(englishNamePixels))
        } finally {
            bitmap.recycle()
            compose.runOnIdle { appLanguage = language }
        }
    }

    @Test fun exportActionsWaitForFullYearEvenOnTheImportClickFrame() {
        val model = useCalendar()
        compose.waitUntil(20_000) { !model.checkingFirstLaunch }
        val server = MockWebServer()
        val arrived = CountDownLatch(1)
        val deliver = CountDownLatch(1)
        val zone = ZoneId.systemDefault()
        val year = 2026
        val time = LocalDate.of(year, 1, 2).atStartOfDay(zone).toEpochSecond()
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val url = requireNotNull(request.requestUrl)
                val response = when {
                    url.encodedPath.endsWith("/auth/login") -> """{"token":"test-recap"}"""
                    url.encodedPath.endsWith("/api/scrobble") && url.queryParameter("_start") == "0" -> {
                        arrived.countDown()
                        if (!deliver.await(20,TimeUnit.SECONDS)) return MockResponse().setResponseCode(503)
                        """[{"id":7,"mediaFileId":"remote-recap","submissionTime":$time}]"""
                    }
                    url.encodedPath.endsWith("/api/scrobble") -> "[]"
                    else -> {
                        val song = if (url.encodedPath.contains("/getSong")) ""","song":{"id":"remote-recap","title":"Remote recap","artist":"Remote artist"}""" else ""
                        """{"subsonic-response":{"status":"ok","version":"1.16.1","type":"navidrome"$song}}"""
                    }
                }
                return MockResponse().setHeader("Content-Type","application/json").setBody(response)
            }
        }
        try {
            server.start()
            val address = "http://127.0.0.1:${server.port}"
            compose.runOnIdle { model.connect(address,"test","demo") {} }
            compose.waitUntil(35_000) { model.client?.credentials?.server?.port == server.port && !model.offline }
            val account = requireNotNull(model.recapOwner)
            val journal = RecapJournal.get(context)
            val local = app.nocturne.core.Song("device-recap","Recorded here","Device artist", duration = 60.0)
            journal.add(account,local,(time - 60) * 1000,45_000,60_000)
            runBlocking { journal.listens(account,year,zone) }
            compose.onNodeWithContentDescription(tr("Настройки")).performClick()
            click("settings_statistics")
            click("settings_recap_entry")
            compose.waitUntil(15_000) { compose.onAllNodesWithText(local.title).fetchSemanticsNodes().isNotEmpty() }
            click("recap_page_2")
            val save = compose.onNodeWithTag("recap_save")
            val share = compose.onNodeWithTag("recap_share")
            save.assertIsEnabled(); share.assertIsEnabled()
            val syncNow = compose.onNodeWithTag("recap_sync").fetchSemanticsNode().config[SemanticsActions.OnClick].action!!
            val saveNow = save.fetchSemanticsNode().config[SemanticsActions.OnClick].action!!
            val shareNow = share.fetchSemanticsNode().config[SemanticsActions.OnClick].action!!
            val folder = File(context.cacheDir,"year-in-music")
            val before = folder.listFiles().orEmpty().toSet()
            compose.runOnIdle { syncNow(); saveNow(); shareNow() }
            save.assertIsNotEnabled(); share.assertIsNotEnabled()
            compose.waitUntil(15_000) { arrived.count == 0L }
            val id = "local:playlist:recap-$year-$account"
            assertTrue(DeviceCollections(context).tracks(id).isEmpty())
            assertEquals(before,folder.listFiles().orEmpty().toSet())
            deliver.countDown()
            compose.waitUntil(20_000) { compose.onAllNodes(hasTestTag("recap_save") and isEnabled()).fetchSemanticsNodes().isNotEmpty() }
            share.assertIsEnabled(); click("recap_save")
            assertEquals(listOf("remote-recap",local.id),DeviceCollections(context).tracks(id))
            DeviceCollections(context).remove(id)
        } finally {
            deliver.countDown()
            compose.runOnIdle { model.useOnDevice() }
            server.shutdown()
        }
    }

    @Test fun bothEntriesRequireNetworkTimeAndCloseAtUtcNewYear() {
        val wall = AtomicReference(Instant.parse("2026-11-30T00:00:00Z"))
        val verified = AtomicReference(wall.get())
        val elapsed = AtomicLong(100)
        val requests = AtomicInteger()
        val online = java.util.concurrent.atomic.AtomicBoolean(true)
        val clock = RecapSeasonClock(elapsed::get) {
            requests.incrementAndGet()
            if (!online.get()) throw java.io.IOException()
            verified.get()
        }
        val model = useCalendar(wall::get, clock)
        compose.waitUntil(20_000) { !model.checkingFirstLaunch }
        compose.runOnIdle { model.useOnDevice() }
        compose.waitUntil(20_000) { compose.onAllNodesWithTag("device_overview").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithTag("recap_entry").assertDoesNotExist()
        compose.onNodeWithContentDescription(tr("Настройки")).performClick()
        compose.onNodeWithTag("settings_statistics").assertDoesNotExist()
        fun resumeWithWall(value: String) {
            compose.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
            wall.set(Instant.parse(value))
            compose.activityRule.scenario.moveToState(Lifecycle.State.RESUMED)
        }
        resumeWithWall("2026-12-31T23:59:00Z")
        click("settings_statistics")
        assertEquals(0, requests.get())
        click("settings_recap_entry")
        compose.onNodeWithText(tr("Итоги доступны с 1 по 31 декабря по UTC.")).assertExists()
        compose.onNodeWithTag("recap_root").assertDoesNotExist()
        compose.onNodeWithText(tr("Закрыть")).performClick()
        compose.onNodeWithText(tr("Готово")).performClick()
        compose.onNodeWithTag("recap_entry").assertDoesNotExist()
        elapsed.addAndGet(86_400_000)
        resumeWithWall("2026-12-31T23:59:00Z")
        verified.set(Instant.parse("2026-12-31T23:59:00Z"))
        online.set(false)
        click("recap_entry")
        compose.onNodeWithText(tr("Повторить")).assertExists()
        compose.onNodeWithTag("recap_root").assertDoesNotExist()
        online.set(true)
        compose.onNodeWithText(tr("Повторить")).performClick()
        compose.onNodeWithTag("recap_root").assertExists()
        compose.onNodeWithContentDescription(tr("Назад")).performClick()
        online.set(false)
        resumeWithWall("2032-04-04T00:00:00Z")
        compose.onNodeWithContentDescription(tr("Настройки")).performClick()
        click("settings_statistics")
        click("settings_recap_entry")
        compose.onNodeWithTag("recap_root").assertExists()
        compose.onNode(hasText("2026") and hasAnyAncestor(hasTestTag("recap_root"))).assertExists()
        assertEquals(3, requests.get())
        elapsed.addAndGet(60_000)
        resumeWithWall("2027-01-01T00:00:00Z")
        compose.onNodeWithTag("recap_root").assertDoesNotExist()
        compose.onNodeWithTag("settings_statistics").assertDoesNotExist()
        compose.onNodeWithTag("settings_recap_entry").assertDoesNotExist()
        compose.onNodeWithTag("settings_connection").assertExists()
        assertEquals(3, requests.get())
    }

    @Test fun listensOnDeviceWhileActivityIsBackgrounded() {
        val model = compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java] }
        val folder = File(context.getExternalFilesDir(null),"Music/Recap-"+UUID.randomUUID()).apply { mkdirs() }
        val file = File(folder,"Device recap.wav")
        val samples = 32 * 8000
        val wav = ByteBuffer.allocate(44 + samples*2).order(ByteOrder.LITTLE_ENDIAN).apply {
            put("RIFF".toByteArray()); putInt(36 + samples*2); put("WAVEfmt ".toByteArray()); putInt(16)
            putShort(1); putShort(1); putInt(8000); putInt(16000); putShort(2); putShort(16)
            put("data".toByteArray()); putInt(samples*2)
            repeat(samples) { putShort(if (it % 32 < 16) 100 else -100) }
        }
        var testSongId: String? = null
        try {
            file.writeBytes(wav.array())
            compose.runOnIdle { model.useOnDevice(); model.rescan() }
            compose.waitUntil(20_000) { model.local.any { it.album == folder.name && it.title == "Device recap" } }
            val song = model.local.first { it.album == folder.name && it.title == "Device recap" }
            testSongId = song.id
            compose.runOnIdle { model.play(listOf(song)) }
            compose.waitUntil(10_000) { model.playback.playing }
            if (android.os.Build.VERSION.SDK_INT >= 33) instrumentation.uiAutomation.grantRuntimePermission(context.packageName,android.Manifest.permission.POST_NOTIFICATIONS)
            compose.activityRule.scenario.moveToState(androidx.lifecycle.Lifecycle.State.CREATED)
            val zone = ZoneId.systemDefault()
            val until = System.currentTimeMillis() + 55_000
            var measured = 0L
            while (System.currentTimeMillis() < until) {
                val rows = runBlocking { RecapJournal.get(context).listens(null,LocalDate.now().year,zone) }
                measured = rows.filter { it.song.id == song.id && it.owner == YearRecap.DEVICE && it.counted }.sumOf { it.millis }
                if (measured >= 16_000) break
                Thread.sleep(500)
            }
            assertTrue("Actual background listening ms: $measured", measured in 16_000..35_000)
        } finally {
            compose.activityRule.scenario.moveToState(androidx.lifecycle.Lifecycle.State.RESUMED)
            compose.runOnIdle { if (model.playback.playing) model.toggle() }
            compose.waitUntil(10_000) { !model.playback.playing }
            runBlocking { RecapJournal.get(context).listens(null, LocalDate.now().year, ZoneId.systemDefault()) }
            folder.deleteRecursively()
            testSongId?.let { RecapJournal.get(context).writableDatabase.delete("listens","owner=? AND songId=?",arrayOf(YearRecap.DEVICE,it)) }
        }
    }
}
