package app.nocturne.music

import android.content.ClipData
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.graphics.Canvas as BitmapCanvas
import android.graphics.Paint
import android.graphics.Typeface
import android.os.SystemClock
import android.text.TextPaint
import android.text.TextUtils
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.FileProvider
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import app.nocturne.core.*
import java.io.File
import java.time.Duration
import java.time.Instant
import java.time.ZoneOffset
import java.time.Month
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.time.format.TextStyle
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
    if (LocalRecapYear.current == null) return
    val open = LocalOpenRecap.current
    val tint = MaterialTheme.colorScheme.primary
    Row(Modifier.fillMaxWidth().clip(rounded(16))
        .background(Brush.horizontalGradient(listOf(LocalPalette.current.raised, Surface)))
        .testTag(tag).clickable(onClick = open).padding(16.dp),
        horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.Album, null, Modifier.size(38.dp), tint = tint)
        Column(Modifier.weight(1f)) {
            Text(tr("Мой год в музыке"), style = MaterialTheme.typography.titleLarge, fontFamily = ListeningMono)
            Text(tr("Треки и исполнители года"), color = Muted)
        }
        Icon(Icons.Rounded.ChevronRight, null, tint = tint)
    }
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
        SystemBarIcons()
        Surface(Modifier.fillMaxSize().testTag("recap_root"), color = Background) {
            Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing).padding(horizontal = 16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Row(Modifier.widthIn(max = 680.dp).fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    IconButton(onClick = close) { Icon(Icons.AutoMirrored.Rounded.ArrowBack,tr("Назад")) }
                    Text(tr("Мой год в музыке"),Modifier.weight(1f),fontFamily = ListeningMono,style = MaterialTheme.typography.titleLarge)
                }
                key(year,page) {
                    Column(Modifier.widthIn(max = 680.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(vertical = 8.dp),
                        verticalArrangement = Arrangement.spacedBy(14.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            IconButton({ year-- },enabled = year > if (api == null) firstYear else 1970) { Icon(Icons.Rounded.ChevronLeft,tr("Предыдущий год")) }
                            Text(year.toString(),fontFamily = ListeningMono,style = MaterialTheme.typography.headlineMedium)
                            IconButton({ year++ },enabled = year < seasonYear) { Icon(Icons.Rounded.ChevronRight,tr("Следующий год")) }
                        }
                        if (api != null) {
                            Text(tr(if (data?.imported == true) "На устройстве и в Navidrome" else "По истории на этом устройстве"),color = Muted)
                            OutlinedButton(onClick = { if (request == completed) { request++; saved = false } }, enabled = !loading && !vm.offline, modifier = Modifier.testTag("recap_sync")) {
                                Text(tr(if (data?.imported == true) "Обновить историю Navidrome" else "Добавить историю Navidrome"))
                            }
                        } else Text(tr("По истории на этом устройстве"),color = Muted)
                        if (loading) LinearProgressIndicator(Modifier.fillMaxWidth())
                        if (failure) Text(tr("Не удалось прочитать историю. Для истории сервера нужен Navidrome 0.64 или новее."),color = Muted)
                        val view = data
                        if (view != null) {
                            val report = view.report
                            if (report.first == null) {
                                Text(tr("Пока нет прослушиваний за этот год"), style = MaterialTheme.typography.titleLarge)
                                Text(tr("Слушай музыку в Nocturne. Итоги начнут появляться здесь."),color = Muted)
                            } else {
                                val format = DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(appLocale())
                                Text(listOfNotNull(report.first,report.last).distinct().joinToString(" – ") { it.format(format) },color = Muted)
                                Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                    listOf("Трек года","По месяцам","Плейлист").forEachIndexed { index, label ->
                                        FilterChip(selected = page == index,onClick = { page = index },label = { Text(tr(label)) }, modifier = Modifier.testTag("recap_page_$index"))
                                    }
                                }
                                val top = report.tracks.firstOrNull()
                                val song = top?.let { view.songs[it.id] }
                                val savedTracks = report.tracks.mapNotNull { view.songs[it.id] }.filter { !isLocalId(it.id) || vm.isPlayable(it) }
                                val available = savedTracks.filter(vm::isPlayable)
                                when (page) {
                                    0 -> {
                                        if (top != null) {
                                            Row(horizontalArrangement = Arrangement.spacedBy(14.dp),verticalAlignment = Alignment.CenterVertically) {
                                                Box(Modifier.size(108.dp), contentAlignment = Alignment.Center) {
                                                    Canvas(Modifier.fillMaxSize()) {
                                                        drawCircle(Color(0xFF15161C))
                                                        for (i in 10..21) drawCircle(Color(0xFF4A4D60), size.minDimension * i / 44f, style = Stroke(1.dp.toPx()))
                                                    }
                                                    if (song?.coverArt != null) Cover(song.coverArt,vm.client,Modifier.size(46.dp).clip(CircleShape))
                                                    else Icon(Icons.Rounded.Album,null,Modifier.size(44.dp),tint = MaterialTheme.colorScheme.primary)
                                                }
                                                Column(Modifier.weight(1f)) {
                                                    Text(song?.title ?: tr("Трек недоступен"),Modifier.semantics { heading() },style = MaterialTheme.typography.headlineSmall)
                                                    song?.let { Text(tr(it.artist),color = Muted) }
                                                    Text(tr("Прослушиваний: {n}","n" to top.count))
                                                }
                                            }
                                            if (song != null && vm.isPlayable(song)) Button({ vm.play(listOf(song)) }) { Text(tr("Слушать")) }
                                        } else Text(tr("Трек появится после половины записи или четырёх минут воспроизведения."))
                                        Text(tr("Дней с музыкой: {n}","n" to report.days))
                                        if (report.measuredMillis > 0) Text(tr("Минут на этом устройстве: {n}","n" to listenMinutes(report.measuredMillis)))
                                        if (report.artist != null) Text(tr("Исполнитель года: {artist}","artist" to report.artist))
                                    }
                                    1 -> {
                                        if (report.months.isEmpty()) Text(tr("Месяцы появятся после первого засчитанного трека."))
                                        report.months.maxWithOrNull(compareBy<RecapMonth> { it.count }.thenBy { it.number })?.let { month ->
                                            Text(tr("Самый активный месяц: {month}", "month" to Month.of(month.number).getDisplayName(TextStyle.FULL_STANDALONE,appLocale())),
                                                style = MaterialTheme.typography.titleMedium)
                                        }
                                        for (month in report.months) {
                                            val item = view.songs[month.leader.id]
                                            Row(Modifier.fillMaxWidth().clip(rounded(12)).background(Surface)
                                                .clickable(enabled = item != null && vm.isPlayable(item)) { item?.let { vm.play(listOf(it)) } }.padding(14.dp),
                                                verticalAlignment = Alignment.CenterVertically) {
                                                Column(Modifier.weight(1f)) {
                                                    Text(Month.of(month.number).getDisplayName(TextStyle.FULL_STANDALONE,appLocale()), fontFamily = ListeningMono)
                                                    Text(item?.title ?: tr("Трек недоступен"), color = Muted)
                                                }
                                                Text(month.count.toString())
                                                if (item != null && vm.isPlayable(item)) Icon(Icons.Rounded.PlayArrow,tr("Слушать"))
                                            }
                                        }
                                    }
                                    2 -> {
                                        Text(tr("Мой {year}","year" to year),fontFamily = ListeningMono,style = MaterialTheme.typography.headlineSmall)
                                        if (available.isNotEmpty()) {
                                            Button({ vm.play(available) },modifier = Modifier.testTag("recap_play")) { Text(tr("Слушать")) }
                                        }
                                        if (savedTracks.isNotEmpty()) {
                                            OutlinedButton({
                                                if (canExport(view)) { vm.saveRecap(year,savedTracks); saved = true }
                                            }, enabled = canExport(view), modifier = Modifier.testTag("recap_save")) {
                                                Text(tr(if (saved) "Плейлист сохранён на устройстве" else "Сохранить плейлист"))
                                            }
                                        }
                                        if (report.tracks.isEmpty()) Text(tr("В плейлисте появятся твои самые прослушиваемые треки."))
                                        for ((index, ranked) in report.tracks.take(previewSize).withIndex()) {
                                            val track = view.songs[ranked.id]
                                            Row(Modifier.fillMaxWidth().clickable(enabled = track != null && vm.isPlayable(track)) {
                                                track?.let { vm.play(available,available.indexOf(it).coerceAtLeast(0)) }
                                            }.padding(vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                                Text((index + 1).toString(),color = Muted)
                                                Text(track?.title ?: tr("Трек недоступен"),Modifier.weight(1f))
                                                Text(ranked.count.toString())
                                            }
                                        }
                                        if (report.tracks.size > previewSize) TextButton({ previewSize += 50 }) { Text(tr("Показать ещё")) }
                                    }
                                }
                                if (top != null) {
                                    HorizontalDivider(color = LocalPalette.current.line)
                                    OutlinedButton({ if (canExport(view)) scope.launch {
                                        try { shareRecap(context,report,song,view.imported); shareError = false }
                                        catch (cancelled: CancellationException) { throw cancelled }
                                        catch (_: Exception) { shareError = true }
                                    } }, enabled = canExport(view), modifier = Modifier.testTag("recap_share")) { Text(tr("Поделиться карточкой")) }
                                    if (shareError) Text(tr("Не удалось создать карточку."), color = Muted)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

private fun listenMinutes(millis: Long) = if (millis < 60_000) "<1" else (millis / 60_000).toString()

private suspend fun shareRecap(context: Context, report: YearRecap, song: Song?, includesServer: Boolean) {
    val folder = File(context.cacheDir,"year-in-music")
    val title = tr("Мой год в музыке")
    val track = song?.title ?: tr("Трек недоступен")
    val artist = song?.let { tr(it.artist) }.orEmpty()
    val stats = tr("Прослушиваний: {n}","n" to report.plays) + "   ·   " + tr("Дней с музыкой: {n}", "n" to report.days)
    val format = DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(appLocale())
    val dates = listOfNotNull(report.first, report.last).distinct().joinToString(" – ") { it.format(format) }
    val source = tr(if (includesServer) "На устройстве и в Navidrome" else "По истории на этом устройстве")
    val time = if (report.measuredMillis > 0) tr("Минут на этом устройстве: {n}","n" to listenMinutes(report.measuredMillis)) else null
    val artists = report.artists?.let { tr("Исполнителей: {n}","n" to it) }
    val art = withContext(Dispatchers.IO) {
        folder.mkdirs()
        folder.listFiles()?.filter { it.lastModified() < System.currentTimeMillis() - 86_400_000 }?.forEach { it.delete() }
        val bitmap = Bitmap.createBitmap(1080,1920,Bitmap.Config.ARGB_8888)
        try {
            val canvas = BitmapCanvas(bitmap)
            canvas.drawColor(0xFF101218.toInt())
            val paint = Paint(Paint.ANTI_ALIAS_FLAG)
            paint.style = Paint.Style.STROKE
            for (r in 180..760 step 9) {
                paint.color = if (r % 27 == 0) 0xFF424B63.toInt() else 0xFF292E3A.toInt()
                paint.strokeWidth = 2f
                canvas.drawCircle(1040f,800f,r.toFloat(),paint)
            }
            paint.style = Paint.Style.FILL; paint.color = 0xFF96A6FF.toInt()
            canvas.drawCircle(1040f,800f,174f,paint)
            fun line(value: String,y: Float,size: Float,color: Int,mono: Boolean = false) {
                val text = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                    this.color = color; textSize = size
                    typeface = if (mono) Typeface.MONOSPACE else Typeface.create(Typeface.SANS_SERIF,Typeface.BOLD)
                }
                val fitted = TextUtils.ellipsize(value,text,948f,TextUtils.TruncateAt.END).toString()
                canvas.drawText(fitted,66f,y,text)
            }
            val white = android.graphics.Color.WHITE
            val indigo = 0xFFAFBBFF.toInt()
            line("Nocturne Player",125f,49f,white,true)
            line(title,290f,90f,white)
            line(report.year.toString(),449f,142f,indigo,true)
            line(tr("Трек года"),1380f,52f,indigo,true)
            line(track,1512f,94f,white)
            line(artist,1614f,56f,white)
            line(stats,1710f,38f,indigo,true)
            line(listOfNotNull(time,artists).joinToString("   ·   "),1774f,36f,white,true)
            line(dates,1833f,32f,white,true)
            line(source,1885f,30f,indigo,true)
            val temp = File.createTempFile("Nocturne-${report.year}-", ".part", folder)
            try {
                temp.outputStream().use { check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)) }
                File(folder, temp.nameWithoutExtension + ".png").also { check(temp.renameTo(it)) }
            } finally { temp.delete() }
        } finally { bitmap.recycle() }
    }
    val uri = FileProvider.getUriForFile(context,context.packageName + ".recap",art)
    val share = Intent(Intent.ACTION_SEND).setType("image/png").putExtra(Intent.EXTRA_STREAM,uri)
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION).apply { clipData = ClipData.newRawUri("Nocturne",uri) }
    context.startActivity(Intent.createChooser(share,tr("Поделиться карточкой")))
}
