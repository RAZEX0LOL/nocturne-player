package app.nocturne.music

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.runtime.SideEffect
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.core.graphics.ColorUtils
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class AppearanceTest {
    @Test fun presetsAndCustomColorsMeetContrastInEveryTheme() {
        assertEquals(0xFFA6ADFFL, AccentTheme.indigo.color)
        assertEquals(0xFF514BCAL, requireNotNull(AccentTheme.indigo.light))
        assertEquals(0xFF0D1016.toInt(), DarkPalette.background.toArgb())
        assertEquals(0xFF151A23.toInt(), DarkPalette.surface.toArgb())
        assertEquals(0xFF222A37.toInt(), DarkPalette.raised.toArgb())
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

    @Test fun studioPaletteContrastAcrossFamilyModeAndAccent() {
        for (family in SurfacePalette.entries) for (mode in listOf(ThemeMode.dark, ThemeMode.light, ThemeMode.oled)) {
            for (contrast in listOf(false, true)) {
                val p = interfacePalette(family, mode != ThemeMode.light, mode == ThemeMode.oled, contrast)
                if (mode == ThemeMode.oled) assertEquals(Color.Black, p.background)
                val surfaces = listOf(p.background, p.surface, p.raised)
                val foregrounds = listOf(p.ink, p.muted) + AccentTheme.entries.map { accent ->
                    readableAccent(Color(if (p.dark) accent.color else accent.light ?: accent.color), p)
                } + listOf(0x000000, 0xFFFFFF, 0x456789).map { customAccentColor(it, p) }
                for (foreground in foregrounds) for (surface in surfaces) {
                    assertTrue("$family $mode $contrast $foreground / $surface",
                        ColorUtils.calculateContrast(foreground.toArgb(), surface.toArgb()) >= 4.5)
                }
                if (contrast) for (surface in surfaces) assertTrue(ColorUtils.calculateContrast(p.line.toArgb(), surface.toArgb()) >= 3)
            }
        }
    }

    @Test fun liveNativeEqualizerUsesChangesFromAnotherSettingsInstance() {
        val ctx = InstrumentationRegistry.getInstrumentation().targetContext
        val context = object : ContextWrapper(ctx) {
            override fun getSharedPreferences(name: String, mode: Int) = ctx.getSharedPreferences("eq-studio-test-$name", mode)
        }
        val originalLanguage = appLanguage
        val player = android.media.MediaPlayer()
        val effects = AudioEffects(context)
        val audio = java.io.File.createTempFile("equalizer-test", ".m4a", ctx.cacheDir)
        try {
            ctx.assets.open("listening/demo_0.m4a").use { input -> audio.outputStream().use { input.copyTo(it) } }
            player.setDataSource(audio.absolutePath)
            player.prepare()
            val between = Settings(context)
            between.enableEqualizer(false)
            effects.attach(player.audioSessionId)
            val monitor = android.media.audiofx.Equalizer(-1, player.audioSessionId)
            try {
                assertTrue(monitor.numberOfBands > 0)
                for (preset in listOf("Бас", "Верх")) {
                    val gains = Settings.EQ_PRESETS.getValue(preset)
                    between.saveEqualizerGains(gains)
                    between.enableEqualizer(true)
                    effects.apply()
                    assertTrue(monitor.enabled)
                    for (n in 0 until monitor.numberOfBands) {
                        val band = n.toShort()
                        val frequency = monitor.getCenterFreq(band) / 1000
                        val nearest = Settings.EQ_BANDS.indices.minBy { kotlin.math.abs(Settings.EQ_BANDS[it] - frequency) }
                        val expected = (gains[nearest] * 100).toInt().coerceIn(monitor.bandLevelRange[0].toInt(), monitor.bandLevelRange[1].toInt())
                        assertEquals("$preset at $frequency Hz", expected, monitor.getBandLevel(band).toInt())
                    }
                }
                between.enableEqualizer(false)
                effects.apply()
                // У второго клиента AudioFlinger статус приходит независимо от ответа setEnabled.
                val deadline = android.os.SystemClock.elapsedRealtime() + 2_000
                while (monitor.enabled && android.os.SystemClock.elapsedRealtime() < deadline) Thread.sleep(25)
                org.junit.Assert.assertFalse(monitor.enabled)
            } finally { monitor.release() }
        } finally {
            effects.release()
            player.release()
            audio.delete()
            context.getSharedPreferences("settings", Context.MODE_PRIVATE).edit().clear().commit()
            appLanguage = originalLanguage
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
            listOf(AccentTheme.system, AccentTheme.cover, AccentTheme.violet, AccentTheme.amber, AccentTheme.mint).forEach { saved ->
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

class ListeningAppearanceTest {
    @get:Rule val compose = createComposeRule()

    @Test fun systemCoverAndLightIndigoUseTheirSelectedSource() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val observed = java.util.concurrent.atomic.AtomicReference<List<Color>>()
        compose.setContent {
            val system = accentColor(AccentTheme.system, DarkPalette)
            val cover = accentColor(AccentTheme.cover, DarkPalette, .4f to .3f)
            val light = accentColor(AccentTheme.indigo, LightPalette)
            SideEffect { observed.set(listOf(system, cover, light)) }
        }
        compose.runOnIdle {
            val system = if (android.os.Build.VERSION.SDK_INT >= 31) dynamicDarkColorScheme(context).primary else Color(AccentTheme.system.color)
            assertEquals(listOf(readableAccent(system, DarkPalette), readableAccent(coverAccent(.4f, .3f), DarkPalette),
                Color(0xFF514BCA)), observed.get())
        }
    }
}
