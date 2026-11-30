package app.nocturne.music

import android.graphics.Color as AndroidColor
import android.os.Build
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.unit.dp
import androidx.core.graphics.ColorUtils

internal val ListeningMono = androidx.compose.ui.text.font.FontFamily(
    androidx.compose.ui.text.font.Font(R.font.jetbrains_mono_regular),
    androidx.compose.ui.text.font.Font(R.font.jetbrains_mono_semibold, androidx.compose.ui.text.font.FontWeight.SemiBold),
)

private val listeningTypography = Typography().let { base ->
    base.copy(
        headlineLarge = base.headlineLarge.copy(fontFamily = ListeningMono),
        headlineMedium = base.headlineMedium.copy(fontFamily = ListeningMono),
        headlineSmall = base.headlineSmall.copy(fontFamily = ListeningMono),
        titleLarge = base.titleLarge.copy(fontFamily = ListeningMono),
        titleSmall = base.titleSmall.copy(fontFamily = ListeningMono),
    )
}

internal data class Palette(
    val background: Color, val surface: Color, val raised: Color, val ink: Color,
    val muted: Color, val line: Color, val onAccent: Color, val dark: Boolean,
)

internal val DarkPalette = Palette(
    Color(0xFF0D1016), Color(0xFF151A23), Color(0xFF222A37), Color(0xFFF4F5FA),
    Color(0xFFB6BFCD), Color(0xFF2E3848), Color(0xFF111830), dark = true,
)
internal val OledPalette = DarkPalette.copy(background = Color.Black, surface = Color(0xFF101119))
internal val LightPalette = Palette(
    Color(0xFFF8F9FD), Color(0xFFEEF0F7), Color(0xFFE2E5F0), Color(0xFF202231),
    Color(0xFF555D72), Color(0xFFD2D6E4), Color.White, dark = false,
)

internal val LocalPalette = staticCompositionLocalOf { DarkPalette }
internal val Background: Color @Composable get() = LocalPalette.current.background
internal val Surface: Color @Composable get() = LocalPalette.current.surface
internal val Muted: Color @Composable get() = LocalPalette.current.muted
internal val Ink: Color @Composable get() = LocalPalette.current.ink

internal val LocalCornerScale = staticCompositionLocalOf { 1f }
@Composable internal fun rounded(radius: Int) = RoundedCornerShape((radius * LocalCornerScale.current).dp)

internal fun coverAccent(hue: Float, saturation: Float): Color =
    Color(android.graphics.Color.HSVToColor(floatArrayOf(hue * 360f, minOf(saturation, 0.5f), 0.98f)))

/** Текст акцента бывает на приподнятой карточке, а подпись кнопки — поверх самого акцента. */
internal fun readableAccent(base: Color, palette: Palette): Color {
    val target = if (palette.dark) Color.White else Color.Black
    for (step in 0..100) {
        val candidate = ColorUtils.blendARGB(base.toArgb(), target.toArgb(), step / 100f)
        if (ColorUtils.calculateContrast(candidate, palette.raised.toArgb()) >= 4.5 &&
            ColorUtils.calculateContrast(palette.onAccent.toArgb(), candidate) >= 4.5) return Color(candidate)
    }
    return target
}

private fun mixRgb(first: Int, second: Int, ratio: Double): Int {
    fun channel(a: Int, b: Int) = Math.round(a + (b - a) * ratio).toInt()
    return AndroidColor.rgb(
        channel(AndroidColor.red(first), AndroidColor.red(second)),
        channel(AndroidColor.green(first), AndroidColor.green(second)),
        channel(AndroidColor.blue(first), AndroidColor.blue(second)),
    )
}

/** Общий с другими платформами подбор: акцент должен читаться даже на тонированных карточках. */
internal fun customAccentColor(rgb: Int, palette: Palette): Color {
    val input = rgb or 0xFF000000.toInt()
    val endpoint = if (palette.dark) AndroidColor.WHITE else AndroidColor.BLACK
    // Эталонные тонированные поверхности общие с iOS и Desktop, чтобы выбранный HEX выглядел одинаково на всех устройствах.
    val surfaces = if (palette.dark) listOf(Color(0xFF151720), Color(0xFF1D202C), Color(0xFF292C3A))
        else listOf(palette.background, palette.surface, palette.raised)
    for (step in 0..50) {
        val candidate = mixRgb(input, endpoint, step / 50.0)
        if (surfaces.all { ColorUtils.calculateContrast(candidate, mixRgb(it.toArgb(), candidate, .14)) >= 4.55 }) {
            return Color(candidate)
        }
    }
    return Color(endpoint)
}

