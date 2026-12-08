package app.nocturne.music

import android.accessibilityservice.AccessibilityService
import android.content.Context
import android.media.MediaRouter
import androidx.activity.compose.setContent
import androidx.compose.material3.MaterialTheme
import android.content.ComponentName
import android.graphics.Bitmap
import android.os.Build
import android.os.SystemClock
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.unit.dp
import app.nocturne.core.Song
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.style.TextAlign
import androidx.lifecycle.ViewModelProvider
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import androidx.test.platform.app.InstrumentationRegistry
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import okio.Buffer
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.ExternalResource
import java.io.File
import java.util.concurrent.TimeUnit

class PlayerActionsTest {
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val context get() = instrumentation.targetContext

    @get:Rule(order = 0) val notifications = object : ExternalResource() {
        override fun before() {
            if (Build.VERSION.SDK_INT >= 33) instrumentation.uiAutomation
                .grantRuntimePermission(context.packageName, android.Manifest.permission.POST_NOTIFICATIONS)
        }
    }
    @get:Rule(order = 1) val compose = createAndroidComposeRule<MainActivity>()

    private fun screenshot(name: String) {
        val form = InstrumentationRegistry.getArguments().getString("layout", "phone")
        File(context.getExternalFilesDir(null), "player-actions-$form-$name.png").outputStream().use {
            instrumentation.uiAutomation.takeScreenshot().compress(Bitmap.CompressFormat.PNG, 100, it)
        }
    }

    private fun dismissLyrics() {
        instrumentation.uiAutomation.performGlobalAction(AccessibilityService.GLOBAL_ACTION_BACK)
        compose.waitUntil(10_000) {
            compose.onAllNodesWithTag("lyrics_lines").fetchSemanticsNodes(atLeastOneRootRequired = false).isEmpty()
        }
    }

