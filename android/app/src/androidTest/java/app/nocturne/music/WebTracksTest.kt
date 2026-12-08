package app.nocturne.music

import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.platform.app.InstrumentationRegistry
import app.nocturne.core.DirectAudioLink
import app.nocturne.core.SourceKind
import java.util.concurrent.atomic.AtomicBoolean
import okhttp3.mockwebserver.*
import okio.Buffer
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class WebTracksTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    @Test fun sharingAnAudioLinkShowsActionsWithoutFetchingIt() {
        val ctx = InstrumentationRegistry.getInstrumentation().targetContext
        val model = compose.runOnIdle { ViewModelProvider(compose.activity)[MusicViewModel::class.java] }
        compose.runOnIdle { if (model.client == null && !model.demo && !model.onDeviceOnly) model.useOnDevice() }
        MockWebServer().use { server ->
            server.start()
            val address = server.url("/Shared.m4a").toString()
            val link = requireNotNull(DirectAudioLink.parse(address))
            val send = android.content.Intent(android.content.Intent.ACTION_SEND, null, ctx, MainActivity::class.java)
                .setType("text/plain").putExtra(android.content.Intent.EXTRA_TEXT, address)
            val activity = compose.activity
            val original = activity.intent
            try {
                compose.runOnIdle { InstrumentationRegistry.getInstrumentation().callActivityOnNewIntent(activity, send) }
                compose.waitUntil(20_000) { model.sharedAudioLink == link.url }
                compose.onNodeWithText(address).assertExists()
                compose.onNodeWithText(tr("Скачать")).assertIsDisplayed()
                compose.onNodeWithText(tr("Отмена")).assertIsDisplayed()
                assertEquals(0, server.requestCount)
                assertFalse(model.webEntries.containsKey(link.id))
            } finally {
                // ActivityScenario сопоставляет последующие события с исходным Intent, даже после onNewIntent.
                compose.runOnIdle { model.sharedAudioLink = null; activity.intent = original }
            }
        }
    }

    @Test fun directLinkPlaysQueuesAndRetriesIntoTheSameOfflineTrack() {
        val ctx = InstrumentationRegistry.getInstrumentation().targetContext
        if (android.os.Build.VERSION.SDK_INT >= 33)
            InstrumentationRegistry.getInstrumentation().uiAutomation.grantRuntimePermission(ctx.packageName, android.Manifest.permission.POST_NOTIFICATIONS)
        val model = compose.runOnIdle {
            ViewModelProvider(compose.activity)[MusicViewModel::class.java].also { it.useOnDevice() }
        }
        val payload = ctx.assets.open("listening/demo_0.m4a").use { it.readBytes() }
        val reject = AtomicBoolean(false)
        val server = MockWebServer()
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                if (reject.get()) return MockResponse().setHeader("Content-Type", "audio/mp4").setBody("<html>Login</html>")
                return MockResponse().setHeader("Content-Type", "audio/mp4").setBody(Buffer().write(payload))
            }
        }
        server.start()
        val address = server.url("/Example.m4a?take=2").toString()
        val link = requireNotNull(DirectAudioLink.parse(address))
        val playlistName = "Web test " + java.util.UUID.randomUUID()
        fun add(action: String) {
            compose.onNodeWithText(tr("Добавить по ссылке")).performScrollTo().performClick()
            compose.onNodeWithText(tr("Аудиоссылка")).performTextInput(address + "#play")
            compose.onNodeWithText(tr(action)).performScrollTo().performClick()
        }
        try {
            compose.onNodeWithTag("tab_1").performClick()
            add("В конец очереди")
            compose.waitUntil(20_000) { model.playback.current?.id == link.id }
            compose.runOnIdle { assertFalse(model.playback.playing); assertNull(model.client) }
            add("Слушать")
            compose.waitUntil(30_000) { model.playback.playing && model.playback.position > 0 }
            val song = requireNotNull(model.playback.current)
            compose.runOnIdle {
                model.toggle(); model.toggleStar(song); model.createPlaylist(playlistName, listOf(song))
                assertEquals(SourceKind.stream, model.trackSource(song))
            }
            reject.set(true)
            add("Скачать")
            compose.waitUntil(20_000) { model.webEntries[link.id]?.status == WebTracks.Status.failed }
            reject.set(false)
            compose.onNodeWithTag("tab_1").performClick()
            compose.onNodeWithText(tr("Загрузки")).performScrollTo().performClick()
            compose.onNodeWithTag("retry_web_${link.id}").performScrollTo().performClick()
            compose.waitUntil(25_000) { model.webEntries[link.id]?.status == WebTracks.Status.saved }
            server.shutdown()
            compose.runOnIdle { model.play(listOf(song)) }
            compose.waitUntil(15_000) { model.playback.playing && model.playback.position > 0 }
            compose.runOnIdle {
                assertEquals(SourceKind.download, model.trackSource(song))
                assertEquals(1, model.local.count { it.id == song.id })
                assertTrue(model.isStarred(song))
                assertEquals(listOf(song.id), DeviceCollections(ctx).tracks(model.devicePlaylists.single { it.name == playlistName }.id))
                model.toggle(); model.removeDownload(song)
            }
            compose.waitUntil(10_000) { model.webEntries[link.id]?.status == WebTracks.Status.removed }
            assertTrue(model.isStarred(song))
        } finally {
            runCatching { server.shutdown() }
            compose.runOnIdle {
                model.devicePlaylists.firstOrNull { it.name == playlistName }?.let { DeviceCollections(ctx).remove(it.id) }
                model.webEntries[link.id]?.let { model.removeLocal(it.song) }
            }
        }
    }
}
