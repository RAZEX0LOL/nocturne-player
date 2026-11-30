package app.nocturne.music

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.nocturne.core.DEFAULT_CELLULAR_QUALITY
import app.nocturne.core.DEFAULT_WIFI_QUALITY
import app.nocturne.core.ReplayGainMode
import app.nocturne.core.StreamQuality
import app.nocturne.core.qualityForNetwork

/** Имена сохраняются в настройках, включая пресеты из предыдущих выпусков. */
enum class AccentTheme(val title: String, val color: Long, val light: Long? = null) {
    indigo("Индиго", 0xFFA6ADFF, 0xFF514BCA),
    cobalt("Кобальт", 0xFF7EACFF, 0xFF2855B6),
    iris("Ирис", 0xFFB59AFF, 0xFF6D3FB2),
    lagoon("Лагуна", 0xFF55D6CF, 0xFF006A65),
    glacier("Ледник", 0xFF88CBF0, 0xFF17648B),
    orchid("Орхидея", 0xFFE5A3ED, 0xFF893E94),
    raspberry("Малина", 0xFFFF92AD, 0xFF9D3153),
    custom("Свой цвет", 0xFF9698FF),
    cover("Из обложки", 0xFFA6ADFF, 0xFF514BCA),
    system("Системный акцент", 0xFFA6ADFF, 0xFF514BCA),
    violet("Фиолетовый", 0xFFA78BFA),
    mint("Мятный", 0xFF5EEAD4),
    dawn("Рассвет", 0xFFFDA4AF),
    amber("Янтарь", 0xFFFCD34D),
    sky("Небо", 0xFF7DD3FC),
    lime("Лайм", 0xFFBEF264),
    mono("Серый", 0xFFD4D4D8),
}

/** Углы карточек, обложек и кнопок: множитель к радиусам интерфейса. */
enum class Corners(val title: String, val scale: Float) {
    sharp("Острые", 0.3f),
    normal("Обычные", 1f),
    round("Круглые", 1.6f),
}

/** Фон полноэкранного плеера. */
enum class PlayerBackground(val title: String) {
    gradient("Градиент"),
    cover("Размытая обложка"),
    solid("Однотонный"),
}

/** Тема: тёмная, OLED-чёрная (пиксели OLED-экрана не светятся), светлая или как в системе. */
enum class ThemeMode(val title: String) {
    dark("Тёмная"),
    oled("OLED-чёрная"),
    light("Светлая"),
    system("Как в системе"),
}

enum class SurfacePalette(val title: String) {
    original("Оригинальная"), midnight("Полночь"), grove("Хвоя"), plum("Слива");
}

data class AppearanceStyle(
    val theme: ThemeMode, val palette: SurfacePalette, val accent: AccentTheme,
    val customAccent: Int, val corners: Corners, val highContrast: Boolean,
)

/**
 * Настройки приложения в SharedPreferences: их читают и плеер, и интерфейс.
 * Значения простые, поэтому хранилище тоже простое — базы данных здесь не нужно.
 */
class Settings(context: Context) {
    private val store = context.getSharedPreferences("settings", Context.MODE_PRIVATE)

    var wifiQuality by mutableStateOf(enum(store.getString("quality.wifi", null), DEFAULT_WIFI_QUALITY))
        private set
    var cellularQuality by mutableStateOf(enum(store.getString("quality.cellular", null), DEFAULT_CELLULAR_QUALITY))
        private set
    var replayGain by mutableStateOf(enum(store.getString("replayGain", null), ReplayGainMode.off))
        private set
    var accent by mutableStateOf(enum(store.getString("accent", null), AccentTheme.indigo))
        private set
    var customAccent by mutableStateOf(store.getInt("appearance.customAccent", 0x9698FF))
        private set
    var theme by mutableStateOf(enum(store.getString("theme", null), ThemeMode.dark))
        private set
    var surfacePalette by mutableStateOf(enum(store.getString("appearance.palette", null), SurfacePalette.original))
        private set
    var highContrast by mutableStateOf(store.getBoolean("appearance.highContrast", false))
        private set
    var savedStyle by mutableStateOf(readSavedStyle())
        private set
    val currentStyle: AppearanceStyle get() = AppearanceStyle(theme, surfacePalette, accent, customAccent, corners, highContrast)

