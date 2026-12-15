package app.nocturne.music

import android.graphics.Bitmap
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.ArrowForward
import androidx.compose.material.icons.automirrored.rounded.PlaylistAdd
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.graphics.drawable.toBitmap
import app.nocturne.core.Song
import app.nocturne.core.YearRecap
import coil.imageLoader
import coil.request.CachePolicy
import coil.request.ImageRequest
import coil.request.SuccessResult
import java.time.Month
import java.time.format.TextStyle

internal val RecapInk = Color(0xFF0A0D1D)
internal val RecapRaised = Color(0xFF181F3A)
internal val RecapMuted = Color(0xFFBEC5DF)
internal val RecapAccent = Color(0xFFB4C0FF)
internal val RecapLine = Color(0xFF373F5A)
private val Paper = Color(0xFFDCE0FF)
private val SleeveShape = RoundedCornerShape(20.dp)

internal fun recapArtistName(artist: String?): String? = when {
    artist.isNullOrBlank() -> null
    artist == "Неизвестный исполнитель" -> tr("Неизвестный исполнитель")
    else -> artist
}

@Composable internal fun rememberRecapCover(id: String?, vm: MusicViewModel): Bitmap? {
    val context = LocalContext.current
    val source = remember(id, vm.client, vm.coverFiles) { demoCoverResource(id) ?: coverSource(id, vm.client, vm.coverFiles) }
    return key(source, vm.offline) {
        produceState<Bitmap?>(null) {
            if (source == null) return@produceState
            val request = ImageRequest.Builder(context).data(source).size(512).allowHardware(false)
                .diskCachePolicy(CachePolicy.DISABLED)
                .networkCachePolicy(if (vm.offline) CachePolicy.DISABLED else CachePolicy.ENABLED).build()
            value = (context.imageLoader.execute(request) as? SuccessResult)?.drawable?.toBitmap()
        }.value
    }
}

@Composable private fun Signal(modifier: Modifier = Modifier) {
    Image(painterResource(R.drawable.recap_signal), null, modifier, contentScale = ContentScale.Crop)
}

@Composable private fun Kicker(text: String, modifier: Modifier = Modifier, color: Color = RecapAccent) {
    Text(text.uppercase(appLocale()), modifier, color = color, fontFamily = ListeningMono,
        fontWeight = FontWeight.SemiBold, fontSize = 12.sp, lineHeight = 17.sp, letterSpacing = 1.sp)
}

@Composable private fun Headline(text: String, modifier: Modifier = Modifier, compact: Boolean = false, color: Color = Color.White) {
    Text(text, modifier.semantics { heading() }, color = color, fontFamily = FontFamily.SansSerif,
        fontWeight = FontWeight.ExtraBold, fontSize = if (compact) 32.sp else 40.sp,
        lineHeight = if (compact) 35.sp else 42.sp, letterSpacing = (-1.3).sp)
}

@Composable internal fun RecapInvitation(year: Int, open: () -> Unit, modifier: Modifier = Modifier) {
    Box(modifier.fillMaxWidth().clip(SleeveShape).background(RecapInk).clickable(role = Role.Button, onClick = open)) {
        Signal(Modifier.matchParentSize())
        Box(Modifier.matchParentSize().background(Brush.horizontalGradient(listOf(RecapInk.copy(alpha=.97f), RecapInk.copy(alpha=.72f), Color.Transparent))))
        Row(Modifier.fillMaxWidth().heightIn(min = 132.dp).padding(20.dp), verticalAlignment = Alignment.Bottom,
            horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Kicker(year.toString())
                Headline(tr("Мой год в музыке"), compact = true)
            }
            Box(Modifier.size(42.dp).clip(CircleShape).background(Paper), contentAlignment = Alignment.Center) {
                Icon(Icons.AutoMirrored.Rounded.ArrowForward, null, tint = RecapInk)
            }
        }
    }
}

