package app.nocturne.music

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.Subject
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import app.nocturne.core.ReplayGainMode
import app.nocturne.core.StreamQuality
import java.text.NumberFormat

private enum class SettingsPage(val title: String, val icon: ImageVector) {
    appearance("Оформление", Icons.Rounded.Palette), player("Плеер", Icons.Rounded.Album),
    sound("Звук", Icons.Rounded.Tune), lyrics("Текст песни", Icons.AutoMirrored.Rounded.Subject),
    downloads("Загрузки", Icons.Rounded.Download), connection("Сервер и язык", Icons.Rounded.Dns),
    statistics("Статистика", Icons.Rounded.BarChart), about("О приложении", Icons.Rounded.Info), equalizer("Эквалайзер", Icons.Rounded.GraphicEq),
}

private fun pageSummary(page: SettingsPage, vm: MusicViewModel): String {
    val s = vm.settings
    return when (page) {
        SettingsPage.appearance -> "${tr(s.surfacePalette.title)} · ${tr(s.accent.title)}"
        SettingsPage.player -> "${tr(if (s.recordArtwork) "Пластинка" else "Обложка")} · ${speedText(s.speed)}"
        SettingsPage.sound -> tr("Качество потока, ReplayGain и эквалайзер")
        SettingsPage.lyrics -> "${NumberFormat.getPercentInstance(appLocale()).format(s.lyricsScale)} · ${tr(if (s.lyricsCenter) "По центру" else "По левому краю")}"
        SettingsPage.downloads -> tr(if (s.downloadOverWifiOnly) "Только по Wi-Fi" else "Любая сеть")
        SettingsPage.connection -> "${vm.client?.credentials?.server?.host ?: tr(if (vm.demo) "Демоверсия" else "На телефоне")} · ${tr(s.language.title)}"
        SettingsPage.statistics -> tr("Мой год в музыке")
        SettingsPage.about -> "Nocturne Player ${BuildConfig.VERSION_NAME}"
        SettingsPage.equalizer -> tr(if (!s.equalizerEnabled) "Выключено" else Settings.EQ_PRESETS.entries.firstOrNull { it.value == s.equalizerGains }?.key ?: "Вручную")
    }
}

