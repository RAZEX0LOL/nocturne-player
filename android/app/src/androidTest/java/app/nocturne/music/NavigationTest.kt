package app.nocturne.music

import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.unit.dp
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

    @Test fun tailscaleAddressHintFollowsEditsAndKeepsServerPlaybackAvailable() {
        val model = compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java] }
        compose.waitUntil(30_000) { !model.checkingFirstLaunch }
        compose.runOnIdle { model.showConnect() }
        val address = compose.onNodeWithText(tr("Адрес сервера"))
        val hint = compose.onNodeWithText(tr(TAILSCALE_HTTP_HINT), useUnmergedTree = true)
        val connect = compose.onNodeWithText(tr("Подключиться"))
        compose.onNodeWithText(tr("Логин")).performTextReplacement("test")
        compose.onNodeWithText(tr("Пароль")).performTextReplacement("demo")
        address.performTextReplacement("http://nas.tail.ts.net:4533/navidrome")
        hint.performScrollTo().assertIsDisplayed()
        saveListeningScreenshot("tailscale-address")
        connect.assertIsEnabled()
        for (fixed in listOf("https://nas.tail.ts.net/navidrome", "http://100.64.1.2:4533/navidrome", "http://nas:4533/navidrome")) {
            address.performTextReplacement(fixed)
            hint.assertDoesNotExist()
            connect.assertIsEnabled()
        }
        val server = InstrumentationRegistry.getArguments().getString("mockServer", "http://10.0.2.2:4533")
        address.performTextReplacement(server)
        connect.performScrollTo().performClick()
        compose.waitUntil(60_000) { !model.connectionFormOpen && model.client != null && model.albums.isNotEmpty() && !model.loading }
        compose.runOnIdle { assertNull(model.error); model.openAlbum(model.albums.first()) }
        compose.waitUntil(30_000) { model.detail?.songs?.isNotEmpty() == true && model.detail?.loading == false }
        compose.onNodeWithText(tr("Слушать")).performScrollTo().performClick()
        compose.waitUntil(30_000) { model.playback.playing && model.playback.position > 0 }
        compose.runOnIdle { model.toggle(); model.disconnect() }
    }

    @Test fun sourceChoiceIsRememberedAndOpeningTheServerFormIsReversible() {
        val model = compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java] }
        compose.waitUntil(30_000) { !model.checkingFirstLaunch }
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val vault = CredentialVault(context)
        if (model.client == null && !model.demo && !model.onDeviceOnly) {
            compose.onNodeWithText(tr("Начать без сервера")).assertIsDisplayed()
            compose.onNodeWithText(tr("Адрес сервера")).assertDoesNotExist()
            File(context.getExternalFilesDir(null), "listening-first-launch.png").outputStream().use { output ->
                compose.onRoot().captureToImage().asAndroidBitmap().compress(Bitmap.CompressFormat.PNG, 100, output)
            }
            compose.onNodeWithText(tr("Подключить свой сервер")).performScrollTo().performClick()
            compose.onNodeWithText(tr("Адрес сервера")).assertExists()
            compose.onNodeWithText(tr("Назад")).performClick()
            compose.onNodeWithText(tr("Начать без сервера")).performScrollTo().performClick()
            compose.runOnIdle { assertTrue(model.onDeviceOnly); assertEquals(CredentialVault.Mode.device, vault.mode()) }
        }
        val previous = model.client
        val mode = vault.mode()
        compose.onNodeWithContentDescription(tr("Настройки")).performClick()
        compose.onNodeWithTag("settings_connection").performScrollTo().performClick()
        compose.onNodeWithText(tr(if (previous == null) "Подключить свой сервер" else "Сменить сервер")).performScrollTo().performClick()
        compose.onNodeWithText(tr("Адрес сервера")).assertExists()
        compose.onNodeWithText(tr("Назад")).performClick()
        compose.runOnIdle { assertTrue(previous === model.client); assertEquals(mode, vault.mode()) }
        if (model.onDeviceOnly) {
            compose.onNodeWithText(tr("Посмотреть демоверсию")).performScrollTo().performClick()
            compose.runOnIdle { assertTrue(model.demo); assertEquals(CredentialVault.Mode.demo, vault.mode()) }
            compose.onNodeWithContentDescription(tr("Настройки")).performClick()
            compose.onNodeWithTag("settings_connection").performScrollTo().performClick()
            compose.onNode(hasText(tr("Перейти к своей музыке")) and hasAnyAncestor(hasTestTag("settings_page"))).performScrollTo().performClick()
            compose.runOnIdle { assertTrue(model.onDeviceOnly); assertEquals(CredentialVault.Mode.device, vault.mode()) }
        }
    }

    @Test fun serverSettingsKeepLocalMusicAfterDisconnect() {
        val model = compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java] }
        val host = InstrumentationRegistry.getArguments().getString("mockServer", "http://10.0.2.2:4533")
        val address = "$host/device-mode-" + java.util.UUID.randomUUID()
        val vault = CredentialVault(InstrumentationRegistry.getInstrumentation().targetContext)
        compose.runOnIdle { model.useOnDevice() }
        fun settings() {
            compose.onNodeWithContentDescription(tr("Настройки")).performClick()
            compose.onNodeWithTag("settings_connection").performScrollTo().performClick()
        }
        settings()
        compose.onNodeWithText(tr("Подключить свой сервер")).performScrollTo().performClick()
        compose.onNodeWithText(tr("Адрес сервера")).performTextReplacement(address)
        compose.onNodeWithText(tr("Логин")).performTextInput("test")
        compose.onNodeWithText(tr("Пароль")).performTextInput("demo")
        compose.onNodeWithText(tr("Подключиться")).performScrollTo().performClick()
        compose.waitUntil(45_000) { model.client != null && !model.connecting }
        val connected = model.client
        assertEquals(CredentialVault.Mode.server, vault.mode())
        settings()
        compose.onNodeWithText(tr("Сменить сервер")).performScrollTo().performClick()
        compose.onNodeWithText(tr("Назад")).performClick()
        compose.runOnIdle { assertTrue(connected === model.client) }
        compose.onNodeWithText(tr("Отключить сервер")).performScrollTo().performClick()
        compose.onNode(hasText(tr("Отключить сервер")) and !hasAnyAncestor(hasTestTag("settings_page"))).performClick()
        compose.runOnIdle { assertTrue(model.onDeviceOnly); assertEquals(CredentialVault.Mode.device, vault.mode()); assertNull(vault.load()) }
        compose.onNodeWithTag("device_overview").assertIsDisplayed()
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

    @Test fun newTracksReachOldAlbumsAndKeepTheirLastSuccessfulCheck() {
        val model = compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java] }
        val host = InstrumentationRegistry.getArguments().getString("mockServer", "http://10.0.2.2:4533")
        val route = "collection-capped-" + java.util.UUID.randomUUID()
        fun command(action: String) {
            val connection = java.net.URL("$host/__test/$action/$route").openConnection() as java.net.HttpURLConnection
            try { connection.requestMethod = "POST"; assertEquals(200, connection.responseCode) } finally { connection.disconnect() }
        }
        compose.runOnIdle { model.connect("$host/$route", "test", "demo") {} }
        compose.waitUntil(120_000) { model.recentSongs.size == 50 && model.libraryCheckedAt != null && !model.loading }
        assertEquals(40, model.albums.size)
        val initial = model.recentSongs.map { it.id }
        val checked = System.currentTimeMillis()
        command("search-offline")
        try {
            compose.runOnIdle { model.refresh(forceRecent = true) }
            compose.waitUntil(30_000) { model.catalogIsStale && !model.loading }
            assertTrue(model.lastSuccessfulCheck!! <= checked)
            assertEquals(initial, model.recentSongs.map { it.id })
            compose.onNodeWithTag("library_status").assertExists()
        } finally { command("online") }
        command("append-album-track")
        compose.runOnIdle { model.refresh(forceRecent = true) }
        compose.waitUntil(30_000) { !model.catalogIsStale && model.recentSongs.firstOrNull()?.id == "s9" }
        assertEquals(50, model.recentSongs.map { it.id }.distinct().size)
        compose.runOnIdle { model.openRecentSongs() }
        compose.waitUntil(10_000) { model.detail?.songs?.size == 50 }
        assertEquals(model.recentSongs, model.detail!!.songs)
    }

    @Test fun anotherAndroidContinuesOnSecondOccurrenceAndLegacyKeepsPosition() {
        val model = compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java] }
        val host = InstrumentationRegistry.getArguments().getString("mockServer", "http://10.0.2.2:4533")
        val ids = listOf("t0", "t1", "t0", "t2")
        for ((prefix, expected) in listOf("handoff-" to 2, "legacy-" to 0)) {
            val base = "$host/$prefix" + java.util.UUID.randomUUID()
            val sender = app.nocturne.core.NavidromeClient(app.nocturne.core.Credentials(base, "test", "demo"), queueWriter = "NocturneAndroid-" + java.util.UUID.randomUUID())
            runBlocking { sender.saveIndexedQueue(ids, 2, 4000) }
            val context = InstrumentationRegistry.getInstrumentation().targetContext
            context.getSharedPreferences("sync", android.content.Context.MODE_PRIVATE).edit()
                .putLong("queueSyncedAt.${sender.credentials.account}", System.currentTimeMillis() + 86_400_000).apply()
            compose.runOnIdle { model.connect(base, "test", "demo") {} }
            compose.waitUntil(30_000) { model.remoteQueue?.changedBy == sender.queueWriter }
            assertEquals(expected, model.remoteQueue!!.positionInQueue)
            assertTrue(model.remoteQueue!!.positionMillis == 4000L)
            if (prefix == "handoff-") {
                compose.runOnIdle { model.play(model.remoteQueue!!.songs, 1) }
                compose.waitUntil(20_000) { model.playback.playing && model.playback.position > 2_500 }
                assertEquals(sender.queueWriter, runBlocking { sender.playQueue() }?.changedBy)
            }
            compose.runOnIdle { model.acceptRemoteQueue() }
            compose.waitUntil(30_000) { model.playback.index == expected && model.playback.current?.id == "t0" && model.playback.position >= 3900 }
            compose.runOnIdle { assertEquals(ids, model.playback.queue.map { it.id }); model.next() }
            compose.waitUntil(20_000) { model.playback.current?.id == ids[expected + 1] }
        }
    }

    @Test fun localFavoriteAndPlaylistSurviveServerSignInAndStaySearchable() {
        val model = compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java] }
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val dir = File(context.getExternalFilesDir(null), "Music/Audit-" + java.util.UUID.randomUUID()).apply { mkdirs() }
        val file = File(dir, "01 - Example.m4a")
        context.assets.open("listening/demo_0.m4a").use { input -> file.outputStream().use { input.copyTo(it) } }
        try {
            compose.runOnIdle { model.useOnDevice() }
            compose.waitUntil(15_000) { model.local.any { it.album == dir.name } }
            val song = model.local.first { it.album == dir.name }
            val name = "Device playlist " + java.util.UUID.randomUUID()
            compose.runOnIdle { model.toggleStar(song); model.createPlaylist(name, listOf(song, song), true) }
            val list = model.devicePlaylists.single { it.name == name }
            val persisted = DeviceCollections(context)
            assertTrue(song.id in persisted.favoriteIds)
            assertEquals(listOf(song.id, song.id), persisted.tracks(list.id))
            val unavailable = "local:unavailable-" + java.util.UUID.randomUUID()
            persisted.save(list.id, name, listOf(song.id, unavailable, song.id))
            assertFalse(model.deviceAlbums.any { it.name == dir.name })
            compose.onNodeWithTag("tab_2").performClick()
            compose.onNodeWithTag("catalog_search").performTextInput(name)
            compose.onNodeWithTag("catalog_search").performImeAction()
            compose.onNode(hasText(name) and !hasSetTextAction()).performClick()
            compose.waitUntil(15_000) { model.detail?.songs?.size == 2 }
            compose.runOnIdle { model.removeDeviceEntries(setOf(0)) }
            assertEquals(listOf(unavailable, song.id), persisted.tracks(list.id))
            val host = InstrumentationRegistry.getArguments().getString("mockServer", "http://10.0.2.2:4533")
            compose.runOnIdle { model.connect("$host/device-collections", "test", "demo") {} }
            compose.waitUntil(30_000) { model.client != null && !model.connecting && model.local.any { it.id == song.id } }
            compose.runOnIdle {
                assertTrue(model.isStarred(song))
                assertTrue(list.id in model.allPlaylists.map { it.id })
                model.search(name)
            }
            compose.waitUntil(15_000) { !model.searchLoading && model.search.playlists.singleOrNull()?.id == list.id }
        } finally { file.delete(); dir.delete() }
    }

    @Test fun deviceOverviewFollowsTheLocalListeningSession() {
        val model = compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java] }
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val directory = File(context.getExternalFilesDir(null), "Music/Overview-" + java.util.UUID.randomUUID()).apply { mkdirs() }
        val names = listOf("Paper Lantern", "Blue Hour", "Moonrise", "After the Rain")
        val previousLanguage = model.settings.language
        try {
            compose.runOnIdle { model.settings.chooseLanguage(AppLanguage.ru); QueueSnapshots(context).clear(); model.useOnDevice() }
            compose.waitUntil(20_000) { model.deviceLibraryLoaded }
            compose.onNodeWithTag("device_overview").assertIsDisplayed()
            compose.onNodeWithText(tr("Файлы")).assertDoesNotExist()
            if (model.local.isEmpty()) {
                saveListeningScreenshot("overview-empty")
                compose.onNodeWithText(tr("Добавить музыку")).performClick()
                compose.onNodeWithText(tr("Файлы")).assertIsDisplayed()
                compose.onNodeWithText(tr("Добавить по ссылке")).assertExists()
                compose.onNodeWithTag("tab_0").performClick()
            }
            val modified = System.currentTimeMillis() + 60_000
            names.forEachIndexed { index, name ->
                val file = File(directory, "$name.m4a")
                context.assets.open("listening/demo_0.m4a").use { input -> file.outputStream().use(input::copyTo) }
                assertTrue(file.setLastModified(modified + index * 1000))
            }
            compose.runOnIdle { model.rescan() }
            compose.waitUntil(20_000) { model.local.count { it.album == directory.name } == 4 }
            compose.onNodeWithText(tr("Послушать добавленное")).assertIsDisplayed()
            compose.mainClock.advanceTimeBy(3000)
            saveListeningScreenshot("overview-ready")
            compose.onNodeWithTag("device_overview_play").performClick()
            compose.waitUntil(20_000) { model.playback.playing && model.playback.position > 250 }
            assertEquals(names.reversed(), model.playback.queue.take(4).map { it.title })
            compose.onNodeWithTag("device_overview_play").performClick()
            compose.waitUntil(10_000) { !model.playback.playing }
            val overview = hasAnyAncestor(hasTestTag("device_overview"))
            compose.onNode(hasText(names[2]) and overview).assertIsDisplayed()
            compose.onNode(hasText(names[1]) and overview).assertIsDisplayed()
            compose.onNode(hasText(names[0]) and overview).assertDoesNotExist()
            saveListeningScreenshot("overview-resume")
            compose.onNode(hasText(names[1]) and overview).performClick()
            compose.waitUntil(10_000) { model.playback.current?.title == names[1] && model.playback.playing }
            compose.runOnUiThread { model.toggle() }
            compose.waitUntil(10_000) { !model.playback.playing }
            compose.onNodeWithTag("device_overview_queue").performClick()
            compose.onNodeWithTag("queue_song_3").performScrollTo().assertIsDisplayed()
        } finally {
            compose.runOnIdle {
                if (model.playback.playing) model.toggle()
                model.settings.chooseLanguage(previousLanguage)
            }
            directory.deleteRecursively()
            compose.runOnIdle { model.rescan() }
        }
    }

    @Test fun manualAlbumsKeepChosenTracksInOrderAcrossImports() {
        val model = compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java] }
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val token = java.util.UUID.randomUUID().toString().take(7)
        val albumName = "Album $token"
        val otherAlbum = "All $token"
        val directory = File(context.getExternalFilesDir(null), "Music/Folder-$token").apply { mkdirs() }
        val names = listOf("First $token", "Second $token", "Third $token")
        fun write(name: String) {
            context.assets.open("listening/demo_0.m4a").use { input -> File(directory, "$name.m4a").outputStream().use(input::copyTo) }
        }
        val store = DeviceCollections(context)
        try {
            names.forEach(::write)
            compose.runOnIdle { model.useOnDevice(); model.rescan() }
            compose.waitUntil(20_000) { model.local.count { it.album == directory.name } == 3 }
            val songs = model.local.filter { it.album == directory.name }
            compose.runOnIdle {
                assertFalse(model.deviceAlbums.any { it.name == directory.name })
                assertNull(model.albumForSong(songs.first()))
            }
            compose.onNodeWithTag("tab_1").performClick()
            compose.onNodeWithText(tr("Альбомы")).performScrollTo().performClick()
            compose.onNodeWithText(tr("Создать альбом")).performClick()
            compose.onNode(hasSetTextAction()).performTextInput(albumName)
            compose.onNode(hasSetTextAction()).performImeAction()
            compose.onNodeWithText(tr("Выбрать все")).performClick()
            compose.onNodeWithText(tr("Выбрано: {n}", "n" to model.local.size)).assertExists()
            compose.onNodeWithText(tr("Снять выбор")).performClick()
            compose.onNodeWithText(tr("Создать")).assertIsNotEnabled()
            val chosen = listOf(songs[0], songs[2])
            for (song in chosen.reversed()) compose.onNodeWithText(song.title).performScrollTo().performClick()
            compose.onNodeWithText(tr("Создать")).performClick()
            val created = model.deviceAlbums.single { it.name == albumName }
            assertEquals(chosen.map { it.id }, DeviceCollections(context).albums().single { it.id == created.id }.tracks)
            compose.runOnIdle { model.createDeviceAlbum(otherAlbum, model.local.mapTo(mutableSetOf()) { it.id }) }
            val all = model.deviceAlbums.single { it.name == otherAlbum }
            assertTrue(chosen.first().id in store.tracks(all.id))
            write("Later $token")
            compose.runOnIdle { model.rescan() }
            compose.waitUntil(15_000) { model.local.count { it.album == directory.name } == 4 }
            assertFalse(model.local.first { it.title == "Later $token" }.id in store.tracks(all.id))
            compose.onNodeWithText(albumName).performClick()
            compose.waitUntil(10_000) { model.detail?.songs?.size == 2 }
            compose.onNodeWithText(tr("Слушать")).performScrollTo().performClick()
            compose.waitUntil(12_000) { model.playback.current?.id == chosen.first().id }
            compose.runOnIdle {
                assertFalse(model.playback.shuffle)
                assertEquals(chosen.map { it.id }, model.playback.queue.map { it.id })
                assertEquals(created.id, model.albumForSong(chosen.first())?.id)
            }
            compose.onNodeWithText(tr("Удалить альбом")).performScrollTo().performClick()
            compose.onNodeWithText(tr("Удалить")).performClick()
            assertFalse(store.albums().any { it.id == created.id })
            assertTrue(model.local.map { it.id }.containsAll(chosen.map { it.id }))
            assertTrue(store.tracks(all.id).containsAll(chosen.map { it.id }))
        } finally {
            store.albums().filter { it.name == albumName || it.name == otherAlbum }.forEach { store.remove(it.id) }
            directory.deleteRecursively()
        }
    }

    @Test fun shortSearchPagesUseActualOffsetsAndStopOnRepeatedIds() {
        okhttp3.mockwebserver.MockWebServer().use { server ->
            val offsets = java.util.concurrent.CopyOnWriteArrayList<Int>()
            server.dispatcher = object : okhttp3.mockwebserver.Dispatcher() {
                override fun dispatch(request: okhttp3.mockwebserver.RecordedRequest): okhttp3.mockwebserver.MockResponse {
                    val url = request.requestUrl!!
                    val payload = when (url.pathSegments.last().removeSuffix(".view")) {
                        "getAlbumList2" -> ""","albumList2":{"album":[]}"""
                        "search3" -> {
                            val ids = if (url.queryParameter("query") == "CappedSearch") {
                                val offset = url.queryParameter("songOffset")?.toInt() ?: 0
                                offsets += offset
                                if (offset == 0) listOf("a", "b") else listOf("c")
                            } else emptyList()
                            val rows = ids.joinToString { """{"id":"$it","title":"CappedSearch $it"}""" }
                            ""","searchResult3":{"song":[$rows]}"""
                        }
                        else -> ""
                    }
                    return okhttp3.mockwebserver.MockResponse().setBody("""{"subsonic-response":{"status":"ok"$payload}}""")
                }
            }
            val model = compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java] }
            val base = server.url("/").toString().trimEnd('/')
            compose.runOnIdle { model.connect(base, "test", "demo") {} }
            compose.waitUntil(20_000) { model.client?.credentials?.server?.toString()?.trimEnd('/') == base && !model.connecting }
            compose.onNodeWithTag("tab_2").performClick()
            compose.onNodeWithTag("catalog_search").performTextInput("CappedSearch")
            compose.onNodeWithTag("catalog_search").performImeAction()
            compose.waitUntil(15_000) { model.moreSearchResults && !model.searchLoading }
            compose.onNodeWithText(tr("Загрузить ещё")).performScrollTo().performClick()
            compose.waitUntil(15_000) { model.search.songs.size == 3 && !model.searchLoading }
            compose.onNodeWithText(tr("Загрузить ещё")).performScrollTo().performClick()
            compose.waitUntil(15_000) { !model.moreSearchResults && !model.searchLoading }
            assertEquals(listOf(0, 2, 3), offsets.toList())
            assertEquals(listOf("a", "b", "c"), model.search.songs.map { it.id })
        }
    }

    @Test fun playerToolsAnnounceModesAndTabletKeepsQueueOnRotation() {
        val model = compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java] }
        compose.runOnIdle { model.useDemo() }
        compose.waitUntil(20_000) { model.demoReady && model.albums.isNotEmpty() }
        val songs = app.nocturne.core.DemoLibrary.songs(model.albums.first())
        compose.runOnIdle { model.play(songs) }
        compose.waitUntil(20_000) { model.playback.playing }
        compose.onNodeWithTag("mini_player").performClick()
        val buttons = listOf("Перемешивать", "Предыдущий трек", "Пауза", "Следующий трек", "Режим повтора").map {
            compose.onNode(hasContentDescription(tr(it)) and hasAnyAncestor(hasTestTag("player_transport")))
        }
        val bounds = buttons.map { it.assertIsDisplayed().fetchSemanticsNode().touchBoundsInRoot }
        val minimumTarget = with(compose.density) { 48.dp.toPx() } - 1f
        bounds.forEach {
            assertTrue(it.width >= minimumTarget && it.height >= minimumTarget)
            assertEquals(bounds.first().center.y, it.center.y, 1f)
        }
        assertTrue(bounds.zipWithNext().all { (left, right) -> left.right <= right.left })
        fun assertMode(button: SemanticsNodeInteraction, status: String) {
            button.assert(SemanticsMatcher.expectValue(androidx.compose.ui.semantics.SemanticsProperties.StateDescription, tr(status)))
        }
        val shuffle = buttons.first()
        val repeat = buttons.last()
        assertMode(shuffle, "Выключено")
        shuffle.performClick()
        assertMode(shuffle, "Включено")
        assertMode(repeat, "Выключено")
        repeat.performClick()
        assertMode(repeat, "Вся очередь")
        repeat.performClick()
        assertMode(repeat, "Один трек")
        saveListeningScreenshot("transport")
        repeat.performClick()
        assertMode(repeat, "Выключено")
        shuffle.performClick()
        assertMode(shuffle, "Выключено")
        compose.runOnIdle {
            assertEquals(songs.map { it.id }, model.playback.queue.map { it.id })
            assertEquals(songs.first().id, model.playback.current?.id)
        }
        compose.onNodeWithContentDescription(tr("Действия с треком")).performClick()
        compose.onNodeWithText(tr("Восстановить звук")).performClick()
        compose.runOnIdle { model.toggle() }
        compose.waitUntil(10_000) { !model.playback.playing }
        val layout = InstrumentationRegistry.getArguments().getString("layout")
        if (layout == "tablet") {
            val previousOrientation = compose.activity.requestedOrientation
            try {
                compose.runOnUiThread { compose.activity.requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE }
                compose.onNodeWithContentDescription(tr("Очередь")).performClick()
                compose.waitUntil(15_000) { compose.onAllNodesWithTag("queue_inspector").fetchSemanticsNodes().isNotEmpty() }
                val queue = model.playback.queue
                compose.runOnUiThread { compose.activity.requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_PORTRAIT }
                compose.waitUntil(15_000) { compose.onAllNodesWithTag("queue_sheet").fetchSemanticsNodes().isNotEmpty() }
                assertEquals(queue, model.playback.queue)
                assertEquals(songs.first().id, model.playback.current?.id)
                // Compose уже сменил раскладку, а системная анимация поворота может ещё идти.
                InstrumentationRegistry.getInstrumentation().uiAutomation.waitForIdle(750, 8_000)
                saveListeningScreenshot("retained-queue")
            } finally { compose.runOnUiThread { compose.activity.requestedOrientation = previousOrientation } }
        }
    }

    @Test fun playlistListenKeepsOrderAndShuffleIsExplicit() {
        val model = compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java].also { it.showConnect() } }
        fun waitText(value: String) {
            compose.waitUntil(15_000) { compose.onAllNodesWithText(value).fetchSemanticsNodes(atLeastOneRootRequired = false).isNotEmpty() }
        }
        waitText(tr("Подключиться"))
        compose.onNodeWithText(tr("Адрес сервера")).performTextReplacement("http://10.0.2.2:4533/android-playlist-order")
        compose.onNodeWithText(tr("Логин")).performTextReplacement("test")
        compose.onNodeWithText(tr("Пароль")).performTextInput("demo")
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
        val host = InstrumentationRegistry.getArguments().getString("mockServer", "http://10.0.2.2:4533")
        val base = "$host/pin-" + java.util.UUID.randomUUID()
        compose.runOnIdle { model.connect(base, "test", "demo") {} }
        compose.waitUntil(20_000) { model.client?.credentials?.server.toString().startsWith(base) && model.artists.isNotEmpty() }
        val api = model.client!!
        val ids = listOf("t0", "t2", "t0", "t1")
        val name = "Pinned " + java.util.UUID.randomUUID()
        compose.onNodeWithTag("tab_1").performClick()
        compose.onNodeWithText(tr("Плейлисты")).performClick()
        compose.onNodeWithText(tr("Новый плейлист на сервере")).performClick()
        compose.onNode(hasSetTextAction()).performTextInput(name)
        compose.onNodeWithText(tr("Создать")).performClick()
        compose.waitUntil(20_000) { model.playlists.any { it.name == name } }
        val playlist = model.playlists.single { it.name == name }
        assertEquals(0, playlist.songCount)
        runBlocking { api.addToPlaylist(playlist.id, ids) }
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
        compose.runOnIdle { model.clearDetails(); model.search(name) }
        compose.waitUntil(15_000) { model.search.playlists.singleOrNull()?.id == playlist.id }
        compose.onNode(hasText(tr("Загрузки"), substring = true) and hasClickAction()).performScrollTo().performClick()
        compose.onNodeWithText(tr("Готово {ready} из {total}", "ready" to 5, "total" to 5)).assertExists()
        compose.onNodeWithText(name).performClick()
        compose.waitUntil(10_000) { model.detail?.songs?.size == 5 && model.detail?.loading == false }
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
        compose.onNodeWithText(tr("Адрес сервера")).performTextReplacement("http://10.0.2.2:4533")
        compose.onNodeWithText(tr("Логин")).performTextReplacement("test")
        compose.onNodeWithText(tr("Пароль")).performTextInput("demo")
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
        fun openSongActions() {
            val row = hasTestTag("song_entry_2")
            compose.onNodeWithTag("detail_list").performScrollToNode(row)
            compose.onNode(hasContentDescription(tr("Действия с треком")) and hasAnyAncestor(row)).performClick()
        }
        screenshot("track-tools-android.png")
        compose.onNodeWithText(tr("Готово")).performScrollTo().performClick()
        compose.onNodeWithText("Тестовый трек 3").performScrollTo().performClick()
        openSongActions()
        compose.onNodeWithText(tr("Информация о треке")).performClick()
        compose.onNodeWithText("WAV").assertExists()
        compose.onNodeWithText(tr("Скопировать диагностику")).performClick()
        compose.onNodeWithText(tr("Скопировано")).assertExists()
        screenshot("track-information-android.png")
        compose.onAllNodesWithText(tr("Готово")).onLast().performClick()
        openSongActions()
        compose.onNodeWithText(tr("Перескачать и перезапустить")).performClick()
        waitText(tr("Загрузка обновлена"), 25_000)
        java.net.URL("http://10.0.2.2:4533/fail-next-stream?id=t2").readText()
        openSongActions()
        compose.onNodeWithText(tr("Перескачать и перезапустить")).performClick()
        waitText(tr("Не удалось обновить загрузку. Старая копия сохранена."))
        compose.onNodeWithText(tr("Понятно")).performClick()
        openSongActions()
        compose.onNodeWithText(tr("Информация о треке")).performClick()
        compose.onNodeWithText(tr("Скачанная копия")).assertExists()
    }

    @Test fun demoLibraryAlbumAndSearch() {
        val demo = compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java] }
        compose.runOnIdle { demo.settings.chooseLanguage(AppLanguage.ru); demo.useOnDevice() }
        compose.onNodeWithContentDescription(tr("Настройки")).performClick()
        compose.onNodeWithTag("settings_connection").performScrollTo().performClick()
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
