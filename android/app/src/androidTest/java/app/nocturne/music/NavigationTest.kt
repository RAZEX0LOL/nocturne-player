package app.nocturne.music

import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.platform.app.InstrumentationRegistry
import android.graphics.Bitmap
import java.io.File
import androidx.lifecycle.ViewModelProvider
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class NavigationTest {
    @get:Rule(order = 0) val notifications = object : org.junit.rules.ExternalResource() {
        override fun before() {
            if (android.os.Build.VERSION.SDK_INT >= 33) {
                val instrumentation = InstrumentationRegistry.getInstrumentation()
                instrumentation.uiAutomation.executeShellCommand("pm grant ${instrumentation.targetContext.packageName} android.permission.POST_NOTIFICATIONS").use { descriptor ->
                    java.io.FileInputStream(descriptor.fileDescriptor).use { it.readBytes() }
                }
            }
        }
    }
    @get:Rule(order = 1) val compose = createAndroidComposeRule<MainActivity>()

    private fun saveListeningScreenshot(name: String) {
        compose.waitForIdle()
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val file = File(instrumentation.targetContext.getExternalFilesDir(null), "listening-$name.png")
        file.outputStream().use { instrumentation.uiAutomation.takeScreenshot().compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    @Test fun listeningRoomReturnsToDuplicateAfterQueueMove() {
        val model = compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java] }
        val host = InstrumentationRegistry.getArguments().getString("mockServer", "http://10.0.2.2:4533")
        val route = "listening-" + java.util.UUID.randomUUID()
        compose.runOnIdle { model.connect("$host/$route", "test", "demo") {} }
        compose.waitUntil(120_000) { model.client?.credentials?.server?.toString()?.contains(route) == true && model.libraryCheckedAt != null && !model.loading }
        val api = model.client!!
        val ids = listOf("t0", "t1", "t0", "t2")
        val playlist = runBlocking {
            val name = "Late Night " + route.takeLast(5)
            api.createPlaylist(name, ids)
            api.playlists().single { it.name == name }
        }
        compose.runOnIdle { model.openPlaylist(playlist) }
        compose.waitUntil(10_000) { model.detail?.songs?.size == 4 }
        compose.onNodeWithText(tr("Слушать")).performScrollTo().performClick()
        compose.waitUntil(15_000) { model.playback.playing && model.playback.position > 0 }
        compose.runOnIdle { assertEquals(ids, model.playback.queue.map { it.id }); model.toggle() }
        compose.onNodeWithTag("tab_2").performClick()
        compose.onNodeWithTag("mini_player").performClick()
        compose.onNodeWithTag("art_cover").performClick().assertIsSelected()
        compose.onNodeWithTag("art_record").performClick().assertIsSelected()
        compose.onNodeWithContentDescription(tr("Позиция воспроизведения"))
            .performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.SetProgress) { set -> set(5000f) }
        compose.waitUntil(10_000) { model.playback.position in 4500..6000 }
        compose.onNodeWithContentDescription(tr("Очередь")).performClick()
        val inspector = compose.activity.resources.configuration.run { screenWidthDp >= 900 && screenWidthDp > screenHeightDp }
        InstrumentationRegistry.getArguments().getString("layout")?.let { assertEquals(it == "tablet", inspector) }
        compose.onNodeWithTag(if (inspector) "queue_inspector" else "queue_sheet").assertIsDisplayed()
        compose.onNodeWithTag("queue_options_1").performClick()
        compose.onNodeWithText(tr("Ниже")).performClick()
        compose.waitUntil(10_000) { model.playback.queue.map { it.id } == listOf("t0", "t0", "t1", "t2") }
        saveListeningScreenshot(if (inspector) "tablet-queue" else "phone-queue")
        compose.onNodeWithTag("queue_song_1").performClick()
        compose.waitUntil(15_000) { model.playback.source?.occurrence == 1 }
        compose.onNodeWithTag("close_queue").performClick()
        compose.onNodeWithTag("player_source").performScrollTo().performClick()
        compose.waitUntil(10_000) { model.focusOnSource == null && model.detail?.id == playlist.id && model.detail?.loading == false }
        compose.onNodeWithTag("song_entry_2").assertIsDisplayed()
        compose.onNode(hasTestTag("song_entry_2") and hasContentDescription(tr("Текущий трек"))).assertExists()
        saveListeningScreenshot(if (inspector) "tablet-source" else "phone-source")
    }

    @Test fun libraryRefreshReportsLastSuccessfulSingleAlbumCheck() {
        val model = compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java] }
        val host = InstrumentationRegistry.getArguments().getString("mockServer", "http://10.0.2.2:4533")
        val route = "catalog-" + java.util.UUID.randomUUID()
        fun command(action: String) {
            val connection = java.net.URL("$host/__test/$action/$route").openConnection() as java.net.HttpURLConnection
            try { connection.requestMethod = "POST"; assertEquals(200, connection.responseCode) } finally { connection.disconnect() }
        }
        compose.runOnIdle { model.connect("$host/$route", "test", "demo") {} }
        compose.waitUntil(120_000) { model.client?.credentials?.server?.toString()?.contains(route) == true && model.libraryCheckedAt != null && !model.loading }
        val checked = model.libraryCheckedAt!!
        val initial = model.recentSongs.map { it.id }
        assertEquals(3, initial.size)
        command("album-offline")
        compose.runOnIdle { model.refresh() }
        compose.waitUntil(30_000) { model.refreshFailed && !model.loading }
        assertEquals(checked, model.libraryCheckedAt)
        assertEquals(initial, model.recentSongs.map { it.id })
        compose.onNodeWithTag("library_status").assertExists()
        command("online")
        command("append-album-track")
        compose.runOnIdle { model.refresh() }
        compose.waitUntil(30_000) { !model.refreshFailed && !model.loading && (model.libraryCheckedAt ?: 0) > checked }
        assertTrue(model.recentSongs.any { it.id == "s9" })
    }

    @Test fun playlistListenKeepsOrderAndShuffleIsExplicit() {
        val model = compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java].also { it.showConnect() } }
        fun waitText(value: String) {
            compose.waitUntil(15_000) { compose.onAllNodesWithText(value).fetchSemanticsNodes(atLeastOneRootRequired = false).isNotEmpty() }
        }
        waitText(tr("Подключиться"))
        compose.onNodeWithText(tr("Адрес сервера")).performTextInput("http://10.0.2.2:4533/android-playlist-order")
        compose.onNodeWithText(tr("Логин")).performTextInput("test")
        compose.onNodeWithText(tr("Пароль Navidrome")).performTextInput("demo")
        compose.onNodeWithText(tr("Подключиться")).performClick()
        waitText(tr("Недавно добавлено"))
        val name = "Android ordered playlist " + java.util.UUID.randomUUID().toString().take(8)
        val ids = listOf("t2", "t0", "t1")
        runBlocking { model.client!!.createPlaylist(name, ids) }
        compose.waitUntil(15_000) { !model.loading }
        compose.runOnIdle { model.refresh() }
        compose.waitUntil(15_000) { model.playlists.any { it.name == name } }
        compose.onNodeWithTag("tab_1").performClick()
        compose.onNodeWithText(tr("Плейлисты")).performScrollTo().performClick()
        waitText(name)
        compose.onNodeWithText(name).performClick()
        waitText(tr("Слушать"))
        repeat(2) { attempt ->
            compose.onNodeWithText(tr("Слушать")).performScrollTo().performClick()
            compose.waitUntil(15_000) { model.playback.current?.id == ids.first() && !model.playback.shuffle }
            compose.runOnIdle {
                assertFalse(model.playback.shuffle)
                assertEquals(ids, model.playback.queue.map { it.id })
                if (model.playback.playing) model.toggle()
            }
            for (id in ids.drop(1)) {
                compose.onNodeWithContentDescription(tr("Следующий трек")).performClick()
                compose.waitUntil(10_000) { model.playback.current?.id == id }
            }
            if (attempt == 0) {
                compose.onNodeWithText(tr("Перемешать")).performScrollTo().performClick()
                compose.waitUntil(10_000) { model.playback.shuffle }
                compose.runOnIdle {
                    assertTrue(model.playback.shuffle)
                    assertEquals(ids.sorted(), model.playback.queue.map { it.id }.sorted())
                }
            }
        }
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val screenshot = File(instrumentation.targetContext.getExternalFilesDir(null), "playlist-order.png")
        screenshot.outputStream().use { instrumentation.uiAutomation.takeScreenshot().compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    @Test fun duplicatePlaylistPinAndArtistBack() {
        val model = compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java] }
        val base = "http://10.0.2.2:4533/pin-" + java.util.UUID.randomUUID()
        compose.runOnIdle { model.connect(base, "test", "demo") {} }
        compose.waitUntil(20_000) { model.client?.credentials?.server.toString().startsWith(base) && model.artists.isNotEmpty() }
        val api = model.client!!
        val ids = listOf("t0", "t2", "t0", "t1")
        val playlist = runBlocking {
            val name = "Pinned " + java.util.UUID.randomUUID()
            api.createPlaylist(name, ids)
            api.playlists().single { it.name == name }
        }
        compose.runOnIdle { model.openArtist(model.artists.first()) }
        compose.waitUntil(10_000) { model.detail?.albums?.isNotEmpty() == true }
        val artist = model.detail!!.title
        compose.runOnIdle { model.openAlbum(model.detail!!.albums.first()) }
        compose.waitUntil(10_000) { model.detail?.kind == "Альбом" && model.detail?.loading == false }
        compose.onNodeWithContentDescription(tr("Назад")).performClick()
        compose.runOnIdle { assertEquals(artist, model.detail?.title); model.clearDetails(); model.openPlaylist(playlist) }
        compose.waitUntil(10_000) { model.detail?.songs?.size == 4 }
        compose.onNodeWithTag("detail_list").performScrollToIndex(4)
        compose.onNodeWithTag("song_entry_2").performClick()
        compose.waitUntil(10_000) { model.playback.index == 2 && model.playback.queue.map { it.id } == ids }
        compose.runOnIdle { model.next() }
        compose.waitUntil(10_000) { model.playback.current?.id == "t1" }
        compose.runOnIdle { if (model.playback.playing) model.toggle() }
        compose.onNodeWithTag("detail_list").performScrollToIndex(0)
        compose.onNodeWithText(tr("Хранить на устройстве")).performScrollTo().performClick()
        compose.waitUntil(30_000) { model.downloaded.map { it.id }.containsAll(ids) }
        compose.onNodeWithText(tr("Готово {ready} из {total}", "ready" to 4, "total" to 4)).assertExists()
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val disk = PinnedPlaylists(context, api.credentials.account)
        assertEquals(ids, disk.read(playlist.id)?.songs?.map { it.id })
        assertNull(PinnedPlaylists(context, "another account").read(playlist.id))
        runBlocking { api.addToPlaylist(playlist.id, listOf("t1")) }
        compose.runOnIdle { model.checkPinnedPlaylists() }
        compose.waitUntil(15_000) { model.detail?.songs?.size == 5 }
        compose.runOnIdle {
            api.cacheOnly = true
            model.clearDetails()
            model.openPlaylist(playlist)
        }
        compose.waitUntil(10_000) { model.detail?.songs?.map { it.id } == ids + "t1" }
        compose.runOnIdle { model.togglePin(); api.cacheOnly = false }
        assertNull(disk.read(playlist.id))
        compose.runOnIdle { assertTrue(model.downloaded.map { it.id }.containsAll(ids)) }
    }

    @Test fun songMenuKeepsPinnedPlaylistAfterConfirmedMutation() {
        val model = compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java] }
        val route = "android-menu-" + java.util.UUID.randomUUID()
        val host = "http://10.0.2.2:4533"
        compose.runOnIdle { model.connect("$host/$route", "test", "demo") {} }
        compose.waitUntil(20_000) { model.client?.credentials?.server?.toString()?.contains(route) == true && !model.loading && model.albums.isNotEmpty() }
        val api = model.client!!
        val name = "Menu " + java.util.UUID.randomUUID()
        val playlist = runBlocking {
            api.createPlaylist(name, listOf("t1"))
            api.playlists().single { it.name == name }
        }
        compose.runOnIdle { model.refresh() }
        compose.waitUntil(15_000) { model.playlists.any { it.id == playlist.id } && !model.loading }
        compose.runOnIdle { model.openPlaylist(playlist) }
        compose.waitUntil(10_000) { model.detail?.loading == false }
        compose.onNodeWithText(tr("Хранить на устройстве")).performScrollTo().performClick()
        compose.waitUntil(20_000) { model.downloaded.any { it.id == "t1" } }
        compose.runOnIdle { model.clearDetails(); model.openAlbum(model.albums.first()) }
        compose.waitUntil(15_000) { model.detail?.songs?.size == 3 && model.detail?.loading == false }
        val disk = PinnedPlaylists(InstrumentationRegistry.getInstrumentation().targetContext, api.credentials.account)
        fun addFromRow(index: Int) {
            val row = "song_entry_$index"
            compose.onNodeWithTag("detail_list").performScrollToNode(hasTestTag(row))
            compose.onNode(hasContentDescription(tr("Действия с треком")) and hasAnyAncestor(hasTestTag(row))).performClick()
            compose.onNodeWithText(tr("Добавить в плейлист")).performClick()
            compose.onNodeWithText(name).performScrollTo().performClick()
        }
        addFromRow(0)
        val confirmed = listOf("t1", "t0")
        compose.waitUntil(25_000) { disk.read(playlist.id)?.songs?.map { it.id } == confirmed && model.downloaded.any { it.id == "t0" } }
        assertEquals(confirmed, runBlocking { api.playlistSongs(playlist.id) }.map { it.id })
        fun network(state: String) {
            val request = java.net.URL("$host/__test/$state/$route").openConnection() as java.net.HttpURLConnection
            try { request.requestMethod = "POST"; assertEquals(200, request.responseCode) } finally { request.disconnect() }
        }
        try {
            network("offline")
            addFromRow(2)
            compose.waitUntil(10_000) { model.error != null }
            compose.runOnIdle { assertNull(model.notice); assertFalse(model.downloaded.any { it.id == "t2" }) }
            assertEquals(confirmed, disk.read(playlist.id)?.songs?.map { it.id })
        } finally { network("online") }
    }

    @Test fun localSearchSurvivesRemoteFailureAndNewerQueryWins() {
        val model = compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java] }
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val title = "Needle-" + java.util.UUID.randomUUID()
        val file = File(File(context.getExternalFilesDir(null), "Music").apply { mkdirs() }, "$title.wav")
        val socket = java.net.ServerSocket(0)
        val requests = java.util.concurrent.Executors.newCachedThreadPool()
        val releaseSearch = java.util.concurrent.CountDownLatch(1)
        val searchReceived = java.util.concurrent.CountDownLatch(1)
        requests.submit {
            while (!socket.isClosed) {
                val connection = runCatching { socket.accept() }.getOrNull() ?: break
                requests.submit {
                    connection.use {
                        val input = connection.getInputStream().bufferedReader()
                        val route = input.readLine().orEmpty()
                        while (!input.readLine().isNullOrEmpty()) { }
                        val slowSearch = route.contains("/search3.view")
                        if (slowSearch) { searchReceived.countDown(); releaseSearch.await(45, java.util.concurrent.TimeUnit.SECONDS) }
                        val body = """{"subsonic-response":{"status":"ok"}}"""
                        val status = if (slowSearch) "503 Service Unavailable" else "200 OK"
                        connection.getOutputStream().write("HTTP/1.1 $status\r\nContent-Length: ${body.length}\r\nConnection: close\r\n\r\n$body".toByteArray())
                    }
                }
            }
        }
        try {
            java.net.URL("http://10.0.2.2:4533/radio").openStream().use { input -> file.outputStream().use(input::copyTo) }
            val server = "http://127.0.0.1:${socket.localPort}"
            compose.runOnIdle { model.connect(server, "test", "demo") {} }
            compose.waitUntil(15_000) { model.client?.credentials?.server.toString().startsWith(server) && model.local.any { it.title == title } }
            compose.onNodeWithTag("tab_2").performClick()
            compose.onNode(hasSetTextAction()).performTextInput(title)
            compose.waitUntil(20_000) { model.search.songs.any { it.title == title } && searchReceived.count == 0L }
            compose.runOnUiThread { assertTrue(model.searchLoading); assertEquals(title, model.search.songs.single().title) }
            releaseSearch.countDown()
            compose.waitUntil(10_000) { model.searchFailed }
            compose.onNodeWithText(tr("Нет связи с сервером")).assertExists()
            compose.runOnIdle { assertEquals(title, model.search.songs.single().title); model.search("missing"); model.search("") }
            compose.runOnIdle { assertTrue(model.search.songs.isEmpty()); assertFalse(model.searchLoading); assertFalse(model.searchFailed) }
        } finally {
            releaseSearch.countDown()
            socket.close()
            requests.shutdownNow()
            file.delete()
        }
    }

    @Test fun trackToolsWithMockServer() {
        compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java].showConnect() }
        fun waitText(value: String, timeout: Long = 15_000) {
            compose.waitUntil(timeout) { compose.onAllNodesWithText(value).fetchSemanticsNodes(atLeastOneRootRequired = false).isNotEmpty() }
        }
        waitText(tr("Подключиться"))
        compose.onNodeWithText(tr("Адрес сервера")).performTextInput("http://10.0.2.2:4533")
        compose.onNodeWithText(tr("Логин")).performTextInput("test")
        compose.onNodeWithText(tr("Пароль Navidrome")).performTextInput("demo")
        compose.onNodeWithText(tr("Подключиться")).performClick()
        waitText(tr("Недавно добавлено"))
        compose.onNodeWithTag("tab_1").performClick()
        compose.onNodeWithText(tr("Альбомы")).performClick()
        waitText("Mock Album")
        compose.onNodeWithText("Mock Album").performClick()
        waitText(tr("Слушать"))
        compose.onNodeWithTag("detail_list").performScrollToNode(hasContentDescription(tr("Порядок треков")))
        compose.onNodeWithContentDescription(tr("Порядок треков")).performClick()
        compose.onNodeWithTag("detail_list").performScrollToNode(hasTestTag("album_filter"))
        compose.onNodeWithTag("album_filter").performTextInput("трек 3")
        compose.runOnIdle {
            compose.activity.getSystemService(android.view.inputmethod.InputMethodManager::class.java)
                .hideSoftInputFromWindow(compose.activity.window.decorView.windowToken, 0)
        }
        compose.onNodeWithText(tr("Выбрать")).performScrollTo().performClick()
        compose.onNodeWithText(tr("Выбрать все")).performScrollTo().performClick()
        compose.onNodeWithText(tr("Выбрано: {n}", "n" to 1)).assertExists()
        compose.onNodeWithTag("detail_list").performScrollToNode(hasTestTag("select_song_t2"))
        compose.onNodeWithTag("select_song_t2").assertIsOn().performClick().assertIsOff()
        compose.onNodeWithText(tr("Выбрано: {n}", "n" to 0)).assertExists()
        compose.onNodeWithText(tr("Выбрать все")).performClick()
        compose.onNodeWithText(tr("Выбрано: {n}", "n" to 1)).assertExists()
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        fun screenshot(name: String) {
            compose.waitForIdle()
            instrumentation.waitForIdleSync()
            val destination = File(instrumentation.targetContext.getExternalFilesDir(null), name)
            destination.outputStream().use { instrumentation.uiAutomation.takeScreenshot().compress(Bitmap.CompressFormat.PNG, 100, it) }
            instrumentation.uiAutomation.executeShellCommand("cp ${destination.absolutePath} /sdcard/Download/nocturne-$name").use { descriptor ->
                java.io.FileInputStream(descriptor.fileDescriptor).use { it.readBytes() }
            }
        }
        screenshot("track-tools-android.png")
        compose.onNodeWithText(tr("Готово")).performScrollTo().performClick()
        compose.onNodeWithText("Тестовый трек 3").performScrollTo().performClick()
        compose.onAllNodesWithContentDescription(tr("Действия с треком")).onFirst().performClick()
        compose.onNodeWithText(tr("Информация о треке")).performClick()
        compose.onNodeWithText("WAV").assertExists()
        compose.onNodeWithText(tr("Скопировать диагностику")).performClick()
        compose.onNodeWithText(tr("Скопировано")).assertExists()
        screenshot("track-information-android.png")
        compose.onAllNodesWithText(tr("Готово")).onLast().performClick()
        compose.onAllNodesWithContentDescription(tr("Действия с треком")).onFirst().performClick()
        compose.onNodeWithText(tr("Перескачать и перезапустить")).performClick()
        waitText(tr("Загрузка обновлена"), 25_000)
        java.net.URL("http://10.0.2.2:4533/fail-next-stream?id=t2").readText()
        compose.onAllNodesWithContentDescription(tr("Действия с треком")).onFirst().performClick()
        compose.onNodeWithText(tr("Перескачать и перезапустить")).performClick()
        waitText(tr("Не удалось обновить загрузку. Старая копия сохранена."))
        compose.onNodeWithText(tr("Понятно")).performClick()
        compose.onAllNodesWithContentDescription(tr("Действия с треком")).onFirst().performClick()
        compose.onNodeWithText(tr("Информация о треке")).performClick()
        compose.onNodeWithText(tr("Скачанная копия")).assertExists()
    }

    @Test fun demoLibraryAlbumAndSearch() {
        val demo = compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java] }
        compose.runOnIdle { demo.settings.chooseLanguage(AppLanguage.ru); demo.showConnect() }
        compose.waitUntil(15_000) { compose.onAllNodesWithText(tr("Подключиться")).fetchSemanticsNodes(atLeastOneRootRequired = false).isNotEmpty() }
        compose.onNodeWithText(tr("Подключиться")).assertIsNotEnabled()
        compose.onNodeWithText(tr("Посмотреть демоверсию")).performScrollTo().performClick()
        compose.onNodeWithText(tr("Недавно добавлено")).assertIsDisplayed()
        compose.onNodeWithTag("recent_albums").assertIsDisplayed()
        compose.onNodeWithTag("featured_play").performClick()
        compose.waitUntil(15_000) { demo.playback.playing && demo.playback.position > 0 }
        compose.runOnIdle { demo.toggle() }
        saveListeningScreenshot("demo-home")
        compose.onNodeWithTag("featured_open").performClick()
        compose.onNodeWithText(tr("Слушать")).assertIsDisplayed()
        saveListeningScreenshot("demo-album")
        val audio = File(requireNotNull(demo.waveformPath(requireNotNull(demo.playback.current))))
        assertTrue(runBlocking { localWaveform(audio) }?.any { it > .05f } == true)
        compose.onNodeWithTag("mini_player").performClick()
        compose.onNodeWithTag("art_cover").performClick().assertIsSelected()
        compose.onNodeWithTag("art_record").performClick().assertIsSelected()
        compose.waitForIdle()
        saveListeningScreenshot("demo-record")
        compose.onNodeWithTag("player_source").performScrollTo().performClick()
        compose.onNodeWithTag("song_entry_0").assertIsDisplayed()
        compose.onNodeWithTag("tab_2").performClick()
        compose.onNode(hasSetTextAction()).performTextInput("Afterglow")
        compose.waitUntil(10_000) { compose.onAllNodesWithText(tr("Треки")).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText(tr("Треки")).performScrollTo().assertIsDisplayed()
        compose.onNodeWithTag("tab_0").performClick()
        compose.waitForIdle()
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val destination = File(instrumentation.targetContext.getExternalFilesDir(null), "home-android.png")
        destination.outputStream().use { stream ->
            instrumentation.uiAutomation.takeScreenshot().compress(Bitmap.CompressFormat.PNG, 100, stream)
        }
        compose.onNodeWithContentDescription(tr("Настройки")).performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("settings_downloads").performScrollTo().performClick()
        compose.onNodeWithText(tr("Готовить очередь для офлайна")).performScrollTo().assertIsDisplayed()
        val preparation = compose.onNodeWithTag("offline-preparation")
        preparation.assertIsOff().performClick().assertIsOn()
        org.junit.Assert.assertTrue(Settings(instrumentation.targetContext).prepareQueue)
        val settingsScreenshot = File(instrumentation.targetContext.getExternalFilesDir(null), "offline-settings-android.png")
        settingsScreenshot.outputStream().use { stream ->
            instrumentation.uiAutomation.takeScreenshot().compress(Bitmap.CompressFormat.PNG, 100, stream)
        }
        instrumentation.uiAutomation.executeShellCommand("cp ${settingsScreenshot.absolutePath} /sdcard/Download/nocturne-offline-settings.png").use { descriptor ->
            java.io.FileInputStream(descriptor.fileDescriptor).use { it.readBytes() }
        }
        preparation.performClick().assertIsOff()
    }
}
