package app.nocturne.music

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.SystemClock
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import app.nocturne.core.*
import java.time.Duration
import java.time.Instant
import java.time.ZoneOffset
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlinx.coroutines.*

internal val LocalRecapYear = compositionLocalOf<Int?> { null }
private val LocalOpenRecap = compositionLocalOf<() -> Unit> { {} }
private val appSeasonClock = RecapSeasonClock(SystemClock::elapsedRealtime)
private enum class SeasonPage { idle, checking, open, outsideSeason, offline }

@Composable internal fun RecapSeasonProvider(
    vm: MusicViewModel,
    clock: RecapSeasonClock = appSeasonClock,
    wallTime: () -> Instant = Instant::now,
    content: @Composable () -> Unit,
) {
    // После поворота продолжаем открытые итоги. В новом процессе образца времени уже нет.
    val pageSaver = remember(clock) { Saver<SeasonPage, Boolean>(
        save = { it == SeasonPage.open },
        restore = { if (it && clock.cached()?.year != null) SeasonPage.open else SeasonPage.idle },
    ) }
    var page by rememberSaveable(stateSaver = pageSaver) { mutableStateOf(SeasonPage.idle) }
    var sample by remember(clock) { mutableStateOf(clock.cached()) }
    val readWall by rememberUpdatedState(wallTime)
    var wall by remember { mutableStateOf(readWall()) }
    val context = LocalContext.current
    fun refresh() {
        sample = clock.cached()
        wall = readWall()
        if (page == SeasonPage.open && sample?.year == null) page = SeasonPage.idle
    }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { refresh() }
    DisposableEffect(clock, context) {
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) = refresh()
        }
        val filter = IntentFilter(Intent.ACTION_DATE_CHANGED).apply {
            addAction(Intent.ACTION_TIME_CHANGED)
            addAction(Intent.ACTION_TIMEZONE_CHANGED)
        }
        ContextCompat.registerReceiver(context, receiver, filter, ContextCompat.RECEIVER_NOT_EXPORTED)
        onDispose { context.unregisterReceiver(receiver) }
    }
    val utcDay = wall.atZone(ZoneOffset.UTC).toLocalDate()
    LaunchedEffect(sample, wall, clock) {
        // Полночь UTC может не совпадать с системным уведомлением о смене местной даты.
        val nextMidnight = utcDay.plusDays(1).atStartOfDay(ZoneOffset.UTC)
        val wait = sample?.let { it.until - clock.elapsedMillis() } ?: Duration.between(wall, nextMidnight).toMillis()
        delay(wait.coerceAtLeast(1L))
        refresh()
    }
    LaunchedEffect(page, clock) {
        if (page != SeasonPage.checking) return@LaunchedEffect
        try {
            val result = clock.verify()
            refresh()
            page = if (result?.year != null && sample?.year == result.year) SeasonPage.open else SeasonPage.outsideSeason
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            page = SeasonPage.offline
        }
    }
    val preview = if (sample == null) YearRecap.seasonYear(utcDay) else sample?.year
    fun openRecap() {
        refresh()
        page = when {
            sample == null -> SeasonPage.checking
            sample?.year == null -> SeasonPage.outsideSeason
            else -> SeasonPage.open
        }
    }
    CompositionLocalProvider(LocalRecapYear provides preview, LocalOpenRecap provides ::openRecap) { content() }
    val close = { page = SeasonPage.idle }
    when (page) {
        SeasonPage.open -> clock.cached()?.year?.let { year ->
            key(vm.client, vm.onDeviceOnly, year) { RecapScreen(vm, year, close) }
        }
        SeasonPage.checking, SeasonPage.offline, SeasonPage.outsideSeason -> {
            val offerRetry = page == SeasonPage.offline
            AlertDialog(onDismissRequest = close, modifier = Modifier.testTag("recap_check"),
                title = { Text(tr("Мой год в музыке")) },
                text = {
                    when (page) {
                        SeasonPage.checking -> Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            CircularProgressIndicator(Modifier.size(20.dp))
                            Text(tr("Проверяем дату…"))
                        }
                        SeasonPage.offline -> Text(tr("Для проверки даты нужен интернет. Проверь подключение и попробуй ещё раз."))
                        else -> Text(tr("Итоги доступны с 1 по 31 декабря по UTC."))
                    }
                },
                confirmButton = { TextButton(onClick = { if (offerRetry) page = SeasonPage.checking else close() }) {
                    Text(tr(if (offerRetry) "Повторить" else "Закрыть"))
                } },
                dismissButton = { if (offerRetry) TextButton(onClick = close) { Text(tr("Закрыть")) } })
        }
        SeasonPage.idle -> Unit
    }
}