    /** Скорость воспроизведения, 0,5–2×. */
    var speed by mutableStateOf(store.getFloat("playback.speed", 1f))
        private set
    /** Очередь кончилась — дальше похожая музыка. */
    var endless by mutableStateOf(store.getBoolean("playback.endless", true))
        private set
    var equalizerEnabled by mutableStateOf(store.getBoolean("eq.enabled", false))
        private set
    var equalizerGains by mutableStateOf(readGains(store))
        private set
    var fadeSeconds by mutableStateOf(store.getFloat("playback.fade", 0f))
        private set
    var prepareQueue by mutableStateOf(store.getBoolean("downloads.prepareQueue", false))
        private set
    var downloadLimitMB by mutableStateOf(store.getInt("downloads.limitMB", 0))
        private set
    var downloadOverWifiOnly by mutableStateOf(store.getBoolean("downloads.wifiOnly", false))
        private set
    var downloadFavorites by mutableStateOf(store.getBoolean("downloads.favorites", false))
        private set
    /** Искать текст в LRCLIB, если у Navidrome его нет: названия треков уходят стороннему сервису. */
    var lrclib by mutableStateOf(store.getBoolean("lyrics.lrclib", false))
        private set
    var language by mutableStateOf(enum(store.getString("appearance.language", null), AppLanguage.system))
        private set

    init {
        // Выбранный язык должен действовать с первой же отрисовки, а не после первого захода в настройки.
        appLanguage = language
    }
    var corners by mutableStateOf(enum(store.getString("appearance.corners", null), Corners.normal))
        private set
    var coverSwipe by mutableStateOf(store.getBoolean("appearance.coverSwipe", true))
        private set
    fun useCoverSwipe(value: Boolean) { coverSwipe = value; store.edit().putBoolean("appearance.coverSwipe", value).apply() }

    var recordArtwork by mutableStateOf(store.getBoolean("appearance.recordArtwork", true))
        private set
    fun chooseRecordArtwork(value: Boolean) { recordArtwork = value; store.edit().putBoolean("appearance.recordArtwork", value).apply() }

    var playerBackground by mutableStateOf(enum(store.getString("appearance.playerBackground", null), PlayerBackground.solid))
        private set
    /** Текст песни: размер (1 — обычный) и строки по центру. */
    var lyricsScale by mutableStateOf(store.getFloat("lyrics.scale", 1f))
        private set
    var lyricsCenter by mutableStateOf(store.getBoolean("lyrics.center", false))
        private set

    fun chooseWifiQuality(value: StreamQuality) { wifiQuality = value; store.edit().putString("quality.wifi", value.name).apply() }
    fun chooseCellularQuality(value: StreamQuality) { cellularQuality = value; store.edit().putString("quality.cellular", value.name).apply() }
    fun chooseReplayGain(value: ReplayGainMode) { replayGain = value; store.edit().putString("replayGain", value.name).apply() }
    fun chooseTheme(value: ThemeMode) { theme = value; store.edit().putString("theme", value.name).apply() }
    fun chooseSurfacePalette(value: SurfacePalette) {
        surfacePalette = value
        store.edit().putString("appearance.palette", value.name).apply()
    }
    fun useHighContrast(value: Boolean) {
        highContrast = value
        store.edit().putBoolean("appearance.highContrast", value).apply()
    }

    private fun readSavedStyle(): AppearanceStyle? {
        val themeName = store.getString("style.theme", null) ?: return null
        return AppearanceStyle(enum(themeName, ThemeMode.dark), enum(store.getString("style.palette", null), SurfacePalette.original),
            enum(store.getString("style.accent", null), AccentTheme.indigo), store.getInt("style.customAccent", 0x9698FF),
            enum(store.getString("style.corners", null), Corners.normal), store.getBoolean("style.highContrast", false))
    }

    fun saveStyle() {
        val style = currentStyle
        store.edit().putString("style.theme", style.theme.name).putString("style.palette", style.palette.name)
            .putString("style.accent", style.accent.name).putInt("style.customAccent", style.customAccent)
            .putString("style.corners", style.corners.name).putBoolean("style.highContrast", style.highContrast).apply()
        savedStyle = style
    }

