package app.nocturne.music

import android.graphics.Bitmap
import android.os.Build
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.ExternalResource
import java.io.File

class SettingsStudioTest {
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val context get() = instrumentation.targetContext
    @get:Rule(order = 0) val notifications = object : ExternalResource() {
        private val prefs get() = context.getSharedPreferences("settings", android.content.Context.MODE_PRIVATE)
        private var original = emptyMap<String, Any?>()

        override fun before() {
            original = prefs.all.toMap()
            if (Build.VERSION.SDK_INT >= 33) instrumentation.uiAutomation.grantRuntimePermission(context.packageName, android.Manifest.permission.POST_NOTIFICATIONS)
        }

        override fun after() {
            val edit = prefs.edit().clear()
            for ((key, value) in original) when (value) {
                is String -> edit.putString(key, value)
                is Int -> edit.putInt(key, value)
                is Float -> edit.putFloat(key, value)
                is Boolean -> edit.putBoolean(key, value)
                is Long -> edit.putLong(key, value)
                is Set<*> -> edit.putStringSet(key, value.filterIsInstance<String>().toSet())
            }
            edit.commit()
            Settings(context)
        }
    }
    @get:Rule(order = 1) val compose = createAndroidComposeRule<MainActivity>()

    private fun shot(page: String) {
        compose.waitForIdle()
        val form = InstrumentationRegistry.getArguments().getString("layout", "phone")
        File(context.getExternalFilesDir(null), "settings-studio-$form-$page.png").outputStream().use {
            instrumentation.uiAutomation.takeScreenshot().compress(Bitmap.CompressFormat.PNG, 100, it)
        }
    }

    private fun click(tag: String) { compose.onNodeWithTag(tag).performScrollTo().performClick() }
    private fun back() {
        val back = compose.onAllNodesWithTag("settings_back").fetchSemanticsNodes()
        if (back.isNotEmpty()) compose.onNodeWithTag("settings_back").performClick()
    }
    private fun open(page: String) { click("settings_$page") }

    @Test fun browseEverySectionAndRestoreStyleWithoutChangingAudio() {
        val model = ViewModelProvider(compose.activity)[MusicViewModel::class.java]
        val s = model.settings
        compose.runOnIdle {
            s.chooseLanguage(AppLanguage.ru)
            s.chooseSurfacePalette(SurfacePalette.original)
            s.chooseTheme(ThemeMode.dark)
            s.chooseAccent(AccentTheme.indigo)
            s.useHighContrast(false)
            s.chooseSpeed(1f)
            if (!model.demo && model.client == null) model.useDemo()
        }
        compose.onNodeWithContentDescription("Настройки").performClick()
        shot("index")
        open("appearance")
        click("palette_grove")
        click("mode_light")
        click("settings_contrast")
        click("accent_lagoon")
        click("corners_round")
        click("save_style")
        click("palette_midnight")
        click("accent_orchid")
        click("apply_style")
        compose.runOnIdle {
            val stored = Settings(context)
            assertEquals(AppearanceStyle(ThemeMode.light, SurfacePalette.grove, AccentTheme.lagoon, s.customAccent, Corners.round, true), stored.currentStyle)
            assertEquals(stored.currentStyle, stored.savedStyle)
            assertEquals(1f, model.settings.speed)
        }
        click("palette_plum")
        click("mode_dark")
        click("accent_raspberry")
        compose.onNodeWithTag("palette_plum").performScrollTo().assertIsSelected()
        compose.onNodeWithTag("style_preview").performScrollTo()
        shot("appearance")
        click("accent_custom")
        compose.onNode(hasSetTextAction()).performTextReplacement("00ABCE")
        shot("custom")
        compose.onNodeWithTag("custom_confirm").performClick()
        compose.runOnIdle { assertEquals(0x00ABCE, s.customAccent); assertEquals(AccentTheme.custom, s.accent) }
        click("apply_style")
        shot("style")
        back()
        open("player")
        click("record_false")
        click("playback_rate_1.25")
        shot("player")
        back()
        open("sound")
        click("gain_album")
        click("cellular_mp3Medium")
        shot("sound")
        open("equalizer")
        click("eq_preset_Бас")
        compose.onNodeWithTag("eq_preset_Бас").assertIsSelected()
        compose.onNodeWithTag("eq_band_60").performScrollTo().performSemanticsAction(SemanticsActions.SetProgress) { it(-3f) }
        compose.runOnIdle { assertEquals(-3f, s.equalizerGains[0]); assertTrue(s.equalizerEnabled) }
        shot("equalizer")
        back()
        back()
        open("lyrics")
        click("lyric_size_1.2")
        shot("lyrics")
        back()
        open("downloads")
        click("storage_2048")
        shot("downloads")
        back()
        open("about")
        compose.onNodeWithText("Версия ${BuildConfig.VERSION_NAME}").assertExists()
        shot("about")
        back()
        open("connection")
        click("lang_en")
        compose.onNodeWithText("App language").assertExists()
        shot("connection")
        compose.onNodeWithText("Done").performClick()
        compose.waitUntil(10_000) { compose.onAllNodesWithTag("settings_page").fetchSemanticsNodes().isEmpty() }
        compose.activityRule.scenario.recreate()
        compose.waitForIdle()
        compose.onNodeWithContentDescription("Settings").performClick()
        compose.waitUntil(10_000) { compose.onAllNodesWithTag("settings_appearance").fetchSemanticsNodes().isNotEmpty() }
        open("appearance")
        compose.onNodeWithTag("mode_light").performScrollTo().assertIsSelected()
        compose.onNodeWithTag("palette_grove").performScrollTo().assertIsSelected()
        compose.onNodeWithTag("accent_lagoon").performScrollTo().assertIsSelected()
        compose.onNodeWithTag("settings_contrast").performScrollTo().assertIsOn()
        compose.runOnIdle {
            val reopened = Settings(context)
            assertEquals(reopened.currentStyle, reopened.savedStyle)
            assertEquals(1.25f, reopened.speed)
            assertEquals(2048, reopened.downloadLimitMB)
            assertEquals(-3f, reopened.equalizerGains[0])
            assertEquals(app.nocturne.core.ReplayGainMode.album, reopened.replayGain)
        }
    }
}