@Composable internal fun SettingsStudio(vm: MusicViewModel, close: () -> Unit) {
    var page by rememberSaveable { mutableStateOf<SettingsPage?>(null) }
    val showRecap = LocalRecapYear.current != null
    val availablePage = page.takeUnless { !showRecap && it == SettingsPage.statistics }
    LaunchedEffect(showRecap) { if (!showRecap && page == SettingsPage.statistics) page = null }
    var wide by remember { mutableStateOf(false) }
    val back: () -> Unit = {
        if (page == SettingsPage.equalizer) page = SettingsPage.sound
        else if (!wide && page != null) page = null
        else close()
    }
    Dialog(onDismissRequest = back, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        SystemBarIcons()
        Surface(Modifier.fillMaxSize().testTag("settings_page"), color = Background) {
            BoxWithConstraints(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
                val split = maxWidth >= 740.dp && LocalDensity.current.fontScale < 1.65f
                SideEffect { wide = split }
                val detail = availablePage ?: if (split) SettingsPage.appearance else null
                val sections = rememberSaveableStateHolder()
                Column(Modifier.fillMaxSize().imePadding()) {
                    Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                        if ((!split && detail != null) || page == SettingsPage.equalizer) IconButton(onClick = back,
                            modifier = Modifier.testTag("settings_back")) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, tr("Назад")) }
                        Text(tr(if (split) "Настройки" else detail?.title ?: "Настройки"), Modifier.weight(1f).semantics { heading() },
                            fontFamily = ListeningMono, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.headlineSmall)
                        TextButton(onClick = close) { Text(tr("Готово")) }
                    }
                    HorizontalDivider(color = LocalPalette.current.line)
                    Row(Modifier.fillMaxSize()) {
                        if (split || detail == null) sections.SaveableStateProvider("index") {
                            Column((if (split) Modifier.width(284.dp) else Modifier.fillMaxWidth()).verticalScroll(rememberScrollState()).padding(14.dp),
                                verticalArrangement = Arrangement.spacedBy(5.dp)) {
                                SettingsPage.entries.filter { it != SettingsPage.equalizer && (showRecap || it != SettingsPage.statistics) }.forEach { item ->
                                    val selected = split && (item == detail || item == SettingsPage.sound && detail == SettingsPage.equalizer)
                                    PageLink(tr(item.title), pageSummary(item, vm), item.icon, "settings_${item.name}", selected) { page = item }
                                }
                            }
                        }
                        if (split) VerticalDivider(color = LocalPalette.current.line)
                        if (detail != null) sections.SaveableStateProvider(detail.name) {
                            Box(Modifier.weight(1f), contentAlignment = Alignment.TopCenter) {
                                Column(Modifier.widthIn(max = 820.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
                                    verticalArrangement = Arrangement.spacedBy(14.dp)) {
                                    if (split) Text(tr(detail.title), Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineSmall)
                                    SettingsContent(detail, vm, { page = it }, close)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable private fun PageLink(title: String, summary: String, icon: ImageVector, tag: String, active: Boolean, action: () -> Unit) {
    val tint = MaterialTheme.colorScheme.primary
    Row(Modifier.fillMaxWidth().clip(rounded(14)).background(if (active) LocalPalette.current.raised else Surface)
        .testTag(tag).semantics { if (active) selected = true }.clickable(role = Role.Button, onClick = action)
        .heightIn(min = 70.dp).padding(horizontal = 12.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Box(Modifier.size(35.dp).clip(rounded(10)).background(Background), contentAlignment = Alignment.Center) {
            Icon(icon, null, Modifier.size(21.dp), tint = tint)
        }
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            Text(summary, style = MaterialTheme.typography.bodyMedium, color = Muted)
        }
        Icon(Icons.Rounded.ChevronRight, null, tint = Muted)
    }
}

@Composable private fun StudioGroup(title: String, content: @Composable ColumnScope.() -> Unit) {
    Surface(shape = rounded(16), color = Surface, border = BorderStroke(1.dp, LocalPalette.current.line)) {
        Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(title, Modifier.semantics { heading() }, color = MaterialTheme.colorScheme.primary, fontFamily = ListeningMono,
                style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            content()
        }
    }
}

@Composable private fun ToggleRow(title: String, checked: Boolean, change: (Boolean) -> Unit, detail: String? = null, tag: String? = null) {
    Row(Modifier.fillMaxWidth().then(if (tag == null) Modifier else Modifier.testTag(tag))
        .toggleable(value = checked, role = Role.Switch, onValueChange = change).heightIn(min = 50.dp).padding(vertical = 3.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(title)
            if (detail != null) Text(detail, style = MaterialTheme.typography.bodyMedium, color = Muted)
        }
        Switch(checked = checked, onCheckedChange = null)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable private fun <T> Choices(title: String, items: List<T>, selected: T, label: (T) -> String, tag: String, change: (T) -> Unit) {
    Column {
        Text(title, style = MaterialTheme.typography.bodyLarge)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            items.forEach { item ->
                FilterChip(selected = selected == item, onClick = { change(item) }, label = { Text(label(item)) },
                    leadingIcon = if (selected == item) { { Icon(Icons.Rounded.Check, null, Modifier.size(16.dp)) } } else null,
                    modifier = Modifier.testTag("${tag}_$item"))
            }
        }
    }
}

@Composable private fun StylePreview(settings: Settings) {
    val palette = LocalPalette.current
    Row(Modifier.fillMaxWidth().testTag("style_preview").clip(rounded(14)).background(palette.raised).padding(13.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        NocturneBrandIcon(Modifier.size(45.dp))
        Column(Modifier.weight(1f)) {
            Text("Nocturne Player", style = MaterialTheme.typography.titleSmall, fontFamily = ListeningMono)
            Text("${tr(settings.surfacePalette.title)} · ${tr(settings.accent.title)}", color = Muted, style = MaterialTheme.typography.bodyMedium)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) {
            listOf(palette.background, palette.surface, MaterialTheme.colorScheme.primary).forEach {
                Box(Modifier.size(10.dp).background(it, CircleShape))
            }
        }
    }
}

@Composable private fun SettingsContent(page: SettingsPage, vm: MusicViewModel, open: (SettingsPage) -> Unit, close: () -> Unit) {
    val s = vm.settings
    when (page) {
        SettingsPage.statistics -> RecapEntry("settings_recap_entry")
        SettingsPage.appearance -> {
            StudioGroup(tr("Внешний вид")) {
                StylePreview(s)
                Choices(tr("Тема"), ThemeMode.entries, s.theme, { tr(it.title) }, "mode", s::chooseTheme)
                Choices(tr("Палитра интерфейса"), SurfacePalette.entries, s.surfacePalette, { tr(it.title) }, "palette", s::chooseSurfacePalette)
                ToggleRow(tr("Повышенный контраст"), s.highContrast, s::useHighContrast, tr("Усиливает границы и вторичный текст."), "settings_contrast")
            }
            StudioGroup(tr("Цвет и форма")) {
                AccentPicker(s)
                Choices(tr("Углы"), Corners.entries, s.corners, { tr(it.title) }, "corners", s::chooseCorners)
            }
            StudioGroup(tr("Мой стиль")) {
                val style = s.savedStyle
                Text(if (style != null) "${tr(style.theme.title)} · ${tr(style.palette.title)} · ${tr(style.accent.title)}" else tr("Сохраните сочетание темы, палитры, акцента, углов и контраста."),
                    style = MaterialTheme.typography.bodyMedium, color = Muted)
                if (style == s.currentStyle) Text(tr("Стиль применён"), Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                    color = MaterialTheme.colorScheme.primary, style = MaterialTheme.typography.labelLarge)
                Button(onClick = s::saveStyle, enabled = style != s.currentStyle, modifier = Modifier.testTag("save_style")) { Text(tr("Сохранить стиль")) }
                OutlinedButton(onClick = s::applySavedStyle, enabled = style != null && style != s.currentStyle,
                    modifier = Modifier.testTag("apply_style")) { Text(tr("Применить стиль")) }
            }
        }
        SettingsPage.player -> {
            StudioGroup(tr("Обложка и жесты")) {
                Choices(tr("Вид плеера"), listOf(true, false), s.recordArtwork, { tr(if (it) "Пластинка" else "Обложка") }, "record", s::chooseRecordArtwork)
                Choices(tr("Фон плеера"), PlayerBackground.entries, s.playerBackground, { tr(it.title) }, "player_bg", s::choosePlayerBackground)
                ToggleRow(tr("Свайп по обложке — смена трека"), s.coverSwipe, s::useCoverSwipe)
            }
            StudioGroup(tr("Воспроизведение")) {
                Choices(tr("Скорость"), listOf(.5f, .75f, 1f, 1.25f, 1.5f, 1.75f, 2f), s.speed, ::speedText, "playback_rate", vm::setSpeed)
                ToggleRow(tr("Бесконечное воспроизведение"), s.endless, s::useEndless, tr("Очередь закончилась — дальше играет похожая музыка, как радио по последнему треку."))
            }
        }
        SettingsPage.sound -> {
            StudioGroup(tr("Качество потока")) {
                val quality: (StreamQuality) -> String = { when (it) {
                    StreamQuality.original -> tr("Оригинал"); StreamQuality.mp3High -> "MP3 320"; StreamQuality.mp3Medium -> "MP3 192"; StreamQuality.mp3Low -> "MP3 128"
                } }
                Choices("Wi-Fi", StreamQuality.entries, s.wifiQuality, quality, "wifi", s::chooseWifiQuality)
                Choices(tr("Мобильная сеть"), StreamQuality.entries, s.cellularQuality, quality, "cellular", s::chooseCellularQuality)
                Text(tr("Новое качество применяется со следующего трека."), color = Muted, style = MaterialTheme.typography.bodyMedium)
            }
            StudioGroup(tr("Громкость")) {
                Choices("ReplayGain", ReplayGainMode.entries, s.replayGain, { tr(when (it) {
                    ReplayGainMode.off -> "Выключено"; ReplayGainMode.track -> "По треку"; ReplayGainMode.album -> "По альбому"; ReplayGainMode.auto -> "Авто"
                }) }, "gain", s::chooseReplayGain)
                Choices(tr("Затухание между треками."), listOf(0f, 2f, 4f, 6f, 8f), s.fadeSeconds,
                    { if (it == 0f) tr("Без затухания") else tr("{n} с", "n" to it.toInt()) }, "fade", s::chooseFadeSeconds)
            }
            PageLink(tr("Эквалайзер"), pageSummary(SettingsPage.equalizer, vm), Icons.Rounded.GraphicEq, "settings_equalizer", false) { open(SettingsPage.equalizer) }
        }
        SettingsPage.equalizer -> EqualizerSettings(s)
        SettingsPage.lyrics -> {
            StudioGroup(tr("Отображение текста")) {
                Choices(tr("Размер текста песни"), listOf(.85f, 1f, 1.2f, 1.45f), s.lyricsScale, {
                    when (it) { .85f -> tr("Мелкий"); 1f -> tr("Обычный"); 1.2f -> tr("Крупный"); else -> tr("Огромный") }
                }, "lyric_size", s::chooseLyricsScale)
                ToggleRow(tr("Текст песни по центру"), s.lyricsCenter, s::useLyricsCenter, tag = "lyrics_center")
            }
            StudioGroup(tr("Источник текста")) {
                ToggleRow(tr("Искать тексты в LRCLIB"), s.lrclib, s::useLrclib, tr("Если у Navidrome текста нет, он берётся из открытой базы lrclib.net. Туда уходят название, исполнитель и длительность трека."))
            }
        }
        SettingsPage.downloads -> {
            StudioGroup(tr("Автозагрузка")) {
                ToggleRow(tr("Только по Wi-Fi"), s.downloadOverWifiOnly, s::limitDownloadsToWifi)
                ToggleRow(tr("Скачивать избранное"), s.downloadFavorites, s::autoDownloadFavorites)
                ToggleRow(tr("Готовить очередь для офлайна"), s.prepareQueue, s::prepareQueue,
                    tr("До трёх следующих треков на неограниченной сети, до 256 МБ. Ручные загрузки не удаляются."), "offline-preparation")
            }
            StudioGroup(tr("Хранилище")) {
                val context = LocalContext.current
                Choices(tr("Лимит места"), listOf(0, 1024, 2048, 5120, 10240), s.downloadLimitMB,
                    { if (it == 0) tr("Без лимита") else tr("{n} ГБ", "n" to it / 1024) }, "storage", s::limitDownloadSpace)
                val store = remember(context) { DownloadStore.get(context) }
                val bytes by produceState<Long?>(null, vm.client, vm.downloaded, vm.downloading, vm.webEntries) { value = store.totalBytes() }
                bytes?.let { Text(tr("На устройстве: {size}", "size" to android.text.format.Formatter.formatFileSize(context, it)), color = Muted) }
            }
        }
        SettingsPage.connection -> {
            StudioGroup(tr("Сервер")) {
                val client = vm.client
                if (client == null) {
                    Text(tr(if (vm.demo) "Демоверсия" else "На телефоне"), color = Muted)
                    Button(onClick = vm::showConnect) { Text(tr("Подключить свой сервер")) }
                    if (vm.demo) OutlinedButton(onClick = { vm.useOnDevice(); close() }) { Text(tr("Перейти к своей музыке")) }
                    else TextButton(onClick = { vm.useDemo(); close() }) { Text(tr("Посмотреть демоверсию")) }
                } else {
                    Text(client.credentials.account)
                    OutlinedButton(onClick = vm::checkConnection, enabled = !vm.connecting) { Text(tr("Проверить подключение")) }
                    Button(onClick = vm::showConnect) { Text(tr("Сменить сервер")) }
                    var disconnect by rememberSaveable { mutableStateOf(false) }
                    OutlinedButton(onClick = { disconnect = true }) { Text(tr("Отключить сервер")) }
                    if (disconnect) AlertDialog(onDismissRequest = { disconnect = false }, title = { Text(tr("Отключить сервер?")) },
                        text = { Text(client.credentials.server.host) }, dismissButton = { TextButton(onClick = { disconnect = false }) { Text(tr("Отмена")) } },
                        confirmButton = { TextButton(onClick = { vm.disconnect(); close() }) { Text(tr("Отключить сервер")) } })
                }
            }
            StudioGroup(tr("Язык")) { Choices(tr("Язык интерфейса"), AppLanguage.entries, s.language, { tr(it.title) }, "lang", s::chooseLanguage) }
        }
        SettingsPage.about -> StudioGroup("Nocturne Player") {
            Text(tr("Версия {version}", "version" to BuildConfig.VERSION_NAME))
            Text(tr("Обновления ставятся поверх установленной версии — настройки, загрузки и вход на сервер остаются."), color = Muted)
            Button(onClick = { vm.checkForAppUpdate(manual = true) }, enabled = !vm.checkingForAppUpdate) {
                Text(tr(if (vm.checkingForAppUpdate) "Проверка…" else "Проверить"))
            }
            vm.appUpdate?.let { Text(tr("Доступна версия {version}", "version" to it.versionName), color = MaterialTheme.colorScheme.primary) }
            vm.notice?.let { Text(it, Modifier.semantics { liveRegion = LiveRegionMode.Polite }, color = Muted) }
        }
    }
}

@Composable private fun EqualizerSettings(s: Settings) {
    StudioGroup(tr("Эквалайзер")) {
        ToggleRow(tr("Включить эквалайзер"), s.equalizerEnabled, s::enableEqualizer, tag = "eq_on")
        val preset = Settings.EQ_PRESETS.entries.firstOrNull { it.value == s.equalizerGains }?.key
        Choices(tr("Пресет"), Settings.EQ_PRESETS.keys.toList(), preset.orEmpty(), { tr(it) }, "eq_preset") {
            s.saveEqualizerGains(Settings.EQ_PRESETS.getValue(it))
            s.enableEqualizer(true)
        }
        if (preset == null) Text(tr("Вручную"), color = Muted)
    }
    StudioGroup(tr("Полосы частот")) {
        val format = NumberFormat.getNumberInstance(appLocale()).apply { maximumFractionDigits = 1 }
        Settings.EQ_BANDS.forEachIndexed { index, hz ->
            val frequency = if (hz < 1000) tr("{n} Гц", "n" to hz) else tr("{n} кГц", "n" to format.format(hz / 1000f))
            val gain = s.equalizerGains[index]
            val level = tr("{n} дБ", "n" to (if (gain > 0) "+" else "") + format.format(gain))
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(frequency, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
                Text(level, style = MaterialTheme.typography.labelLarge, color = Muted)
            }
            Slider(value = gain, onValueChange = { value -> s.saveEqualizerGains(s.equalizerGains.toMutableList().also { it[index] = value }) },
                valueRange = -12f..12f, steps = 47, enabled = s.equalizerEnabled,
                modifier = Modifier.fillMaxWidth().testTag("eq_band_$hz").semantics { contentDescription = frequency; stateDescription = level })
        }
    }
}