@Composable internal fun RecapToolbar(year: Int, earlier: Boolean, later: Boolean, close: () -> Unit,
                                      previous: () -> Unit, next: () -> Unit, modifier: Modifier = Modifier) {
    val title = @Composable {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = close) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, tr("Назад")) }
            Text(tr("Мой год в музыке"), color = Color.White, fontWeight = FontWeight.SemiBold,
                fontFamily = FontFamily.SansSerif, style = MaterialTheme.typography.titleMedium)
        }
    }
    val years = @Composable {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = previous, enabled = earlier) { Icon(Icons.Rounded.ChevronLeft, tr("Предыдущий год"), tint = if (earlier) RecapAccent else RecapLine) }
            Text(year.toString(), color = RecapAccent, fontFamily = ListeningMono, fontWeight = FontWeight.SemiBold)
            IconButton(onClick = next, enabled = later) { Icon(Icons.Rounded.ChevronRight, tr("Следующий год"), tint = if (later) RecapAccent else RecapLine) }
        }
    }
    BoxWithConstraints(modifier) {
        if (LocalDensity.current.fontScale > 1.3f || maxWidth < 335.dp) {
            Column { title(); years() }
        } else Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween) { title(); years() }
    }
}

@Composable internal fun RecapChapters(page: Int, select: (Int) -> Unit) {
    BoxWithConstraints(Modifier.fillMaxWidth().testTag("recap_chapters")) {
        val spread = maxWidth.value >= 320 * LocalDensity.current.fontScale
        Row((if (spread) Modifier.fillMaxWidth() else Modifier.horizontalScroll(rememberScrollState())).selectableGroup(),
            horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            listOf("Трек", "Месяцы", "Плейлист").forEachIndexed { index, text ->
                val selected = index == page
                val state = tr("Глава {n} из 3", "n" to index + 1)
                Surface(modifier = if (spread) Modifier.weight(1f) else Modifier, shape = RoundedCornerShape(12.dp),
                    color = if (selected) Paper else RecapRaised, contentColor = if (selected) RecapInk else RecapMuted) {
                    Row(Modifier.testTag("recap_page_$index").selectable(selected, role = Role.Tab) { select(index) }
                        .semantics { stateDescription = state }.heightIn(min = 48.dp).padding(horizontal = 10.dp),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally)) {
                        Text("0${index + 1}", Modifier.clearAndSetSemantics {}, fontFamily = ListeningMono, style = MaterialTheme.typography.labelSmall)
                        Text(tr(text), style = MaterialTheme.typography.labelLarge)
                    }
                }
            }
        }
    }
}

@Composable internal fun RecapEmpty(year: Int) {
    Box(Modifier.fillMaxWidth().clip(SleeveShape).background(RecapRaised)) {
        Signal(Modifier.matchParentSize())
        Box(Modifier.matchParentSize().background(Brush.verticalGradient(listOf(RecapInk.copy(alpha=.08f), RecapInk.copy(alpha=.97f)))))
        Column(Modifier.fillMaxWidth().padding(24.dp)) {
            Spacer(Modifier.height(94.dp))
            Kicker(tr("Мой {year}", "year" to year))
            Spacer(Modifier.height(8.dp))
            Headline(tr("Пока нет прослушиваний за этот год"), compact = true)
            Spacer(Modifier.height(12.dp))
            Text(tr("Слушай музыку в Nocturne. Итоги начнут появляться здесь."), color = RecapMuted)
        }
    }
}

@Composable private fun AlbumTile(cover: Bitmap?, size: androidx.compose.ui.unit.Dp) {
    val shape = RoundedCornerShape(7.dp)
    Box(Modifier.size(size).clip(shape).background(RecapRaised).border(1.dp, Color.White.copy(alpha=.26f), shape),
        contentAlignment = Alignment.Center) {
        if (cover != null) Image(cover.asImageBitmap(), null, Modifier.fillMaxSize().testTag("recap_album_art"), contentScale = ContentScale.Crop)
        else Icon(Icons.Rounded.Album, null, Modifier.fillMaxSize(.5f), tint = RecapAccent)
    }
}