@Composable internal fun accentColor(accent: AccentTheme, palette: Palette, cover: Pair<Float, Float>? = null, customAccent: Int = 0x9698FF): Color {
    if (accent == AccentTheme.custom) return remember(customAccent, palette) { customAccentColor(customAccent, palette) }
    val context = LocalContext.current
    val base = when {
        accent == AccentTheme.cover && cover != null -> coverAccent(cover.first, cover.second)
        accent == AccentTheme.system && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S ->
            if (palette.dark) dynamicDarkColorScheme(context).primary else dynamicLightColorScheme(context).primary
        else -> Color(if (palette.dark) accent.color else accent.light ?: accent.color)
    }
    return remember(base, palette) { readableAccent(base, palette) }
}

/** Шторки и полноэкранный плеер рисуются в своём Window с системными значками. */
@Composable internal fun SystemBarIcons(dark: Boolean = LocalPalette.current.dark) {
    val view = LocalView.current
    if (view.isInEditMode) return
    DisposableEffect(view, dark) {
        val window = (view.parent as? androidx.compose.ui.window.DialogWindowProvider)?.window
            ?: (view.context as? android.app.Activity)?.window
        val update = Runnable {
            if (window != null) androidx.core.view.WindowCompat.getInsetsController(window, view).apply {
                isAppearanceLightStatusBars = !dark
                isAppearanceLightNavigationBars = !dark
            }
        }
        view.post(update)
        onDispose { view.removeCallbacks(update) }
    }
}

@Composable internal fun NocturneTheme(
    accent: AccentTheme = AccentTheme.indigo,
    theme: ThemeMode = ThemeMode.dark,
    cover: Pair<Float, Float>? = null,
    corners: Corners = Corners.normal,
    customAccent: Int = 0x9698FF,
    content: @Composable () -> Unit,
) {
    val palette = when (theme) {
        ThemeMode.dark -> DarkPalette
        ThemeMode.oled -> OledPalette
        ThemeMode.light -> LightPalette
        ThemeMode.system -> if (isSystemInDarkTheme()) DarkPalette else LightPalette
    }
    val color = accentColor(accent, palette, cover, customAccent)
    val onAccent = if (accent != AccentTheme.custom) palette.onAccent
        else if (ColorUtils.calculateContrast(AndroidColor.BLACK, color.toArgb()) > ColorUtils.calculateContrast(AndroidColor.WHITE, color.toArgb()))
            Color.Black else Color.White
    SystemBarIcons(palette.dark)

    // Одни роли для чипов, меню, навигации и плеера, включая компоненты с системными умолчаниями.
    val scheme = (if (palette.dark) darkColorScheme() else lightColorScheme()).copy(
        primary = color, onPrimary = onAccent, primaryContainer = palette.raised, onPrimaryContainer = color,
        secondary = color, onSecondary = onAccent, secondaryContainer = palette.raised, onSecondaryContainer = color,
        tertiary = color, onTertiary = onAccent, tertiaryContainer = palette.raised, onTertiaryContainer = color,
        background = palette.background, onBackground = palette.ink, surface = palette.surface, onSurface = palette.ink,
        surfaceTint = palette.surface, surfaceVariant = palette.raised, onSurfaceVariant = palette.muted,
        surfaceContainerLowest = palette.background, surfaceContainerLow = palette.surface, surfaceContainer = palette.surface,
        surfaceContainerHigh = palette.raised, surfaceContainerHighest = palette.raised,
        outline = palette.muted, outlineVariant = palette.line,
    )
    val shapes = Shapes(
        extraSmall = RoundedCornerShape((4 * corners.scale).dp), small = RoundedCornerShape((8 * corners.scale).dp),
        medium = RoundedCornerShape((12 * corners.scale).dp), large = RoundedCornerShape((16 * corners.scale).dp),
        extraLarge = RoundedCornerShape((28 * corners.scale).dp),
    )
    CompositionLocalProvider(LocalPalette provides palette, LocalCornerScale provides corners.scale) {
        MaterialTheme(colorScheme = scheme, typography = listeningTypography, shapes = shapes, content = content)
    }
}