@Composable internal fun RecapEntry(tag: String = "recap_entry") {
    val year = LocalRecapYear.current ?: return
    RecapInvitation(year, LocalOpenRecap.current, Modifier.testTag(tag))
}

private data class RecapViewData(
    val report: YearRecap, val songs: Map<String,Song>, val imported: Boolean,
)

private suspend fun recapData(vm: MusicViewModel, journal: RecapJournal, year: Int, zone: ZoneId,
                              remoteClient: RecapRemote?, refresh: Boolean): RecapViewData {
    val account = vm.recapOwner
    val knownSongs = vm.local + vm.downloaded + vm.starred + vm.recentSongs + vm.playback.queue
    val local = journal.listens(account, year, zone)
    val fetched = if (refresh && remoteClient != null && account != null) {
        remoteClient.plays(year, zone)
    } else account?.let { journal.remote(it, year, zone) }
    val ids = fetched.orEmpty().mapTo(mutableSetOf()) { it.songId }
    val cached = if (account != null) journal.metadata(account, ids) else emptyMap()
    val names = (cached + local.associate { it.song.id to it.song } + knownSongs.associateBy { it.id }).toMutableMap()
    if (refresh && remoteClient != null && account != null && fetched != null) {
        val missing = ids.filterNot(names::containsKey).toSet()
        val found = remoteClient.songs(missing)
        names.putAll(found)
        journal.cache(account, names.values.filter { !isLocalId(it.id) && it.id in ids })
        journal.storeRemote(account, year, zone, fetched)
    }
    val report = withContext(Dispatchers.Default) { YearRecap.build(year, zone, account, local, fetched.orEmpty(), names) }
    return RecapViewData(report, names, fetched != null)
}