    fun applySavedStyle() {
        val style = savedStyle ?: return
        theme = style.theme
        surfacePalette = style.palette
        accent = style.accent
        customAccent = style.customAccent
        corners = style.corners
        highContrast = style.highContrast
        // Одна запись сохраняет выбранную комбинацию полностью даже при закрытии приложения.
        store.edit().putString("theme", theme.name).putString("appearance.palette", surfacePalette.name)
            .putString("accent", accent.name).putInt("appearance.customAccent", customAccent)
            .putString("appearance.corners", corners.name).putBoolean("appearance.highContrast", highContrast).apply()
    }
    fun chooseSpeed(value: Float) { speed = value; store.edit().putFloat("playback.speed", value).apply() }
    fun useEndless(value: Boolean) { endless = value; store.edit().putBoolean("playback.endless", value).apply() }
    fun chooseAccent(value: AccentTheme) { accent = value; store.edit().putString("accent", value.name).apply() }
    fun chooseCustomAccent(rgb: Int) {
        customAccent = rgb and 0xFFFFFF
        accent = AccentTheme.custom
        store.edit().putInt("appearance.customAccent", customAccent).putString("accent", accent.name).apply()
    }
    fun chooseFadeSeconds(value: Float) { fadeSeconds = value; store.edit().putFloat("playback.fade", value).apply() }
    fun enableEqualizer(value: Boolean) { equalizerEnabled = value; store.edit().putBoolean("eq.enabled", value).apply() }
    fun prepareQueue(value: Boolean) { prepareQueue = value; store.edit().putBoolean("downloads.prepareQueue", value).apply() }
    fun limitDownloadSpace(value: Int) { downloadLimitMB = value; store.edit().putInt("downloads.limitMB", value).apply() }
    fun limitDownloadsToWifi(value: Boolean) { downloadOverWifiOnly = value; store.edit().putBoolean("downloads.wifiOnly", value).apply() }
    fun chooseLanguage(value: AppLanguage) {
        language = value
        appLanguage = value
        store.edit().putString("appearance.language", value.name).apply()
    }

    fun chooseCorners(value: Corners) { corners = value; store.edit().putString("appearance.corners", value.name).apply() }
    fun choosePlayerBackground(value: PlayerBackground) { playerBackground = value; store.edit().putString("appearance.playerBackground", value.name).apply() }
    fun chooseLyricsScale(value: Float) { lyricsScale = value; store.edit().putFloat("lyrics.scale", value).apply() }
    fun useLyricsCenter(value: Boolean) { lyricsCenter = value; store.edit().putBoolean("lyrics.center", value).apply() }
    fun useLrclib(value: Boolean) { lrclib = value; store.edit().putBoolean("lyrics.lrclib", value).apply() }
    fun autoDownloadFavorites(value: Boolean) { downloadFavorites = value; store.edit().putBoolean("downloads.favorites", value).apply() }

    fun saveEqualizerGains(value: List<Float>) {
        equalizerGains = value
        store.edit().putString("eq.gains", value.joinToString(",")).apply()
    }

    /** Качество зависит от сети: правило общее для всех платформ (shared/cases/quality.json). */
    fun quality(onWifi: Boolean) = qualityForNetwork(expensive = !onWifi, wifi = wifiQuality, cellular = cellularQuality)

    private inline fun <reified T : Enum<T>> enum(name: String?, fallback: T) =
        name?.let { runCatching { enumValueOf<T>(it) }.getOrNull() } ?: fallback

    companion object {
        internal fun readGains(store: SharedPreferences): List<Float> {
            val values = store.getString("eq.gains", null)?.split(",")?.mapNotNull { it.toFloatOrNull() }
            return if (values?.size == EQ_BANDS.size && values.all { it.isFinite() }) values.map { it.coerceIn(-12f, 12f) }
                else List(EQ_BANDS.size) { 0f }
        }


        /** Те же полосы, что на iPhone и десктопе, чтобы пресеты звучали одинаково. */
        val EQ_BANDS = listOf(60, 150, 400, 1000, 2400, 6000, 15000)

        /** Названия — ключи перевода, как и у акцентов: переводятся на показе. */
        val EQ_PRESETS = linkedMapOf(
            "Ровно" to listOf(0f, 0f, 0f, 0f, 0f, 0f, 0f),
            "Бас" to listOf(6f, 4f, 1.5f, 0f, 0f, 0f, 0f),
            "Верх" to listOf(0f, 0f, 0f, 0f, 2f, 4f, 6f),
            "Вокал" to listOf(-2f, -1f, 1f, 3f, 3f, 1f, 0f),
            "Громко" to listOf(5f, 3f, 0f, -1f, 0f, 3f, 5f),
        )
    }
}