@Composable internal fun RecapTrackChapter(report: YearRecap, song: Song?, cover: Bitmap?, play: (() -> Unit)?) {
    val top = report.tracks.firstOrNull()
    BoxWithConstraints(Modifier.fillMaxWidth().clip(SleeveShape).background(RecapRaised)) {
        val wide = maxWidth >= 600.dp && LocalDensity.current.fontScale < 1.5f
        val compactScrim = Brush.verticalGradient(0f to RecapInk.copy(alpha=.04f),
            .40f to RecapInk.copy(alpha=.13f), .68f to RecapInk.copy(alpha=.87f), 1f to RecapInk)
        val wideScrim = Brush.horizontalGradient(listOf(RecapInk.copy(alpha=.97f), RecapInk.copy(alpha=.80f), Color.Transparent))
        Signal(Modifier.matchParentSize())
        Box(Modifier.matchParentSize().background(if (wide) wideScrim else compactScrim))
        Row(Modifier.fillMaxWidth().padding(if (wide) 32.dp else 22.dp),
            verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(22.dp)) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Kicker(tr("Трек года"), Modifier.background(RecapInk, CircleShape).padding(horizontal = 10.dp, vertical = 5.dp), color = Paper)
                Spacer(Modifier.height(if (wide) 18.dp else 64.dp))
                if (top != null) {
                    if (!wide) AlbumTile(cover, 96.dp)
                    Headline(song?.title ?: tr("Трек недоступен"))
                    recapArtistName(song?.artist)?.let { Text(it, color = RecapMuted,
                        style = MaterialTheme.typography.titleMedium, fontFamily = FontFamily.SansSerif) }
                    if (play != null) RecapPlay(play)
                } else {
                    Text(tr("Трек появится после половины записи или четырёх минут воспроизведения."), color = Paper,
                        style = MaterialTheme.typography.titleLarge, fontFamily = FontFamily.SansSerif)
                }
            }
            if (wide && top != null) AlbumTile(cover, 140.dp)
        }
    }
    if (top != null || report.measuredMillis > 0) {
        val metrics = buildList {
            if (top != null) add(Triple(top.count.toString(), RecapMeasure.TrackPlays.label(top.count), tr("Прослушиваний: {n}","n" to top.count)))
            if (report.days > 0) add(Triple(report.days.toString(), RecapMeasure.Days.label(report.days), tr("Дней с музыкой: {n}","n" to report.days)))
            if (report.measuredMillis > 0) add(Triple(listenMinutes(report.measuredMillis), tr("мин на устройстве"), tr("Минут на этом устройстве: {n}","n" to listenMinutes(report.measuredMillis))))
        }
        BoxWithConstraints(Modifier.fillMaxWidth()) {
            val columns = if (LocalDensity.current.fontScale >= 1.6f || maxWidth < 310.dp) 1 else metrics.size
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                metrics.chunked(columns).forEach { row ->
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        for ((value, label, spoken) in row) {
                            Column(Modifier.weight(1f).clearAndSetSemantics { contentDescription = spoken }
                                .background(RecapRaised, RoundedCornerShape(12.dp)).padding(12.dp)) {
                                Text(value, fontFamily = ListeningMono, color = Paper, fontSize = 27.sp, lineHeight = 32.sp)
                                Text(label, color = RecapMuted, style = MaterialTheme.typography.labelMedium)
                            }
                        }
                    }
                }
            }
        }
    }
    report.artist?.let {
        Column(Modifier.fillMaxWidth().padding(horizontal = 4.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Kicker(tr("Исполнитель года"))
            Text(it, color = Color.White, style = MaterialTheme.typography.titleLarge, fontFamily = FontFamily.SansSerif,
                fontWeight = FontWeight.Bold)
        }
    }
}

