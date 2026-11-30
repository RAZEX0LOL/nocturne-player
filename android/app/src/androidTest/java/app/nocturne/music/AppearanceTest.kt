package app.nocturne.music

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.core.graphics.ColorUtils
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class AppearanceTest {
    @Test fun presetsAndCustomColorsMeetContrastInEveryTheme() {
        val themes = listOf(DarkPalette, OledPalette, LightPalette)
        for (theme in themes) {
            val approved = listOf(AccentTheme.indigo, AccentTheme.cobalt, AccentTheme.iris)
            for (accent in approved) {
                val exact = Color(if (theme.dark) accent.color else accent.light!!)
                assertEquals(exact.toArgb(), readableAccent(exact, theme).toArgb())
            }
            val colors = AccentTheme.entries.map { Color(it.color) } + listOf(Color.Black, Color.White, Color.Gray, Color.Yellow)
            for (input in colors) {
                val result = readableAccent(input, theme).toArgb()
                for (surface in listOf(theme.background, theme.surface, theme.raised, theme.onAccent)) {
                    assertTrue(ColorUtils.calculateContrast(result, surface.toArgb()) >= 4.5)
                }
            }
        }
    }

    @Test fun customColorsMatchApprovedDarkAndLightPairs() {
        val examples = listOf(
            Triple(0x000000, 0xADADAD, 0x000000),
            Triple(0xFFFFFF, 0xFFFFFF, 0x575757),
            Triple(0x4ADE80, 0x4ADE80, 0x216238),
            Triple(0x9698FF, 0x9EA0FF, 0x51528A),
        )
        for ((input, dark, light) in examples) {
            assertEquals(dark, customAccentColor(input, DarkPalette).toArgb() and 0xFFFFFF)
            assertEquals(light, customAccentColor(input, LightPalette).toArgb() and 0xFFFFFF)
        }
    }

    @Test fun existingChoicesSurviveAndNewInstallsStartInIndigo() {
        val target = InstrumentationRegistry.getInstrumentation().targetContext
        val context = object : ContextWrapper(target) {
            override fun getSharedPreferences(name: String, mode: Int): SharedPreferences =
                target.getSharedPreferences("appearance-test-$name", mode)
        }
        val store = context.getSharedPreferences("settings", Context.MODE_PRIVATE)
        try {
            store.edit().clear().commit()
            assertEquals(AccentTheme.indigo, Settings(context).accent)
            listOf(AccentTheme.cover, AccentTheme.violet, AccentTheme.amber, AccentTheme.mint).forEach { saved ->
                store.edit().putString("accent", saved.name).putString("theme", "oled").commit()
                assertEquals(saved, Settings(context).accent)
                assertEquals(ThemeMode.oled, Settings(context).theme)
            }
            Settings(context).chooseCustomAccent(0x123456)
            val reopened = Settings(context)
            assertEquals(0x123456, reopened.customAccent)
            assertEquals(AccentTheme.custom, reopened.accent)
            reopened.chooseAccent(AccentTheme.iris)
            assertEquals(0x123456, Settings(context).customAccent)
            assertEquals(AccentTheme.iris, Settings(context).accent)
        } finally {
            store.edit().clear().commit()
        }
    }
}