    private fun source(collection: Boolean = false, catalogSeconds: Int = 24): MockWebServer {
        val album = """{"id":"album","name":"Параллели","artist":"Свет внутри","coverArt":"art","songCount":2,"year":2025}"""
        val songs = listOf("Первый свет", "Между нами").mapIndexed { index, title ->
            """{"id":"t$index","title":"$title","artist":"Свет внутри","album":"Параллели","albumId":"album","coverArt":"art","duration":$catalogSeconds,"track":${index+1},"suffix":"m4a"}"""
        }.joinToString(",")
        val artists = listOf("Glass House", "North Relay", "Тихие часы")
        val moreAlbums = listOf("Стекло и дождь", "Ночная линия", "До рассвета").mapIndexed { index, title ->
            val artist = artists[index]
            """{"id":"album$index","name":"$title","artist":"$artist","coverArt":"a$index","songCount":2,"year":2024}"""
        }
        val catalog = (listOf(album) + if (collection) moreAlbums else emptyList()).joinToString(",")
        val covers = mapOf("art" to R.drawable.listening_parallels, "a0" to R.drawable.listening_glass,
            "a1" to R.drawable.listening_relay, "a2" to R.drawable.listening_hours).mapValues { (_, resource) ->
            context.resources.openRawResource(resource).use { it.readBytes() }
        }
        val audio = context.assets.open("listening/demo_0.m4a").use { it.readBytes() }
        val server = MockWebServer()
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val url = requireNotNull(request.requestUrl)
                val endpoint = url.pathSegments.last().substringBefore(".")
                if (endpoint in listOf("getCoverArt", "stream")) {
                    val image = endpoint == "getCoverArt"
                    return MockResponse().setHeader("Content-Type", if (image) "image/webp" else "audio/mp4")
                        .setBody(Buffer().write(if (image) covers[url.queryParameter("id")] ?: covers.getValue("art") else audio))
                }
                val content = when (endpoint) {
                    "getAlbumList2" -> ""","albumList2":{"album":[$catalog]}"""
                    "search3" -> ""","searchResult3":{"album":[$album],"song":[$songs]}"""
                    "getAlbum" -> ""","album":${album.dropLast(1)},"song":[$songs]}"""
                    "getLyricsBySongId" -> if (url.queryParameter("id") == "t0")
                        ""","lyricsList":{"structuredLyrics":[{"lang":"rus","synced":true,"line":[{"start":0,"value":"Первый свет за окном"},{"start":8000,"value":"Город просыпается"},{"start":16000,"value":"Слышишь этот ритм?"}]}]}"""
                        else ""","lyricsList":{"structuredLyrics":[]}"""
                    "getLyrics" -> ""","lyrics":{"value":"Тихий свет на стене\nМы слушаем город\nВ утренней тишине"}"""
                    else -> ""
                }
                return MockResponse().setHeader("Content-Type", "application/json")
                    .setBody("""{"subsonic-response":{"status":"ok","version":"1.16.1"$content}}""")
            }
        }
        server.start()
        return server
    }

    private fun lineStyle(index: Int): androidx.compose.ui.text.TextStyle {
        val result = mutableListOf<TextLayoutResult>()
        compose.onNodeWithTag("lyric_$index").performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(result) }
        return result.single().layoutInput.style
    }

    @Suppress("DEPRECATION")
    @Test fun fallbackSelectsAnActualLocalAudioRoute() {
        val router = context.getSystemService(Context.MEDIA_ROUTER_SERVICE) as MediaRouter
        val audio = MediaRouter.ROUTE_TYPE_LIVE_AUDIO
        val route = compose.runOnIdle { router.getSelectedRoute(audio) }
        var closed = false
        compose.runOnIdle {
            compose.activity.setContent { MaterialTheme { LocalOutputDialog { closed = true } } }
        }
        compose.onNodeWithText(route.name.toString()).assertIsDisplayed().performClick()
        compose.runOnIdle {
            assertTrue(closed)
            assertEquals(route, router.getSelectedRoute(audio))
        }
    }

    @Test fun artworkGesturesAndCollectionScreens() {
        source(collection = true).use { server ->
            val endpoint = server.url("/").toString()
            val model = compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java] }
            val oldLanguage = model.settings.language
            val oldSwipe = model.settings.coverSwipe
            val oldRecord = model.settings.recordArtwork
            val directory = File(context.getExternalFilesDir(null), "Music/Test Album " + java.util.UUID.randomUUID())
            val files = listOf("02 Second.m4a", "01 First.m4a").map { File(directory, it) }
            try {
                directory.mkdirs()
                files.forEach { file -> context.assets.open("listening/demo_0.m4a").use { src -> file.outputStream().use(src::copyTo) } }
                compose.runOnIdle {
                    model.settings.chooseLanguage(AppLanguage.ru)
                    model.settings.useCoverSwipe(true)
                    model.settings.chooseRecordArtwork(true)
                    model.connect(endpoint, "test", "demo") {}
                }
                compose.waitUntil(90_000) { !model.connecting && model.albums.firstOrNull()?.id == "album" && !model.loading }
                compose.onNodeWithTag("featured_artwork").performTouchInput { click(Offset(width * .15f, height * .13f)) }
                compose.waitUntil(20_000) { model.detail?.id == "album" && model.detail?.songs?.size == 2 }
                compose.onNodeWithContentDescription("Назад").performClick()
                compose.onNodeWithTag("featured_play").performClick()
                compose.waitUntil(20_000) { model.playback.playing && model.playback.position > 0 }
                compose.runOnIdle { model.toggle() }
                fun showPlayer() = compose.onNodeWithTag("mini_player").performClick()
                showPlayer()
                compose.onNodeWithTag("player_artwork").performTouchInput { swipeLeft() }
                compose.waitUntil(15_000) { model.playback.current?.id == "t1" }
                compose.runOnIdle { if (model.playback.playing) model.toggle() }
                compose.onNodeWithTag("player_artwork").performTouchInput { click() }
                compose.waitUntil(20_000) { model.detail?.id == "album" && model.detail?.songs?.size == 2 }
                showPlayer()
                compose.onNodeWithTag("art_cover").performClick()
                compose.onNodeWithTag("player_artwork").performTouchInput { click() }
                compose.waitUntil(15_000) { compose.onAllNodesWithTag("player_header").fetchSemanticsNodes().isEmpty() }
                showPlayer()
                val drag = with(compose.density) { 80.dp.toPx() }
                compose.onNodeWithTag("player_header").performTouchInput { swipe(center, Offset(center.x, center.y + drag)) }
                compose.waitUntil(15_000) { compose.onAllNodesWithTag("player_header").fetchSemanticsNodes().isEmpty() }
                assertEquals("t1", model.playback.current?.id)
                showPlayer()
                compose.runOnIdle { model.settings.useCoverSwipe(false); model.seek(0) }
                compose.waitUntil(10_000) { model.playback.position < 500L }
                compose.onNodeWithTag("player_artwork").performTouchInput { swipeRight() }
                compose.runOnIdle { assertEquals("t1", model.playback.current?.id) }
                compose.onNodeWithTag("player_artwork").performTouchInput { swipeDown() }
                compose.waitUntil(15_000) { compose.onAllNodesWithTag("player_header").fetchSemanticsNodes().isEmpty() }
                compose.onNodeWithTag("tab_1").performClick()
                compose.onNodeWithTag("library_page").assertIsDisplayed()
                compose.onNodeWithText("Параллели").assertIsDisplayed()
                screenshot("library")
                compose.onNodeWithTag("tab_2").performClick()
                compose.onNodeWithTag("catalog_search").performTextInput("Первый")
                compose.waitUntil(15_000) { model.search.songs.any { it.id == "t0" } && !model.searchLoading }
                compose.onNodeWithTag("catalog_search").performImeAction()
                compose.waitUntil(10_000) {
                    compose.runOnUiThread {
                        val insets = androidx.core.view.ViewCompat.getRootWindowInsets(compose.activity.window.decorView)
                        insets?.isVisible(androidx.core.view.WindowInsetsCompat.Type.ime()) != true
                    }
                }
                screenshot("search")
                compose.onNodeWithContentDescription("Очистить поиск").performClick()
                compose.onNodeWithContentDescription("Настройки").performClick()
                compose.onNodeWithTag("settings_page").assertIsDisplayed()
                screenshot("settings")
                compose.onNodeWithText("Готово").performClick()
                compose.runOnIdle { model.rescan() }
                compose.waitUntil(20_000) { model.local.count { it.album == directory.name } == 2 }
                compose.runOnIdle {
                    assertNull(model.albumForSong(Song("radio:test", "Radio")))
                    assertEquals("unlisted", model.albumForSong(Song("remote", "Track", albumId = "unlisted"))?.id)
                    val local = model.local.first { it.album == directory.name }
                    assertNull(model.albumForSong(local))
                    model.createDeviceAlbum(directory.name, model.local.filter { it.album == directory.name }.mapTo(mutableSetOf()) { it.id })
                    model.openAlbum(requireNotNull(model.albumForSong(local)))
                }
                compose.waitUntil(10_000) { model.detail?.songs?.size == 2 && model.detail?.title == directory.name }
                assertEquals(listOf(1, 2), model.detail!!.songs.map { it.track })
            } finally {
                DeviceCollections(context).let { store -> store.albums().filter { it.name == directory.name }.forEach { store.remove(it.id) } }
                compose.runOnIdle {
                    model.settings.chooseLanguage(oldLanguage)
                    model.settings.useCoverSwipe(oldSwipe)
                    model.settings.chooseRecordArtwork(oldRecord)
                    model.disconnect()
                }
                files.forEach { it.delete() }
                directory.delete()
                compose.runOnIdle { model.rescan() }
            }
        }
    }

    @Test fun naturalRawStreamCompletionCorrectsListDurationAndKeepsIncidentReport() {
        source(catalogSeconds = 192).use { server ->
            val endpoint = server.url("/").toString()
            val model = compose.runOnUiThread { ViewModelProvider(compose.activity)[MusicViewModel::class.java] }
            val speed = model.settings.speed
            val wifi = model.settings.wifiQuality
            val cellular = model.settings.cellularQuality
            try {
                compose.runOnUiThread {
                    model.settings.chooseWifiQuality(app.nocturne.core.StreamQuality.original)
                    model.settings.chooseCellularQuality(app.nocturne.core.StreamQuality.original)
                    model.connect(endpoint,"test","demo") {}
                }
                compose.waitUntil(90_000) { !model.connecting && model.albums.any { it.id == "album" } && !model.loading }
                val track = app.nocturne.core.Song("t0","Diagnostic",size=1234567,created="2026-01-01",suffix="m4a",duration=192.0)
                compose.runOnUiThread { model.setSpeed(2f); model.play(listOf(track)) }
                compose.waitUntil(30_000) { model.playback.playing && model.playback.position > 250 }
                compose.runOnUiThread { model.toggle() }
                compose.waitUntil(10_000) { !model.playback.playing }
                compose.onNodeWithTag("mini_player").performClick()
                compose.onNodeWithTag("player_output").performClick()
                compose.onNodeWithText(tr("Пропал звук")).performClick()
                compose.onNodeWithText(tr("Отчёт о звуке")).assertIsDisplayed()
                compose.onNodeWithText(tr("Готово")).performClick()
                compose.runOnUiThread {
                    assertTrue(model.lastSoundReport()!!.contains("events"))
                    assertFalse(model.lastSoundReport()!!.contains("Diagnostic"))
                    // Восстановление могло переподготовить поток на ненулевой позиции.
                    model.play(listOf(track))
                }
                val deadline = SystemClock.elapsedRealtime() + 45_000
                while (compose.runOnUiThread { model.displayDuration(track) == track.duration } && SystemClock.elapsedRealtime() < deadline) {
                    SystemClock.sleep(150)
                }
                assertTrue("actual="+model.displayDuration(track), model.displayDuration(track)?.let { it in 23.0..25.0 } == true)
                assertEquals(192.0, model.displayDuration(track.copy(size=1234568))!!,0.0)
            } finally {
                compose.runOnUiThread { model.setSpeed(speed); model.settings.chooseWifiQuality(wifi); model.settings.chooseCellularQuality(cellular); model.disconnect() }
            }
        }
    }

    @Test fun recoverOutputPreservesPlaybackAndPauseWithShortCatalogDuration() {
        source(catalogSeconds = 8).use { server ->
            val endpoint = server.url("/").toString()
            val model = compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java] }
            val oldSpeed = model.settings.speed
            val oldFade = model.settings.fadeSeconds
            val oldLanguage = model.settings.language
            val oldEq = model.settings.equalizerEnabled
            try {
                compose.runOnIdle {
                    model.settings.chooseLanguage(AppLanguage.ru)
                    model.settings.chooseFadeSeconds(2f)
                    model.settings.enableEqualizer(false)
                    model.setSpeed(1f)
                    model.connect(endpoint, "test", "demo") {}
                }
                compose.waitUntil(90_000) { !model.connecting && model.albums.firstOrNull()?.id == "album" && !model.loading }
                compose.onNodeWithTag("featured_play").performClick()
                compose.waitUntil(20_000) { model.playback.playing && model.playback.duration > 23_000 }
                val song = requireNotNull(model.playback.current)
                val queue = model.playback.queue
                assertEquals(8.0, song.duration!!, .001)
                compose.onNodeWithTag("mini_player").performClick()
                compose.onNode(hasContentDescription("Действия с треком") and hasAnyAncestor(hasTestTag("player_header"))).performClick()
                compose.onNodeWithText("Информация о треке").performClick()
                compose.onNodeWithTag("restore_audio").assertIsDisplayed()
                compose.runOnIdle { model.seek(9_000) }
                compose.waitUntil(12_000) { model.playback.position in 9_250..17_000 }
                val diagnostics = compose.runOnIdle { org.json.JSONObject(model.trackDiagnostics(song)) }
                assertEquals(8.0, diagnostics.getDouble("catalogDurationSeconds"), .001)
                assertTrue(diagnostics.getDouble("playerDurationSeconds") in 23.0..25.0)
                assertTrue(diagnostics.getDouble("playerVolume") > .9)
                assertTrue(diagnostics.getDouble("systemVolume") in 0.0..1.0)
                assertTrue(diagnostics.getString("outputPortTypes").isNotBlank())
                screenshot("recover-output")
                android.util.Log.i("OutputRecoveryTest", "playing past catalog duration")
                val before = model.playback.position
                compose.onNodeWithTag("restore_audio").performClick()
                compose.waitUntil(12_000) { model.playback.playing && model.playback.position > before + 2_500 }
                assertEquals(song, model.playback.current)
                assertEquals(queue, model.playback.queue)
                compose.runOnIdle { model.next() }
                android.util.Log.i("OutputRecoveryTest", "next track")
                compose.waitUntil(12_000) { model.playback.current?.id == "t1" && model.playback.playing && model.playback.position in 2_000..10_000 }
                val second = requireNotNull(model.playback.current)
                compose.runOnIdle {
                    model.toggle()
                    model.seek(11_000)
                    model.settings.enableEqualizer(true)
                }
                compose.waitUntil(8_000) { !model.playback.playing && model.playback.position in 10_900..11_100 }
                val paused = model.playback.position
                android.util.Log.i("OutputRecoveryTest", "paused recovery")
                compose.onNodeWithTag("restore_audio").performClick()
                compose.waitUntil(10_000) { compose.runOnUiThread { (model.mediaDuration(second) ?: 0) > 23_000 } }
                SystemClock.sleep(1_500)
                assertFalse(model.playback.playing)
                assertEquals(paused.toDouble(), model.playback.position.toDouble(), 100.0)
                assertEquals(queue, model.playback.queue)
                assertEquals(1, model.playback.index)
                compose.runOnIdle { model.toggle() }
                android.util.Log.i("OutputRecoveryTest", "resumed")
                compose.waitUntil(10_000) { model.playback.playing && model.playback.position > paused + 2_500 }
            } finally {
                compose.runOnIdle {
                    model.setSpeed(oldSpeed)
                    model.settings.chooseFadeSeconds(oldFade)
                    model.settings.enableEqualizer(oldEq)
                    model.settings.chooseLanguage(oldLanguage)
                    model.disconnect()
                }
            }
        }
    }

    @Test fun persistentActionsAndLyricsUseTheActivePlayer() {
        source().use { server ->
            val model = compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java] }
            val originalSpeed = model.settings.speed
            val originalScale = model.settings.lyricsScale
            val originalCenter = model.settings.lyricsCenter
            val originalLanguage = model.settings.language
            val controller = compose.runOnIdle {
                MediaController.Builder(context, SessionToken(context, ComponentName(context, PlaybackService::class.java))).buildAsync()
            }
            try {
                val mediaController = controller.get(20, TimeUnit.SECONDS)
                val endpoint = server.url("/").toString()
                compose.runOnIdle {
                    model.settings.chooseLanguage(AppLanguage.ru)
                    model.settings.chooseLyricsScale(1.2f)
                    model.settings.useLyricsCenter(true)
                    model.connect(endpoint, "test", "demo") {}
                }
                compose.waitUntil(90_000) { !model.connecting && model.albums.firstOrNull()?.id == "album" && !model.loading }
                compose.onNodeWithTag("featured_play").performClick()
                compose.waitUntil(20_000) { model.playback.playing && model.playback.position > 0 }
                compose.runOnIdle { model.toggle() }
                compose.onNodeWithTag("mini_player").performClick()
                val tools = listOf("player_lyrics","speed","player_output")
                tools.forEach { compose.onNodeWithTag(it).assertIsDisplayed() }
                compose.onNodeWithTag("player_lyrics").assertContentDescriptionEquals("Текст песни")
                compose.onNodeWithTag("speed").assertContentDescriptionContains("Скорость", substring = true)
                compose.onNodeWithTag("player_output").assertContentDescriptionEquals("Аудиовыход")
                val stage = compose.onNodeWithTag("player_stage")
                val scroll = stage.fetchSemanticsNode().config[SemanticsProperties.VerticalScrollAxisRange]
                if (compose.activity.resources.configuration.fontScale <= 1.1f) assertEquals(0f, scroll.maxValue(), 0f)
                val bottomBefore = compose.onNodeWithTag("player_tools").getUnclippedBoundsInRoot()
                stage.performTouchInput { swipeUp() }
                assertEquals(bottomBefore, compose.onNodeWithTag("player_tools").getUnclippedBoundsInRoot())
                tools.forEach { compose.onNodeWithTag(it).assertIsDisplayed() }
                compose.waitForIdle()
                screenshot("player")
                compose.onNodeWithTag("speed").performTouchInput { click() }
                compose.onNodeWithTag("speed_1.5").performScrollTo().performClick()
                compose.waitUntil(5_000) { model.settings.speed == 1.5f }
                compose.waitUntil(5_000) { compose.runOnUiThread { mediaController.playbackParameters.speed == 1.5f } }

                compose.onNodeWithTag("player_lyrics").performTouchInput { click() }
                compose.waitUntil(15_000) { model.lyrics?.synced == true }
                compose.onNodeWithTag("lyric_1").performScrollTo().performClick()
                compose.waitUntil(10_000) { model.playback.position in 7900L..8500L }
                compose.onNodeWithTag("lyric_1").assertIsSelected()
                val syncedStyle = lineStyle(1)
                assertEquals(25.2f, syncedStyle.fontSize.value, .01f)
                assertEquals(37.2f, syncedStyle.lineHeight.value, .01f)
                assertEquals(TextAlign.Center, syncedStyle.textAlign)
                screenshot("synced")
                dismissLyrics()
                compose.onNode(hasContentDescription(tr("Следующий трек")) and hasAnyAncestor(hasTestTag("player_stage"))).performScrollTo().performClick()
                compose.waitUntil(10_000) { model.playback.current?.id == "t1" && model.playback.playing }
                compose.runOnIdle { model.toggle() }
                compose.onNodeWithTag("player_lyrics").performTouchInput { click() }
                compose.waitUntil(15_000) { model.lyrics?.lines?.firstOrNull()?.value == "Тихий свет на стене" }
                compose.onNodeWithText("Мы слушаем город").assertIsDisplayed()
                val plain = lineStyle(0)
                assertEquals(syncedStyle.fontSize, plain.fontSize)
                assertEquals(syncedStyle.lineHeight, plain.lineHeight)
                assertEquals(TextAlign.Center, plain.textAlign)
                screenshot("plain")
                dismissLyrics()
                compose.onNodeWithTag("player_output").performTouchInput { click() }
                compose.onNodeWithText(tr("Выбрать устройство")).performClick()
                if (Build.VERSION.SDK_INT >= 34) {
                    val end = SystemClock.elapsedRealtime() + 12_000
                    while (instrumentation.uiAutomation.rootInActiveWindow?.packageName != "com.android.systemui" && SystemClock.elapsedRealtime() < end) {
                        SystemClock.sleep(100)
                    }
                    assertEquals("com.android.systemui", instrumentation.uiAutomation.rootInActiveWindow?.packageName)
                    screenshot("output")
                    instrumentation.uiAutomation.performGlobalAction(AccessibilityService.GLOBAL_ACTION_BACK)
                }
            } finally {
                compose.runOnIdle {
                    MediaController.releaseFuture(controller)
                    model.setSpeed(originalSpeed)
                    model.settings.chooseLyricsScale(originalScale)
                    model.settings.useLyricsCenter(originalCenter)
                    model.settings.chooseLanguage(originalLanguage)
                    model.disconnect()
                }
            }
        }
    }
}