@Composable private fun RecapPlay(onClick: () -> Unit, modifier: Modifier = Modifier) {
    Button(onClick, modifier, colors = ButtonDefaults.buttonColors(containerColor = Paper, contentColor = RecapInk)) {
        Icon(Icons.Rounded.PlayArrow, null, Modifier.size(19.dp))
        Spacer(Modifier.width(6.dp))
        Text(tr("Слушать"))
    }
}

@Composable internal fun RecapMonthsChapter(report: YearRecap, songs: Map<String, Song>, playable: (Song) -> Boolean, play: (Song) -> Unit) {
    val peak = report.months.maxWithOrNull(compareBy<app.nocturne.core.RecapMonth> { it.count }.thenBy { it.number })
    Column(Modifier.fillMaxWidth().clip(SleeveShape).background(RecapRaised).padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (peak == null) {
            Kicker(tr("По месяцам"))
            Text(tr("Месяцы появятся после первого засчитанного трека."), color = RecapMuted)
        } else {
            Kicker(tr("Самый активный месяц"))
            Headline(Month.of(peak.number).getDisplayName(TextStyle.FULL_STANDALONE,appLocale())
                .replaceFirstChar { it.titlecase(appLocale()) })
            val spoken = "${peak.count} ${RecapMeasure.Plays.label(peak.count)}"
            Text(spoken, color = RecapMuted, style = MaterialTheme.typography.bodyMedium)
            val counts = report.months.associate { it.number to it.count }
            Spacer(Modifier.height(5.dp))
            Row(Modifier.fillMaxWidth().height(75.dp).clearAndSetSemantics {}, verticalAlignment = Alignment.Bottom,
                horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                for (number in 1..12) {
                    val count = counts[number] ?: 0
                    Box(Modifier.weight(1f).height(if (count == 0) 2.dp else (6f + 69f * count / peak.count).dp)
                        .clip(RoundedCornerShape(topStart = 4.dp, topEnd = 4.dp)).background(
                            when { number == peak.number -> Paper; count > 0 -> Color(0xFF7086FF); else -> RecapLine }))
                }
            }
            Row(Modifier.fillMaxWidth().clearAndSetSemantics {}, horizontalArrangement = Arrangement.SpaceBetween) {
                Text(Month.JANUARY.getDisplayName(TextStyle.SHORT_STANDALONE,appLocale()), fontFamily = ListeningMono, color = RecapMuted, style = MaterialTheme.typography.labelSmall)
                Text(Month.DECEMBER.getDisplayName(TextStyle.SHORT_STANDALONE,appLocale()), fontFamily = ListeningMono, color = RecapMuted, style = MaterialTheme.typography.labelSmall)
            }
        }
    }
    report.months.forEach { month ->
        val song = songs[month.leader.id]
        RecapSongRow(month.number.toString().padStart(2,'0'), month.count,
            month = Month.of(month.number).getDisplayName(TextStyle.FULL_STANDALONE,appLocale()),
            title = song?.title ?: tr("Трек недоступен"), enabled = song != null && playable(song)) { song?.let(play) }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable internal fun RecapPlaylistChapter(
    report: YearRecap, songs: Map<String, Song>, covers: List<Bitmap>, canSave: Boolean, canPlay: Boolean,
    canExport: Boolean, saved: Boolean, visible: Int, play: () -> Unit, save: () -> Unit,
    playable: (Song) -> Boolean, startAt: (Song) -> Unit, more: () -> Unit,
) {
    Column(Modifier.fillMaxWidth().clip(SleeveShape).background(Paper).padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        val title = @Composable {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Kicker(tr("Плейлист года"), color = RecapRaised)
                Headline(tr("Мой {year}", "year" to report.year), compact = true, color = RecapInk)
            }
        }
        if (LocalDensity.current.fontScale > 1.5f) {
            RecapStack(covers)
            title()
        } else {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                Box(Modifier.weight(1f)) { title() }
                RecapStack(covers)
            }
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), itemVerticalAlignment = Alignment.CenterVertically) {
            if (canPlay) Button(onClick = play, modifier = Modifier.testTag("recap_play"),
                colors = ButtonDefaults.buttonColors(containerColor = RecapInk, contentColor = Color.White)) {
                Icon(Icons.Rounded.PlayArrow,null,Modifier.size(18.dp)); Spacer(Modifier.width(6.dp)); Text(tr("Слушать"))
            }
            if (canSave) TextButton(onClick = save, enabled = canExport, modifier = Modifier.testTag("recap_save"),
                colors = ButtonDefaults.textButtonColors(contentColor = RecapInk)) {
                Icon(if (saved) Icons.Rounded.Check else Icons.AutoMirrored.Rounded.PlaylistAdd, null, Modifier.size(21.dp))
                Spacer(Modifier.width(6.dp))
                Text(tr(if (saved) "Плейлист сохранён на устройстве" else "Сохранить плейлист"))
            }
        }
    }
    if (report.tracks.isEmpty()) Text(tr("В плейлисте появятся твои самые прослушиваемые треки."), color = RecapMuted)
    report.tracks.take(visible).forEachIndexed { index, rank ->
        val song = songs[rank.id]
        RecapSongRow((index + 1).toString().padStart(2,'0'),rank.count,artist = recapArtistName(song?.artist),
            title = song?.title ?: tr("Трек недоступен"), enabled = song != null && playable(song)) { song?.let(startAt) }
    }
    if (visible < report.tracks.size) TextButton(onClick = more) { Text(tr("Показать ещё"), color = RecapAccent) }
}