@Composable private fun RecapScreen(vm: MusicViewModel, seasonYear: Int, close: () -> Unit) {
    val context = LocalContext.current
    val journal = remember { RecapJournal.get(context) }
    val zone = ZoneId.systemDefault()
    val api = remember(vm.client) { vm.client?.let { RecapRemote(it.credentials) } }
    var year by rememberSaveable { mutableIntStateOf(seasonYear) }
    var page by rememberSaveable(year) { mutableIntStateOf(0) }
    var firstYear by remember { mutableIntStateOf(year) }
    var data by remember(year, vm.recapOwner) { mutableStateOf<RecapViewData?>(null) }
    var request by remember(year, api, vm.offline) { mutableIntStateOf(0) }
    var completed by remember(year, api, vm.offline) { mutableIntStateOf(-1) }
    val revision = request
    val loading = revision != completed
    fun canExport(view: RecapViewData) = request == completed && data === view && year == view.report.year
    var failure by remember(year) { mutableStateOf(false) }
    var previewSize by rememberSaveable(year) { mutableIntStateOf(50) }
    var saved by remember(year,vm.recapOwner) { mutableStateOf(false) }
    var shareError by remember(year) { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(year, revision, api, vm.offline) {
        failure = false
        try {
            firstYear = journal.firstYear(vm.recapOwner,zone) ?: seasonYear
            data = recapData(vm,journal,year,zone,api,false)
            if (revision > 0 && !vm.offline) data = recapData(vm,journal,year,zone,api,true)
        } catch (cancelled: CancellationException) { throw cancelled }
        catch (_: Exception) { failure = true }
        // Отмена при смене года или аккаунта оставляет новый запрос незавершённым.
        completed = revision
    }
    Dialog(onDismissRequest = close, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        SystemBarIcons(dark = true)
        Surface(Modifier.fillMaxSize().testTag("recap_root"), color = RecapInk, contentColor = Color.White) {
            Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing).padding(horizontal = 16.dp),
                horizontalAlignment = Alignment.CenterHorizontally) {
                val width = Modifier.widthIn(max = 780.dp).fillMaxWidth()
                RecapToolbar(year, year > (if (api == null) firstYear else 1970), year < seasonYear, close,
                    previous = { year-- }, next = { year++ }, modifier = width)
                val view = data
                val report = view?.report
                val top = report?.tracks?.firstOrNull()
                val song = top?.let { view.songs[it.id] }
                val artwork = rememberRecapCover(song?.coverArt, vm)
                key(year, page) {
                    Column(width.verticalScroll(rememberScrollState()).padding(bottom = 24.dp),
                        verticalArrangement = Arrangement.spacedBy(14.dp)) {
                        if (report?.first != null) RecapChapters(page) { page = it }
                        if (loading) LinearProgressIndicator(Modifier.fillMaxWidth(), color = RecapAccent, trackColor = RecapRaised)
                        if (view != null && report != null) {
                            if (report.first == null) {
                                RecapEmpty(year)
                            } else {
                                val savedTracks = report.tracks.mapNotNull { view.songs[it.id] }
                                    .filter { !isLocalId(it.id) || vm.isPlayable(it) }
                                val available = savedTracks.filter(vm::isPlayable)
                                val playTop = song?.takeIf(vm::isPlayable)?.let { track -> { vm.play(listOf(track)) } }
                                when (page) {
                                    0 -> RecapTrackChapter(report, song, artwork, playTop)
                                    1 -> RecapMonthsChapter(report, view.songs, vm::isPlayable) { vm.play(listOf(it)) }
                                    2 -> {
                                        val covers = report.tracks.mapNotNull { view.songs[it.id]?.coverArt }
                                            .distinct().filter { it != song?.coverArt }.take(2)
                                        val sleeves = listOfNotNull(artwork) + covers.mapNotNull { id ->
                                            key(id) { rememberRecapCover(id, vm) }
                                        }
                                        RecapPlaylistChapter(report, view.songs, sleeves, savedTracks.isNotEmpty(),
                                            available.isNotEmpty(), canExport(view), saved, previewSize,
                                            play = { vm.play(available) }, save = {
                                                if (canExport(view)) { vm.saveRecap(year, savedTracks); saved = true }
                                            }, playable = vm::isPlayable, startAt = { track ->
                                                vm.play(available, available.indexOf(track).coerceAtLeast(0))
                                            }, more = { previewSize += 50 })
                                    }
                                }
                                if (top != null) {
                                    OutlinedButton(onClick = { if (canExport(view)) scope.launch {
                                        try { shareRecap(context, report, song, artwork, view.imported); shareError = false }
                                        catch (cancelled: CancellationException) { throw cancelled }
                                        catch (_: Exception) { shareError = true }
                                    } }, enabled = canExport(view), modifier = Modifier.fillMaxWidth().testTag("recap_share"),
                                        colors = ButtonDefaults.outlinedButtonColors(contentColor = RecapAccent)) {
                                        Icon(Icons.Rounded.Share, null, Modifier.size(18.dp))
                                        Spacer(Modifier.width(8.dp))
                                        Text(tr("Поделиться карточкой"))
                                    }
                                    if (shareError) Text(tr("Не удалось создать карточку."), color = RecapMuted)
                                }
                            }
                        }
                        HorizontalDivider(color = RecapLine)
                        val source = tr(if (view?.imported == true) "На устройстве и в Navidrome" else "По истории на этом устройстве")
                        Text(source, color = RecapMuted, style = MaterialTheme.typography.bodyMedium)
                        if (api != null) {
                            OutlinedButton(onClick = { if (request == completed) { request++; saved = false } },
                                enabled = !loading && !vm.offline, modifier = Modifier.testTag("recap_sync"),
                                colors = ButtonDefaults.outlinedButtonColors(contentColor = RecapAccent)) {
                                Text(tr(if (view?.imported == true) "Обновить историю Navidrome" else "Добавить историю Navidrome"))
                            }
                        }
                        if (failure) Text(tr("Не удалось прочитать историю. Для истории сервера нужен Navidrome 0.64 или новее."), color = RecapMuted)
                        if (report?.first != null) {
                            val format = DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(appLocale())
                            val range = listOfNotNull(report.first, report.last).distinct().joinToString(" – ") { it.format(format) }
                            Text(range, color = RecapMuted, fontFamily = ListeningMono, style = MaterialTheme.typography.labelMedium)
                        }
                    }
                }
            }
        }
    }
}

internal fun listenMinutes(millis: Long) = if (millis < 60_000) "<1" else (millis / 60_000).toString()