@Composable private fun RecapStack(covers: List<Bitmap>) {
    if (covers.isEmpty()) { AlbumTile(null, 76.dp); return }
    Box(Modifier.width((84 + (covers.size - 1) * 13).dp).height(90.dp), contentAlignment = Alignment.CenterStart) {
        for (layer in covers.indices.reversed()) {
            // Первый трек — лицевая сторона стопки. Остальные выглядывают из-за неё справа.
            Box(Modifier.offset(x = (4 + layer * 13).dp).rotate(layer * 6f)) {
                AlbumTile(covers[layer], 76.dp)
            }
        }
    }
}

internal enum class RecapMeasure(private val one: String, private val few: String, private val many: String,
                                 private val single: String, private val plural: String) {
    Plays("прослушивание", "прослушивания", "прослушиваний", "play", "plays"),
    TrackPlays("прослушивание трека", "прослушивания трека", "прослушиваний трека", "track play", "track plays"),
    Days("день с музыкой", "дня с музыкой", "дней с музыкой", "listening day", "listening days"),
    Artists("исполнитель", "исполнителя", "исполнителей", "artist", "artists");

    fun label(value: Int): String {
        if (appLocale().language != "ru") return if (value == 1) single else plural
        return when {
            value % 100 in 11..14 -> many
            value % 10 == 1 -> one
            value % 10 in 2..4 -> few
            else -> many
        }
    }
}

@Composable private fun RecapSongRow(number: String, count: Int, title: String, enabled: Boolean,
                                     month: String? = null, artist: String? = null, click: () -> Unit) {
    Column {
        Row(Modifier.fillMaxWidth().clickable(enabled = enabled, role = Role.Button, onClick = click)
            .padding(vertical = 7.dp, horizontal = 4.dp).heightIn(min = 48.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(number, color = RecapAccent, fontFamily = ListeningMono, style = MaterialTheme.typography.titleMedium)
            Column(Modifier.weight(1f)) {
                if (month != null) Kicker(month)
                Text(title, color = Color.White, fontWeight = FontWeight.SemiBold, maxLines = 3, overflow = TextOverflow.Ellipsis)
                if (!artist.isNullOrBlank()) Text(artist, color = RecapMuted, style = MaterialTheme.typography.bodyMedium)
            }
            val spoken = tr("Прослушиваний: {n}", "n" to count)
            Text(count.toString(), Modifier.clearAndSetSemantics { contentDescription = spoken }, fontFamily = ListeningMono, color = RecapMuted)
        }
        HorizontalDivider(color = RecapLine)
    }
}
