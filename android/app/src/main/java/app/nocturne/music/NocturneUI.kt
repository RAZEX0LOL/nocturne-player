package app.nocturne.music

import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.animation.core.withInfiniteAnimationFrameNanos
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.Subject
import androidx.compose.material.icons.automirrored.rounded.QueueMusic
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.composed
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import app.nocturne.core.*
import coil.compose.AsyncImage
import coil.imageLoader
import coil.request.CachePolicy
import coil.request.ImageRequest
import java.io.File
import kotlin.math.sin
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

@Composable
internal fun NocturneBrandIcon(modifier: Modifier) {
    androidx.compose.foundation.Image(androidx.compose.ui.res.painterResource(R.drawable.nocturne_brand), null, modifier)
}

/**
 * Обложки, скачанные рядом с треками. Через локальное значение, а не параметром: обложку рисуют
 * восемь разных мест, и всем нужен один и тот же список.
 */
internal val LocalCoverFiles = staticCompositionLocalOf<Map<String, String>> { emptyMap() }

@OptIn(ExperimentalMaterial3Api::class)
@Composable internal fun NocturneApp(vm: MusicViewModel, finishShare: (cancelled: Boolean) -> Unit) {
    var tab by rememberSaveable { mutableIntStateOf(0) }
    var settingsOpen by rememberSaveable { mutableStateOf(false) }
    var fullPlayer by rememberSaveable { mutableStateOf(false) }
    var startWithQueue by rememberSaveable { mutableStateOf(false) }
    var requestedCategory by rememberSaveable { mutableStateOf<String?>(null) }
    val openQueue: () -> Unit = { startWithQueue = true; fullPlayer = true }
    val accent = MaterialTheme.colorScheme.primary

    if (vm.client == null && !vm.demo && !vm.onDeviceOnly) {
        Surface(color = Background, modifier = Modifier.fillMaxSize()) {
            if (vm.checkingFirstLaunch) Box(contentAlignment = Alignment.Center) { Loading() }
            else WelcomeScreen(vm)
        }
    } else {
        BackHandler(vm.detail != null) { vm.closeDetail() }
        val titles = listOf(tr(if (vm.onDeviceOnly) "Обзор" else "Главная"), tr("Медиатека"), tr("Поиск"))
        val icons = listOf(Icons.Rounded.Home, Icons.Rounded.LibraryMusic, Icons.Rounded.Search)
        val screenState = rememberSaveableStateHolder()
        val selectTab: (Int) -> Unit = { tab = it; vm.clearDetails() }
        BoxWithConstraints(Modifier.fillMaxSize()) {
            val rail = maxWidth >= 600.dp
            Row {
                if (rail) NavigationRail(containerColor = Surface) {
                    titles.forEachIndexed { index, title ->
                        NavigationRailItem(
                            selected = tab == index, onClick = { selectTab(index) },
                            icon = { Icon(icons[index], null) }, label = { Text(title) },
                            modifier = Modifier.testTag("tab_$index"),
                        )
                    }
                }
                Scaffold(modifier = Modifier.weight(1f), containerColor = Background, topBar = {
                    val detail = vm.detail
                    CenterAlignedTopAppBar(
                        title = {
                            if (detail == null && (tab != 0 || !vm.onDeviceOnly)) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                NocturneBrandIcon(Modifier.size(28.dp))
                                Text("Nocturne Player", fontFamily = ListeningMono, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.titleMedium)
                            } else Text(detail?.kind?.let { tr(it) } ?: titles[tab], fontFamily = ListeningMono, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        },
                        navigationIcon = { if (detail != null) IconButton(onClick = vm::closeDetail) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, tr("Назад")) } },
                        actions = {
                            if (vm.playback.current != null) IconButton(onClick = openQueue) { Icon(Icons.AutoMirrored.Rounded.QueueMusic, tr("Открыть очередь")) }
                            IconButton(onClick = { settingsOpen = true }) { Icon(Icons.Rounded.Settings, tr("Настройки")) } },
                        colors = TopAppBarDefaults.centerAlignedTopAppBarColors(containerColor = Background),
                    )
                }, bottomBar = {
                    Column {
                        // Над мини-плеером, а не поверх шапки: иначе плашка закрывает кнопку настроек.
                        vm.appUpdate?.let { update -> UpdateBanner(vm, update) }
                        vm.remoteQueue?.let { remote -> RemoteQueueBanner(vm, remote) }
                        vm.playback.current?.let { song ->
                            Row(
                                Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp).clip(rounded(18)).background(Surface)
                                    .testTag("mini_player").clickable { startWithQueue = false; fullPlayer = true }.padding(10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Cover(song.coverArt, vm.client, Modifier.size(46.dp))
                                Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                                    Text(song.title, fontFamily = ListeningMono, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.titleSmall)
                                    Text(tr(song.artist), color = Muted, maxLines = 1, style = MaterialTheme.typography.bodySmall)
                                }
                                PlayerButton(if (vm.playback.playing || vm.playback.buffering) Icons.Rounded.Pause else Icons.Rounded.PlayArrow, tr(if (vm.playback.playing || vm.playback.buffering) "Пауза" else "Воспроизвести"), vm::toggle)
                                PlayerButton(Icons.Rounded.SkipNext, tr("Следующий трек"), vm::next)
                            }
                        }
                        if (rail) Spacer(Modifier.windowInsetsBottomHeight(WindowInsets.navigationBars))
                        else NavigationBar(containerColor = Surface) {
                            titles.forEachIndexed { index, title ->
                                NavigationBarItem(
                                    selected = tab == index,
                                    onClick = { selectTab(index) },
                                    icon = { Icon(icons[index], null) },
                                    label = { Text(title) },
                                    modifier = Modifier.testTag("tab_$index"),
                                )
                            }
                        }
                    }
                }) { padding ->
                    Box(Modifier.padding(padding)) {
                        val detail = vm.detail
                        if (detail != null) {
                            // Сохраняем позицию исполнителя при переходе в его альбом.
                            if (detail.kind == "Исполнитель") screenState.SaveableStateProvider("artist-" + detail.id) { DetailScreen(vm, detail) }
                            else key(detail.kind, detail.id) { DetailScreen(vm, detail) }
                        } else screenState.SaveableStateProvider(tab) {
                            when (tab) {
                                0 -> HomeScreen(vm, openQueue, openLibrary = { requestedCategory = it; selectTab(1) })
                                1 -> LibraryScreen(vm, requestedCategory) { requestedCategory = null }
                                else -> SearchScreen(vm)
                            }
                        }
                    }
                }
            }
        }
    }

    if (settingsOpen) SettingsStudio(vm) { settingsOpen = false }
    if (fullPlayer && vm.playback.current != null) Dialog(onDismissRequest = { fullPlayer = false }, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        SystemBarIcons()
        Surface(Modifier.fillMaxSize(), color = Background) { PlayerScreen(vm, startWithQueue, openAlbum = { album -> fullPlayer = false; vm.finishSourceFocus(); vm.openAlbum(album) }, openSource = { fullPlayer = false; tab = 1; vm.openPlaybackSource() }, close = { fullPlayer = false }) }
    }
    if (vm.connectionFormOpen) Dialog(onDismissRequest = vm::closeConnect, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        SystemBarIcons()
        Surface(Modifier.fillMaxSize(), color = Background) { ConnectionScreen(vm) { settingsOpen = false; tab = 0 } }
    }
    vm.sharedAudioLink?.takeIf { !vm.connectionFormOpen && (vm.onDeviceOnly || vm.client != null || vm.demo) }?.let { link ->
        key(link) { WebLinkDialog(vm, preset = link, completed = { finishShare(false) }, close = { finishShare(true) }) }
    }
    vm.error?.let { message ->
        AlertDialog(
            onDismissRequest = { vm.error = null }, title = { Text("Nocturne Player") }, text = { Text(message) },
            confirmButton = { TextButton(onClick = { vm.error = null }) { Text(tr("Понятно")) } },
        )
    }
    vm.notice?.let { message ->
        LaunchedEffect(message) { delay(2500); vm.notice = null }
        Box(Modifier.fillMaxSize().padding(top = 90.dp), contentAlignment = Alignment.TopCenter) {
            Surface(color = Surface, shape = rounded(12), tonalElevation = 3.dp) {
                Text(message, Modifier.padding(horizontal = 16.dp, vertical = 10.dp), color = accent, style = MaterialTheme.typography.bodyMedium)
            }
        }
    }
}

@Composable private fun WelcomeScreen(vm: MusicViewModel) {
    Box(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing), contentAlignment = Alignment.Center) {
        Column(Modifier.widthIn(max = 480.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(24.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)) {
            NocturneBrandIcon(Modifier.size(60.dp))
            Text("Nocturne Player", Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineLarge, fontFamily = ListeningMono)
            Text(tr("Слушай музыку с устройства или по прямой ссылке."), style = MaterialTheme.typography.bodyLarge, color = Muted)
            Button(onClick = vm::useOnDevice, modifier = Modifier.fillMaxWidth().heightIn(min = 54.dp), shape = rounded(16)) {
                Text(tr("Начать без сервера"))
            }
            Text(tr("Свои файлы можно добавить сразу, а сервер — позже в настройках."), style = MaterialTheme.typography.bodyMedium, color = Muted)
            OutlinedButton(onClick = vm::showConnect, modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp), shape = rounded(16)) {
                Text(tr("Подключить свой сервер"))
            }
            TextButton(onClick = vm::useDemo, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) { Text(tr("Посмотреть демоверсию")) }
        }
    }
}

@Composable private fun ConnectionScreen(vm: MusicViewModel, connected: () -> Unit) {
    var server by rememberSaveable { mutableStateOf(vm.client?.credentials?.server?.toString().orEmpty()) }
    var username by rememberSaveable { mutableStateOf(vm.client?.credentials?.username.orEmpty()) }
    var password by remember { mutableStateOf("") }
    val isTailscaleHttp = remember(server) { Credentials.isTailscaleHttpAddress(server) }
    Box(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing).imePadding(), contentAlignment = Alignment.TopCenter) {
        Column(Modifier.widthIn(max = 480.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(24.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)) {
            TextButton(onClick = vm::closeConnect, enabled = !vm.connecting) {
                Icon(Icons.AutoMirrored.Rounded.ArrowBack, null); Spacer(Modifier.width(6.dp)); Text(tr("Назад"))
            }
            Text(tr("Подключить свой сервер"), Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineMedium)
            Text(tr("Введи адрес и данные входа от своей медиатеки Navidrome или Subsonic."), color = Muted, style = MaterialTheme.typography.bodyLarge)
            OutlinedTextField(
                server, { server = it }, label = { Text(tr("Адрес сервера")) },
                placeholder = { Text("https://music.example.com") },
                supportingText = if (isTailscaleHttp) {
                    { Text(tr(TAILSCALE_HTTP_HINT), style = MaterialTheme.typography.bodyMedium) }
                } else null,
                modifier = Modifier.fillMaxWidth(), singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Next),
            )
            OutlinedTextField(username, { username = it }, label = { Text(tr("Логин")) }, modifier = Modifier.fillMaxWidth(), singleLine = true, keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next))
            val ready = !vm.connecting && server.isNotBlank() && username.isNotBlank() && password.isNotEmpty()
            val submit = { if (ready) vm.connect(server.trim(), username.trim(), password) { password = ""; connected() } }
            OutlinedTextField(password, { password = it }, label = { Text(tr("Пароль")) }, modifier = Modifier.fillMaxWidth(), singleLine = true, visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, imeAction = ImeAction.Done), keyboardActions = KeyboardActions(onDone = { submit() }))
            Button(onClick = submit, enabled = ready, modifier = Modifier.fillMaxWidth().heightIn(min = 54.dp), shape = rounded(16)) {
                if (vm.connecting) CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp) else Text(tr("Подключиться"), fontWeight = FontWeight.SemiBold)
            }
        }
    }
}

/** «Играло на компьютере»: трек и место, где остановились на другом устройстве. */
@Composable private fun RemoteQueueBanner(vm: MusicViewModel, remote: app.nocturne.core.RemoteQueue) {
    val song = remote.songs[remote.positionInQueue]
    val seconds = remote.positionMillis / 1000
    val fromComputer = remote.changedBy.substringBefore('-') == "NocturneDesktop"
    Box(Modifier.fillMaxWidth().padding(start = 12.dp, end = 12.dp, bottom = 8.dp)) {
        Surface(color = Surface, shape = rounded(16), tonalElevation = 6.dp, shadowElevation = 6.dp) {
            Row(Modifier.padding(start = 16.dp, end = 4.dp, top = 10.dp, bottom = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(if (fromComputer) Icons.Rounded.Computer else Icons.Rounded.PhoneIphone, null, tint = MaterialTheme.colorScheme.primary)
                Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                    Text(if (fromComputer) tr("Играло на компьютере") else tr("Играло на другом устройстве"), style = MaterialTheme.typography.titleSmall, maxLines = 1)
                    Text(tr("«{title}», с {time}", "title" to song.title, "time" to "%d:%02d".format(seconds / 60, seconds % 60)), color = Muted, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                }
                Button(onClick = vm::acceptRemoteQueue, shape = rounded(12), contentPadding = PaddingValues(horizontal = 14.dp)) { Text(tr("Продолжить")) }
                IconButton(onClick = vm::dismissRemoteQueue) { Icon(Icons.Rounded.Close, tr("Закрыть"), tint = Muted) }
            }
        }
    }
}

/** Вышла новая версия: качается и ставится поверх, с ходом загрузки прямо в плашке. */
@Composable private fun UpdateBanner(vm: MusicViewModel, update: app.nocturne.core.AppUpdate) {
    val progress = vm.updateProgress
    Box(Modifier.fillMaxWidth().padding(start = 12.dp, end = 12.dp, bottom = 8.dp)) {
        Surface(color = Surface, shape = rounded(16), tonalElevation = 6.dp, shadowElevation = 6.dp) {
            Column {
                Row(Modifier.padding(start = 16.dp, end = 4.dp, top = 10.dp, bottom = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Rounded.SystemUpdate, null, tint = MaterialTheme.colorScheme.primary)
                    Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                        Text(tr("Доступно обновление"), style = MaterialTheme.typography.titleSmall, maxLines = 1)
                        Text(
                            if (progress == null) tr("Версия {version} — встанет поверх, ничего не потеряется", "version" to update.versionName)
                            else tr("Скачиваю… {percent}%", "percent" to (progress * 100).toInt()),
                            color = Muted, style = MaterialTheme.typography.bodySmall, maxLines = 2,
                        )
                    }
                    if (progress == null) {
                        Button(onClick = vm::installAppUpdate, shape = rounded(12), contentPadding = PaddingValues(horizontal = 14.dp)) { Text(tr("Обновить")) }
                        IconButton(onClick = vm::dismissAppUpdate) { Icon(Icons.Rounded.Close, tr("Закрыть"), tint = Muted) }
                    }
                }
                // Что нового — из чейнджлога, который пишется к каждой версии (site/changelog.json).
                if (progress == null && update.notes.isNotBlank()) {
                    Text(
                        update.notes, color = Muted, style = MaterialTheme.typography.bodySmall, maxLines = 4,
                        overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 12.dp),
                    )
                }
                if (progress != null) LinearProgressIndicator(progress = { progress }, modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(bottom = 10.dp))
            }
        }
    }
}

@Composable private fun OfflineBanner(vm: MusicViewModel) {
    if (!vm.offline) return
    Row(
        Modifier.fillMaxWidth().clip(rounded(16)).background(Surface).padding(14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Rounded.CloudOff, null, tint = MaterialTheme.colorScheme.primary)
        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
            Text(tr("Нет связи с сервером"), style = MaterialTheme.typography.titleSmall)
            Text(tr("Играет то, что на телефоне и в загрузках."), color = Muted, style = MaterialTheme.typography.bodySmall)
        }
        TextButton(onClick = vm::retry) { Text(tr("Повторить")) }
    }
}

@Composable private fun HomeScreen(vm: MusicViewModel, openQueue: () -> Unit, openLibrary: (String) -> Unit) {
    val recapYear = LocalRecapYear.current
    if (vm.onDeviceOnly) {
        DeviceOverview(vm, openQueue, addMusic = { openLibrary("На телефоне") })
        return
    }
    if (vm.offline) {
        val onDisk = remember(vm.local, vm.downloaded, vm.webEntries) {
            vm.local.filter { it.id !in vm.webEntries || vm.isDownloaded(it) } + vm.downloaded
        }
        LazyColumn(contentPadding = PaddingValues(24.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            if (recapYear != null) item(key = "recap-$recapYear") { RecapEntry() }
            item { OfflineBanner(vm) }
            item { LibraryStatus(vm) }
            item {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(tr("Доступно без сети"), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                    if (onDisk.isNotEmpty()) IconButton(onClick = { vm.play(onDisk, 0, shuffle = true) }) { Icon(Icons.Rounded.Shuffle, tr("Перемешать всё")) }
                }
            }
            item { LocalControls(vm) }
            if (onDisk.isEmpty()) item { Text(tr("На телефоне пока нет музыки"), color = Muted) }
            if (vm.albums.isNotEmpty()) {
                item { SectionTitle(tr("Недавно добавлено")) }
                items(vm.albums.take(6), key = { "cached-" + it.id }) { AlbumRow(it, vm) }
                recentSection(vm)
            }
            itemsIndexed(onDisk) { index, song -> SongRow(song, vm) { vm.play(onDisk, index) } }
        }
        return
    }
    val playing = vm.playback.current
    val source = vm.playbackSource
    val currentAlbumId = if (source?.kind == "album") source.collectionId else playing?.albumId
    val currentAlbum = if (playing != null && isLocalId(playing.id)) vm.albumForSong(playing)
        else vm.albums.firstOrNull { it.id == currentAlbumId }
            ?: currentAlbumId?.let { id -> playing?.takeIf { it.album.isNotBlank() }?.let { Album(id, it.album, it.artist, it.coverArt) } }
    val featured = currentAlbum ?: vm.recentlyPlayed ?: vm.albums.firstOrNull()
    LazyColumn(contentPadding = PaddingValues(horizontal = 18.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
        if (recapYear != null) item(key = "recap-$recapYear") { RecapEntry() }
        featured?.let { album -> item {
            BoxWithConstraints(Modifier.fillMaxWidth()) {
                if (maxWidth >= 760.dp && playing != null) Row(horizontalArrangement = Arrangement.spacedBy(20.dp)) {
                    Box(Modifier.weight(1.7f)) { FeaturedAlbum(album, vm, currentAlbumId == album.id) }
                    Column(Modifier.weight(1f).clip(rounded(16)).background(Surface).padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        SectionTitle(tr("На очереди"))
                        val upcoming = vm.playback.queue.drop(vm.playback.index + 1)
                        if (upcoming.isEmpty()) Text(tr("Это последний трек в очереди."), color = Muted)
                        upcoming.take(4).forEachIndexed { index, song ->
                            val queueIndex = vm.playback.index + index + 1
                            Row(Modifier.fillMaxWidth().clickable { vm.selectQueue(queueIndex) }.heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
                                Cover(song.coverArt, vm.client, Modifier.size(38.dp))
                                Column(Modifier.weight(1f).padding(start = 10.dp)) {
                                    Text(song.title, fontFamily = ListeningMono, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.labelLarge)
                                    Text(tr(song.artist), color = Muted, maxLines = 1, style = MaterialTheme.typography.bodySmall)
                                }
                            }
                        }
                        TextButton(onClick = openQueue) { Text(tr("Управлять очередью")) }
                    }
                } else FeaturedAlbum(album, vm, currentAlbumId == album.id)
            }
        } }
        item {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(1f)) { SectionTitle(tr("Недавно добавлено")) }
                TextButton(onClick = { openLibrary("Альбомы") }) { Text(tr("Медиатека")); Icon(Icons.Rounded.ChevronRight, null, Modifier.size(16.dp)) }
            }
            if (!vm.demo) LibraryStatus(vm)
        }
        if (vm.albums.isNotEmpty()) item {
            BoxWithConstraints(Modifier.fillMaxWidth()) {
                val width = (maxWidth * .44f).coerceIn(145.dp, 236.dp)
                LazyRow(horizontalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.testTag("recent_albums")) {
                    items(vm.albums, key = { it.id }) { album -> Box(Modifier.width(width)) { AlbumCard(album, vm) } }
                }
            }
        }
        recentSection(vm)
        if (vm.starred.isNotEmpty()) {
            item {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.weight(1f)) { SectionTitle(tr("Любимые треки")) }
                    IconButton(onClick = { vm.play(vm.starred, 0) }) { Icon(Icons.Rounded.PlayArrow, tr("Слушать избранное")) }
                }
            }
            itemsIndexed(vm.starred.take(4), key = { _, song -> "starred-" + song.id }) { index, song -> SongRow(song, vm) { vm.play(vm.starred, index) } }
        }
        if (vm.demo) item {
            TextButton(onClick = vm::useOnDevice) { Text(tr("Перейти к своей музыке")) }
        }
        if (vm.loading) item { Loading() }
        if (!vm.loading && vm.albums.isEmpty()) item { EmptyState(tr("Здесь пока тихо"), tr("Добавь музыку в Navidrome и обнови медиатеку.")) }
        if (vm.hasMore) item { TextButton(onClick = { vm.refresh(more = true) }, enabled = !vm.loading) { Text(tr("Загрузить ещё")) } }
    }
}

@Composable private fun hasNetworkForAudioLinks(): Boolean {
    val context = LocalContext.current
    val manager = remember(context) { context.getSystemService(ConnectivityManager::class.java) }
    val initial = remember(manager) { manager.getNetworkCapabilities(manager.activeNetwork)?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true }
    val internet by produceState(initial, manager) {
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
                value = capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
                    !capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_CAPTIVE_PORTAL)
            }
            override fun onLost(network: Network) { value = false }
        }
        manager.registerDefaultNetworkCallback(callback, Handler(Looper.getMainLooper()))
        awaitDispose { manager.unregisterNetworkCallback(callback) }
    }
    return internet
}

@Composable private fun DeviceOverview(vm: MusicViewModel, openQueue: () -> Unit, addMusic: () -> Unit) {
    val state = vm.playback
    val hasNetwork = vm.webEntries.isEmpty() || hasNetworkForAudioLinks()
    fun available(song: Song) = vm.isPlayable(song) && (hasNetwork || song.id !in vm.webEntries || vm.isDownloaded(song))
    val current = state.current?.takeIf(::available)
    val added = remember(vm.local, vm.webEntries, hasNetwork) { SongOrder.newest.apply(vm.local.filter(::available), "") }
    val featured = current ?: added.firstOrNull()
    if (featured == null && !vm.deviceLibraryLoaded) { Loading(); return }
    val playing = state.playing || state.buffering
    val accent = MaterialTheme.colorScheme.primary
    Column(
        Modifier.fillMaxSize().testTag("device_overview").verticalScroll(rememberScrollState()).padding(18.dp),
        verticalArrangement = Arrangement.spacedBy(20.dp),
    ) {
        RecapEntry()
        Column(
            Modifier.fillMaxWidth().clip(rounded(20))
                .background(Brush.verticalGradient(listOf(androidx.compose.ui.graphics.lerp(Surface, accent, .12f), Surface)))
                .padding(22.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            if (featured == null) {
                Icon(Icons.Rounded.LibraryMusic, null, Modifier.size(40.dp), tint = accent)
                Text(tr(if (vm.local.isEmpty()) "Твоя музыка будет здесь" else "Музыке по ссылке нужна сеть"),
                    Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineSmall, fontFamily = ListeningMono)
                Text(tr(if (vm.local.isEmpty()) "Добавь файлы с устройства или ссылку на аудио."
                    else "Подключись к интернету или добавь файл с устройства."), color = Muted)
                Button(onClick = addMusic) { Text(tr("Добавить музыку")) }
            } else {
                val label = when {
                    current == null -> "Из медиатеки"
                    playing -> "Сейчас играет"
                    else -> "Продолжить слушать"
                }
                Text(tr(label), Modifier.semantics { heading() }, color = accent, fontFamily = ListeningMono,
                    style = MaterialTheme.typography.titleSmall)
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    Cover(featured.coverArt, vm.client, Modifier.size(72.dp))
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(featured.title, fontFamily = ListeningMono, style = MaterialTheme.typography.titleLarge,
                            fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        Text(tr(featured.artist), color = Muted, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                }
                if (current != null) {
                    val duration = state.duration.takeIf { it > 0 } ?: current.duration?.let { (it * 1000).toLong() } ?: 0L
                    val position = if (duration > 0) state.position.coerceIn(0, duration) else state.position.coerceAtLeast(0)
                    if (duration > 0) LinearProgressIndicator(
                        progress = { position.toFloat() / duration }, modifier = Modifier.fillMaxWidth().clearAndSetSemantics {},
                    )
                    Text(if (duration > 0) "${timeLabel(position)} / ${timeLabel(duration)}" else timeLabel(position),
                        fontFamily = ListeningMono, style = MaterialTheme.typography.bodyMedium, color = Muted)
                }
                val buttonLabel = if (current == null) "Послушать добавленное" else if (playing) "Пауза" else "Продолжить"
                Button(onClick = { if (current == null) vm.play(added) else vm.toggle() }, modifier = Modifier.testTag("device_overview_play")) {
                    Icon(if (current != null && playing) Icons.Rounded.Pause else Icons.Rounded.PlayArrow, null)
                    Spacer(Modifier.width(6.dp))
                    Text(tr(buttonLabel))
                }
            }
        }
        if (current != null) {
            Column {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.weight(1f)) { SectionTitle(tr("На очереди")) }
                    TextButton(onClick = openQueue, modifier = Modifier.testTag("device_overview_queue")) {
                        Text(tr("Вся очередь"))
                    }
                }
                val upcoming = remember(state.queue, state.index, vm.webEntries, vm.local, hasNetwork) {
                    (state.index + 1 until state.queue.size).asSequence().filter { available(state.queue[it]) }.take(2).toList()
                }
                if (upcoming.isEmpty()) Text(tr("Дальше пока нет доступных треков."), color = Muted)
                for (index in upcoming) {
                    val song = state.queue[index]
                    MusicRow(song.title, tr(song.artist), song.coverArt, vm.client) { vm.selectQueue(index) }
                }
            }
        }
    }
}

private fun androidx.compose.foundation.lazy.LazyListScope.recentSection(vm: MusicViewModel) {
    val songs = vm.recentSongs
    if (songs.isEmpty()) return
    item {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.weight(1f)) { SectionTitle(tr("Недавно добавленные треки")) }
            if (songs.size > 4) TextButton(onClick = vm::openRecentSongs) { Text(tr("Все")) }
        }
    }
    itemsIndexed(songs.take(4), key = { _, song -> "recent-" + song.id }) { index, song ->
        SongRow(song, vm) { vm.play(songs, index) }
    }
}

@Composable private fun LibraryStatus(vm: MusicViewModel) {
    val context = LocalContext.current
    val time = vm.lastSuccessfulCheck?.let { java.text.DateFormat.getDateTimeInstance(java.text.DateFormat.SHORT, java.text.DateFormat.SHORT,
        appLocale(context.resources.configuration.locales[0])).format(java.util.Date(it)) }
    val label = when {
        vm.loading -> tr("Обновление медиатеки…")
        vm.offline || vm.catalogIsStale -> time?.let { tr("Сохранённая версия от {time}", "time" to it) } ?: tr("Нет свежих данных")
        time != null -> tr("Проверено {time}", "time" to time)
        else -> tr("Нет свежих данных")
    }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            if (vm.catalogIsStale && !vm.loading && !vm.offline) Text(tr("Не удалось обновить медиатеку"), style = MaterialTheme.typography.labelMedium)
            Text(label, color = Muted, style = MaterialTheme.typography.bodySmall, modifier = Modifier.testTag("library_status"))
        }
        IconButton(onClick = { if (vm.offline) vm.retry() else vm.refresh(forceRecent = true) }, enabled = !vm.loading) {
            Icon(Icons.Rounded.Refresh, tr("Обновить"))
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable private fun FeaturedAlbum(album: Album, vm: MusicViewModel, currentAlbum: Boolean) {
    val state = vm.playback
    val canResume = currentAlbum && state.current != null
    BoxWithConstraints(Modifier.fillMaxWidth().clip(rounded(16)).background(Surface)
        .testTag("featured_artwork").clickable(onClickLabel = tr("Открыть альбом"), role = Role.Button) { vm.openAlbum(album) }) {
        val wide = maxWidth >= 600.dp
        Cover(album.coverArt, vm.client, Modifier.matchParentSize())
        Box(Modifier.matchParentSize().background(Brush.horizontalGradient(listOf(Color(0xD0080D19), Color(0x50080D19)))))
        Box(Modifier.matchParentSize().background(Brush.verticalGradient(listOf(Color.Transparent, Color(0xA4070B15)))))
        val height = (androidx.compose.ui.platform.LocalConfiguration.current.screenHeightDp.dp * .40f).coerceIn(272.dp, 420.dp)
        Column(Modifier.fillMaxWidth().heightIn(min = height).padding(if (wide) 30.dp else 20.dp),
            verticalArrangement = Arrangement.SpaceBetween) {
            Text(tr(if (currentAlbum || vm.recentlyPlayed?.id == album.id) "Недавно слушали" else "Из медиатеки"), color = Color(0xFFE2E6F3), fontFamily = ListeningMono, style = MaterialTheme.typography.labelMedium)
            Column(Modifier.padding(top = 18.dp)) {
                Text(album.name, fontFamily = ListeningMono, fontWeight = FontWeight.SemiBold,
                    fontSize = if (wide) 54.sp else 40.sp, lineHeight = if (wide) 59.sp else 43.sp,
                    maxLines = 3, overflow = TextOverflow.Ellipsis, color = Color.White)
                Spacer(Modifier.height(8.dp))
                Text(listOfNotNull(tr(album.artist), tr("Альбом"), album.year?.toString()).joinToString(" · "),
                    color = Color(0xFFE2E6F3), style = MaterialTheme.typography.bodyMedium)
                Spacer(Modifier.height(16.dp))
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(onClick = { if (canResume) vm.toggle() else vm.playFeatured(album) }, enabled = !vm.featuredLoading && vm.demoReady,
                        modifier = Modifier.testTag("featured_play")) {
                        Icon(if (canResume && state.playing) Icons.Rounded.Pause else Icons.Rounded.PlayArrow, null, Modifier.size(18.dp))
                        Spacer(Modifier.width(4.dp))
                        Text(tr(if (canResume && state.playing) "Пауза" else if (canResume) "Продолжить" else "Слушать"))
                    }
                    TextButton(onClick = { vm.openAlbum(album) }, modifier = Modifier.testTag("featured_open")) {
                        Text(tr("Открыть альбом"), color = Color.White)
                    }
                }
            }
        }
    }
}

@Composable private fun AlbumCard(album: Album, vm: MusicViewModel, ratio: Float = 1.23f) {
    Column(Modifier.clickable { vm.openAlbum(album) }, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Cover(album.coverArt, vm.client, Modifier.fillMaxWidth().aspectRatio(ratio))
        Text(album.name, fontFamily = ListeningMono, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.titleSmall)
        Text(tr(album.artist), maxLines = 1, overflow = TextOverflow.Ellipsis, color = Muted, style = MaterialTheme.typography.bodySmall)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable private fun LibraryScreen(vm: MusicViewModel, requestedCategory: String?, handled: () -> Unit) {
    val categories = when {
        vm.onDeviceOnly -> listOf("На телефоне", "Загрузки", "Альбомы", "Артисты", "Плейлисты", "Избранное")
        vm.offline -> listOf("Загрузки", "На телефоне", "Альбомы", "Плейлисты", "Избранное")
        else -> listOf("Альбомы", "Артисты", "Плейлисты", "Избранное", "На телефоне", "Загрузки")
    }
    var category by key("library-section") { rememberSaveable { mutableStateOf(categories.first()) } }
    LaunchedEffect(requestedCategory) {
        if (requestedCategory != null) { category = requestedCategory; handled() }
    }
    var deviceGroup by rememberSaveable { mutableStateOf("Треки") }
    var createAlbum by rememberSaveable { mutableStateOf(false) }
    if (createAlbum) CreateDeviceAlbum(vm.local, { createAlbum = false }) { name, ids ->
        vm.createDeviceAlbum(name, ids)
        createAlbum = false
    }
    var createOnDevice by rememberSaveable { mutableStateOf<Boolean?>(null) }
    createOnDevice?.let { local -> CreatePlaylistDialog(local, { createOnDevice = null }) { name ->
        vm.createPlaylist(name, emptyList(), local); createOnDevice = null
    } }
    val current = category.takeIf { it in categories } ?: categories.first()

    BoxWithConstraints(Modifier.fillMaxSize().padding(horizontal = 18.dp)) {
        val columns = ((maxWidth + 14.dp) / 168.dp).toInt().coerceIn(if (maxWidth >= 275.dp) 2 else 1, 6)
        LazyColumn(Modifier.fillMaxWidth().testTag("library_page"), contentPadding = PaddingValues(vertical = 16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)) {
            item { ListeningPageTitle(tr("Медиатека")) }
            if (categories.size > 1) item {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.horizontalScroll(rememberScrollState())) {
                    categories.forEach { title ->
                        val badge = when (title) {
                            "На телефоне" -> vm.local.size
                            "Загрузки" -> vm.downloaded.size + vm.webEntries.values.count { it.status == WebTracks.Status.saved }
                            else -> 0
                        }
                        FilterChip(
                            selected = current == title,
                            onClick = { category = title },
                            label = { Text(if (badge > 0) "${tr(title)} · $badge" else tr(title)) },
                        )
                    }
                }
            }
            if (vm.offline) item { OfflineBanner(vm) }
            when (current) {
                "На телефоне" -> localSection(vm, deviceGroup, { createAlbum = true }) { deviceGroup = it }
                "Загрузки" -> downloadsSection(vm)
                "Альбомы" -> {
                    if (vm.onDeviceOnly) item { DeviceAlbumsHeader(vm) { createAlbum = true } }
                    if (!vm.demo && !vm.onDeviceOnly) item { LibraryStatus(vm) }
                    val albums = if (vm.onDeviceOnly) vm.deviceAlbums else vm.albums
                    items((albums.size + columns - 1) / columns, key = { "albums-" + albums[it * columns].id }) { row ->
                        Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                            repeat(columns) { column ->
                                val album = albums.getOrNull(row * columns + column)
                                Box(Modifier.weight(1f)) { if (album != null) AlbumCard(album, vm, ratio = 1f) }
                            }
                        }
                    }
                    if (vm.hasMore) item { TextButton(onClick = { vm.refresh(true) }, enabled = !vm.loading) { Text(tr("Загрузить ещё")) } }
                }
                "Артисты" -> items(if (vm.onDeviceOnly) vm.deviceArtists else vm.artists, key = { it.id }) { artist ->
                    MusicRow(artist.name, tr("Альбомов: {n}", "n" to artist.albumCount), artist.coverArt, vm.client) { vm.openArtist(artist) }
                }
                "Плейлисты" -> {
                    if (!vm.demo) item {
                        Column {
                            if (vm.client != null && !vm.offline) TextButton(onClick = { createOnDevice = false }) { Text(tr("Новый плейлист на сервере")) }
                            TextButton(onClick = { createOnDevice = true }) { Text(tr("Новый плейлист на устройстве")) }
                        }
                    }
                    val lists = if (vm.demo) vm.playlists else vm.allPlaylists
                    if (lists.isEmpty()) item { Text(tr("Плейлистов пока нет"), color = Muted) }
                    items(lists, key = { it.id }) { playlist -> PlaylistRow(vm, playlist) }

                }
                else -> {
                    if (vm.favoriteSongs.isEmpty()) item { EmptyState(tr("Избранного пока нет"), tr("Отмечай треки сердцем — они соберутся здесь.")) }
                    itemsIndexed(vm.favoriteSongs) { index, song -> SongRow(song, vm) { vm.play(vm.favoriteSongs, index) } }
                }
            }
        }
    }
}

private fun androidx.compose.foundation.lazy.LazyListScope.localSection(vm: MusicViewModel, group: String, createAlbum: () -> Unit, choose: (String) -> Unit) {
    item { LocalControls(vm) }
    if (vm.local.isNotEmpty()) item { Text(tr("Треков: {n}", "n" to vm.local.size), color = Muted, style = MaterialTheme.typography.bodySmall) }
    if (!vm.onDeviceOnly) item {
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf("Треки", "Альбомы", "Артисты").forEach { kind ->
                FilterChip(selected = group == kind, onClick = { choose(kind) }, label = { Text(tr(kind)) })
            }
        }
    }
    when (if (vm.onDeviceOnly) "Треки" else group) {
        "Альбомы" -> {
            item { DeviceAlbumsHeader(vm, createAlbum) }
            items(vm.deviceAlbums, key = { it.id }) { AlbumRow(it, vm) }
        }
        "Артисты" -> items(vm.deviceArtists, key = { it.id }) { artist ->
            MusicRow(artist.name, tr("Альбомов: {n}", "n" to artist.albumCount), artist.coverArt, null) { vm.openArtist(artist) }
        }
        else -> {
            if (vm.local.isEmpty()) item { EmptyState(tr("На телефоне пока нет музыки"), tr("Добавь файлы или папку кнопками выше. Поддерживаются MP3, M4A, AAC, FLAC, WAV, OGG.")) }
            itemsIndexed(vm.local) { index, song -> SongRow(song, vm) { vm.play(vm.local, index) } }
        }
    }
}

private fun androidx.compose.foundation.lazy.LazyListScope.downloadsSection(vm: MusicViewModel) {
    val history = vm.webEntries.values.filter { it.status != WebTracks.Status.online }.sortedByDescending { it.changedAt }
    if (history.isNotEmpty()) {
        item { SectionTitle(tr("Загрузки по ссылке")) }
        items(history, key = { it.link.id }) { entry ->
            Column {
                Text(entry.title, style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                val progress = if (entry.expected > 0 && entry.received > 0) " · ${entry.percent}%" else ""
                Text("${entry.source.host} · ${vm.webStatus(entry)}$progress", style = MaterialTheme.typography.bodyMedium, color = Muted)
                when (entry.status) {
                    WebTracks.Status.failed, WebTracks.Status.removed -> {
                        TextButton(onClick = { vm.downloadWeb(entry.link) }, modifier = Modifier.testTag("retry_web_${entry.link.id}")) {
                            Text(if (entry.received > 0 && entry.validator != null && entry.expected > 0) tr("Продолжить с {n}%", "n" to entry.percent) else tr("Повторить"))
                        }
                        if (entry.status == WebTracks.Status.failed) {
                            var updating by remember { mutableStateOf(false) }
                            TextButton(onClick = { updating = true }) { Text(tr("Обновить ссылку")) }
                            if (updating) {
                                var address by remember { mutableStateOf("") }
                                AlertDialog(onDismissRequest = { updating = false }, title = { Text(tr("Обновить ссылку")) },
                                    text = { OutlinedTextField(address,{address = it},label = { Text(tr("Аудиоссылка")) }, singleLine = true) },
                                    confirmButton = { TextButton(enabled = app.nocturne.core.DirectAudioLink.parse(address) != null,
                                        onClick = { updating = false; vm.replaceWebSource(entry.link.id,address) }) { Text(tr("Скачать")) } },
                                    dismissButton = { TextButton(onClick = { updating = false }) { Text(tr("Отмена")) } })
                            }
                        }
                    }
                    WebTracks.Status.saved -> TextButton(onClick = { vm.play(listOf(entry.song)) }) { Text(tr("Слушать")) }
                    else -> Unit
                }
            }
        }
        if (vm.downloaded.isNotEmpty() || vm.downloadJobs.isNotEmpty()) item { SectionTitle(tr("С сервера")) }
    }
    items(vm.pinSnapshots, key = { "pin-" + it.playlist.id }) { pin ->
        val ready = pin.songs.count(vm::isDownloaded)
        MusicRow(pin.playlist.name, tr("Готово {ready} из {total}", "ready" to ready, "total" to pin.songs.size),
            pin.playlist.coverArt, vm.client) { vm.openPlaylist(pin.playlist) }
    }
    if (vm.downloadJobs.isNotEmpty()) {
        item { SectionTitle(tr("Очередь загрузок")) }
        items(vm.downloadJobs, key = { "job-" + it.song.id }) { job ->
            Column {
                Text(job.song.title, style = MaterialTheme.typography.bodyMedium)
                Text(vm.jobStatus(job), color = Muted, style = MaterialTheme.typography.bodyMedium)
            }
        }
        if (vm.failedDownloads.isNotEmpty() || vm.downloadsFull || vm.offline) item {
            TextButton(onClick = vm::retryDownloads) { Text(tr("Повторить")) }
        }
    }
    if (vm.downloaded.isEmpty()) {
        if (history.isEmpty() && vm.pinSnapshots.isEmpty() && vm.downloadJobs.isEmpty()) item { EmptyState(tr("Загрузок пока нет"), tr("Нажми «Скачать» при добавлении аудиоссылки или в медиатеке сервера.")) }
    } else {
        item {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = { vm.play(vm.downloaded, 0) }) { Icon(Icons.Rounded.PlayArrow, null); Spacer(Modifier.width(6.dp)); Text(tr("Слушать")) }
                OutlinedButton(onClick = { vm.play(vm.downloaded, 0, shuffle = true) }) { Text(tr("Перемешать")) }
            }
        }
        itemsIndexed(vm.downloaded) { index, song -> SongRow(song, vm) { vm.play(vm.downloaded, index) } }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable private fun LocalControls(vm: MusicViewModel) {
    val playlist = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { it?.let(vm::inspectPlaylist) }
    vm.incomingPlaylist?.let { item ->
        AlertDialog(onDismissRequest = vm::closePlaylistImport, title = { Text(item.manifest.name) },
            text = { Text(tr("Импортировать треков: {n}. Уже имеющиеся файлы будут использованы повторно.", "n" to item.manifest.order.size)) },
            confirmButton = { TextButton(onClick = vm::acceptPlaylistImport) { Text(tr("Импортировать")) } },
            dismissButton = { TextButton(onClick = vm::closePlaylistImport) { Text(tr("Отмена")) } })
    }
    val files = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris: List<Uri> -> vm.importMusic(uris) }
    val folder = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri: Uri? -> uri?.let { vm.importMusic(listOf(it)) } }
    var linkOpen by rememberSaveable { mutableStateOf(false) }
    if (linkOpen) WebLinkDialog(vm, close = { linkOpen = false })
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Button(onClick = { files.launch(arrayOf("audio/*")) }, enabled = !vm.importing) {
                Icon(Icons.Rounded.LibraryAdd, null); Spacer(Modifier.width(6.dp)); Text(tr("Файлы"))
            }
            OutlinedButton(onClick = { folder.launch(null) }, enabled = !vm.importing) { Text(tr("Папка")) }
            OutlinedButton(onClick = vm::rescan, enabled = !vm.importing) { Text(tr("Обновить")) }
        }
        OutlinedButton(onClick = { linkOpen = true }) { Icon(Icons.Rounded.Link, null); Spacer(Modifier.width(6.dp)); Text(tr("Добавить по ссылке")) }
        TextButton(onClick = { playlist.launch(arrayOf("*/*")) }, enabled = !vm.importing) { Text(tr("Импортировать плейлист из файла")) }
        if (vm.importing) Text(tr("Добавляю музыку…"), color = Muted, style = MaterialTheme.typography.bodySmall)
        if (vm.importFailures.isNotEmpty()) TextButton(onClick = { vm.importMusic(vm.importFailures) }, enabled = !vm.importing) {
            Text(tr("Повторить импорт: {n}", "n" to vm.importFailures.size))
        }
    }
}

@Composable private fun WebLinkDialog(vm: MusicViewModel, close: () -> Unit, preset: String = "", completed: () -> Unit = close) {
    var url by remember(preset) { mutableStateOf(preset) }
    val ready = url.isNotBlank() && !vm.checkingWebLink
    AlertDialog(
        onDismissRequest = { if (!vm.checkingWebLink) close() },
        title = { Text(tr("Добавить по ссылке")) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(tr("Вставь прямую ссылку на аудиофайл. Его можно слушать онлайн или скачать для прослушивания без интернета."))
                OutlinedTextField(url, { url = it }, modifier = Modifier.fillMaxWidth(), singleLine = true,
                    label = { Text(tr("Аудиоссылка")) }, placeholder = { Text("https://…/music.mp3") },
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri))
                Button(onClick = { vm.addWebLink(url, MusicViewModel.WebAction.play, completed) }, enabled = ready, modifier = Modifier.fillMaxWidth()) { Text(tr("Слушать")) }
                OutlinedButton(onClick = { vm.addWebLink(url, MusicViewModel.WebAction.queue, completed) }, enabled = ready, modifier = Modifier.fillMaxWidth()) { Text(tr("В конец очереди")) }
                OutlinedButton(onClick = { vm.addWebLink(url, MusicViewModel.WebAction.download, completed) }, enabled = ready, modifier = Modifier.fillMaxWidth()) { Text(tr("Скачать")) }
                if (vm.checkingWebLink) LinearProgressIndicator(Modifier.fillMaxWidth())
            }
        },
        confirmButton = { TextButton(onClick = close, enabled = !vm.checkingWebLink) { Text(tr("Отмена")) } },
    )
}

@Composable private fun AlbumRow(album: Album, vm: MusicViewModel) =
    MusicRow(album.name, listOfNotNull(tr(album.artist), album.year?.toString()).joinToString(" · "), album.coverArt, vm.client) { vm.openAlbum(album) }

@Composable private fun MusicRow(title: String, subtitle: String, cover: String?, client: NavidromeClient?, action: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = action).padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Cover(cover, client, Modifier.size(66.dp))
        Column(Modifier.weight(1f).padding(horizontal = 14.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
            Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.titleMedium)
            Text(subtitle, color = Muted, maxLines = 2, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodySmall)
        }
        Icon(Icons.Rounded.ChevronRight, null, tint = Muted)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable private fun DetailScreen(vm: MusicViewModel, detail: Detail) {
    var query by rememberSaveable(detail.title) { mutableStateOf("") }
    var order by remember(detail.title) { mutableStateOf(SongOrder.original) }
    var sorting by remember { mutableStateOf(false) }
    var deleting by rememberSaveable(detail.id) { mutableStateOf(false) }
    val export = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream")) { uri ->
        uri?.let { vm.exportPlaylist(detail.id, it) }
    }
    val isAlbum = detail.kind == "Альбом"
    if (deleting) AlertDialog(onDismissRequest = { deleting = false }, title = { Text(tr(if (isAlbum) "Удалить альбом?" else "Удалить плейлист?")) },
        text = { Text(if (isAlbum) tr("Треки останутся в медиатеке.") else detail.title) },
        confirmButton = { TextButton(onClick = { deleting = false; if (isAlbum) vm.deleteDeviceAlbum() else vm.deleteDevicePlaylist() }) { Text(tr("Удалить")) } },
        dismissButton = { TextButton(onClick = { deleting = false }) { Text(tr("Отмена")) } })
    var selecting by remember(detail.title) { mutableStateOf(false) }
    var selected by remember(detail.songs) { mutableStateOf(setOf<Int>()) }
    var playlistPicker by remember { mutableStateOf(false) }
    val entries = remember(detail.songs, query, order, vm.downloaded, vm.durationRevision) { order.entries(detail.songs, query, vm::displayDuration) }
    val songs = remember(entries) { entries.map { it.value } }
    val chosen = entries.filter { it.index in selected }.map { it.value }
    val playingId = vm.playback.current?.id
    val source = vm.playback.source
    val collectionKind = when (detail.kind) { "Альбом" -> "album"; "Плейлист" -> "playlist"; else -> null }
    val playingIndex = remember(entries, playingId, source, detail.songs, collectionKind) {
        if (playingId == null) null
        else if (source != null && source.collectionId == detail.id && source.kind == collectionKind) {
            val canonical = source.row(detail.songs, playingId)
            entries.indexOfFirst { it.index == canonical }.takeIf { it >= 0 }
        } else entries.indexOfFirst { it.value.id == playingId }.takeIf { it >= 0 }
    }
    val configuration = androidx.compose.ui.platform.LocalConfiguration.current
    val split = configuration.screenWidthDp >= 950 && configuration.screenWidthDp > configuration.screenHeightDp
    val firstSong = (if (split) 1 else 2) + detail.albums.size + if (detail.loading) 1 else 0
    val scroll = rememberLazyListState()
    val target = vm.focusOnSource
    LaunchedEffect(target, detail.loading, query, order, detail.songs, split) {
        if (target == null || target.first.collectionId != detail.id || target.first.kind != collectionKind || detail.loading) return@LaunchedEffect
        if (query.isNotEmpty() || order != SongOrder.original) {
            query = ""; order = SongOrder.original
            return@LaunchedEffect
        }
        val row = target.first.row(detail.songs, target.second)
        if (row != null) scroll.scrollToItem(firstSong + row)
        else if (detail.available) vm.notice = tr("Трека больше нет в этом списке")
        vm.finishSourceFocus()
    }
    var revealId by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(revealId, songs) {
        revealId?.let { id ->
            val index = if (id == vm.playback.current?.id) playingIndex ?: -1 else songs.indexOfFirst { it.id == id }
            if (index >= 0) scroll.animateScrollToItem(firstSong + index)
            revealId = null
        }
    }
    if (playlistPicker) PlaylistPicker(vm, chosen) { playlistPicker = false }
    var toolsOpen by rememberSaveable(detail.title) { mutableStateOf(false) }
    val header: @Composable () -> Unit = {
        Column(Modifier.fillMaxWidth().padding(bottom = 10.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
            Cover(detail.cover, vm.client, Modifier.fillMaxWidth().aspectRatio(if (split) 1.25f else 1.75f))
            Spacer(Modifier.height(4.dp))
            val year = if (detail.kind == "Альбом") vm.albums.firstOrNull { it.id == detail.id }?.year else null
            Text(listOfNotNull(tr(detail.kind), year?.toString()).joinToString(" / "), color = Muted, fontFamily = ListeningMono, style = MaterialTheme.typography.labelSmall)
            Text(detail.title, fontFamily = ListeningMono, fontWeight = FontWeight.SemiBold, fontSize = 31.sp, lineHeight = 35.sp)
            detail.artist?.let { Text(tr(it), color = Muted, style = MaterialTheme.typography.titleMedium) }
            if (detail.songs.isNotEmpty()) {
                Spacer(Modifier.height(2.dp))
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Button(onClick = { vm.playDetail(entries, songs.indexOfFirst(vm::isPlayable)) }, enabled = songs.any(vm::isPlayable), modifier = Modifier.heightIn(min = 48.dp)) {
                        Icon(Icons.Rounded.PlayArrow, null, Modifier.size(18.dp)); Spacer(Modifier.width(6.dp)); Text(tr("Слушать"))
                    }
                    FilledTonalButton(onClick = { vm.playDetail(entries, songs.indexOfFirst(vm::isPlayable), shuffle = true) }, enabled = songs.any(vm::isPlayable), modifier = Modifier.heightIn(min = 48.dp)) {
                        Icon(Icons.Rounded.Shuffle, null, Modifier.size(18.dp)); Spacer(Modifier.width(6.dp)); Text(tr("Перемешать"))
                    }
                }
            }
            if (detail.kind == "Альбом" && !isLocalId(detail.id) && vm.client != null) {
                detail.checkedAt?.let { time ->
                    val stamp = android.text.format.DateFormat.getTimeFormat(LocalContext.current).format(java.util.Date(time))
                    Text(tr(if (detail.cached) "Сохранённая версия от {time}" else "Проверено в {time}", "time" to stamp),
                        color = Muted, style = MaterialTheme.typography.bodySmall)
                }
                if (!detail.loading && !vm.offline) TextButton(onClick = vm::checkAlbum) { Text(tr("Проверить обновления")) }
                if (detail.addedIds.isNotEmpty()) TextButton(onClick = { query = ""; revealId = detail.addedIds.first() }) {
                    Text(tr("Новых треков: {n} · Показать", "n" to detail.addedIds.size))
                }
            }
            if ((isAlbum || detail.kind == "Плейлист") && isLocalId(detail.id)) {
                if (!isAlbum) {
                    val exportable = vm.canExportPlaylist(detail.id)
                    TextButton(onClick = { export.launch(detail.title.replace(Regex("[^\\p{L}\\p{N} ._-]"), "_") + ".nocturneplaylist") }, enabled = exportable) {
                        Text(tr("Экспортировать с файлами"))
                    }
                    if (!exportable) Text(tr("Для переноса нужны локальные аудиофайлы всех треков."), color = Muted)
                }
                TextButton(onClick = { deleting = true }) { Text(tr(if (isAlbum) "Удалить альбом" else "Удалить плейлист")) }
            }
            if (detail.kind == "Плейлист" && !isLocalId(detail.id) && vm.client != null && !detail.loading && detail.available) {
                val pinned = detail.id in vm.pinnedIds
                TextButton(onClick = vm::togglePin) {
                    Text(tr(if (pinned) "Снять закрепление" else "Хранить на устройстве"))
                }
                if (pinned) {
                    val ready = remember(detail.songs, vm.downloaded) {
                        val complete = vm.downloaded.mapTo(hashSetOf()) { it.id }
                        detail.songs.count { it.id in complete }
                    }
                    Text(tr("Готово {ready} из {total}", "ready" to ready, "total" to detail.songs.size),
                        color = Muted, style = MaterialTheme.typography.bodySmall)
                    if (ready < detail.songs.size) TextButton(onClick = vm::retryPin) { Text(vm.pinStatus()) }
                }
            }
        }
    }
    Row(Modifier.fillMaxSize()) {
        if (split) Column(Modifier.fillMaxWidth(.36f).verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 10.dp)) { header() }
        LazyColumn(state = scroll, modifier = Modifier.weight(1f).fillMaxHeight().testTag("detail_list"),
            contentPadding = PaddingValues(horizontal = 20.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            if (!split) item { header() }
            if (detail.loading) item { Loading() }
            items(detail.albums, key = { it.id }) { AlbumRow(it, vm) }
            if (detail.songs.isNotEmpty()) item {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            SectionTitle(tr("Треки"))
                            val duration = remember(songs, vm.downloaded, vm.durationRevision) { songs.sumOf { vm.displayDuration(it) ?: 0.0 } }
                            Text(tr("Треков: {n}", "n" to songs.size) + if (duration > 0) " · ${timeLabel((duration * 1000).toLong())}" else "",
                                style = MaterialTheme.typography.bodySmall, color = Muted)
                        }
                        if (!isLocalId(detail.id) && vm.client != null && !vm.offline) {
                            val missing = detail.songs.any { !vm.isDownloaded(it) }
                            IconButton(onClick = { vm.download(detail.songs) }, enabled = missing && vm.downloading.isEmpty()) {
                                Icon(if (missing) Icons.Rounded.Download else Icons.Rounded.DownloadDone, tr(if (missing) "Скачать" else "Скачано"))
                            }
                        }
                        IconToggleButton(checked = toolsOpen, onCheckedChange = { toolsOpen = it }) {
                            Icon(Icons.Rounded.Tune, tr("Порядок треков"))
                        }
                    }
                    if (toolsOpen) {
                        OutlinedTextField(query, { query = it }, label = { Text(tr("Поиск в списке")) }, singleLine = true, modifier = Modifier.fillMaxWidth().testTag("album_filter"))
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Box {
                                TextButton(onClick = { sorting = true }) { Text(tr(order.label)) }
                                DropdownMenu(expanded = sorting, onDismissRequest = { sorting = false }) {
                                    SongOrder.entries.forEach { value -> DropdownMenuItem(text = { Text(tr(value.label)) }, onClick = { order = value; sorting = false }) }
                                }
                            }
                            TextButton(onClick = { query = ""; revealId = vm.playback.current?.id }, enabled = detail.songs.any { it.id == vm.playback.current?.id }) { Text(tr("Текущий трек")) }
                        }
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text("${songs.size} / ${detail.songs.size}", color = Muted, modifier = Modifier.weight(1f))
                            TextButton(onClick = { selecting = !selecting; selected = emptySet() }) { Text(tr(if (selecting) "Готово" else "Выбрать")) }
                            if (selecting) TextButton(onClick = { selected = entries.map { it.index }.toSet() }) { Text(tr("Выбрать все")) }
                        }
                        if (selecting) {
                            Text(tr("Выбрано: {n}", "n" to chosen.size), color = Muted)
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                OutlinedButton(onClick = { vm.appendToQueue(chosen) }, enabled = chosen.isNotEmpty()) { Text(tr("В очередь")) }
                                OutlinedButton(onClick = { vm.download(chosen) }, enabled = chosen.isNotEmpty() && vm.client != null && !vm.offline) { Text(tr("Скачать")) }
                            }
                            if (detail.kind == "Плейлист" && isLocalId(detail.id)) {
                                OutlinedButton(onClick = { vm.removeDeviceEntries(selected); selected = emptySet() }, enabled = selected.isNotEmpty()) { Text(tr("Убрать из плейлиста")) }
                            }
                            OutlinedButton(onClick = { playlistPicker = true }, enabled = chosen.isNotEmpty() && chosen.all(vm::canSave) && chosen.map { isLocalId(it.id) }.distinct().size == 1) { Text(tr("Добавить в плейлист")) }
                        }
                    }
                }
            }
            itemsIndexed(entries, key = { _, entry -> "track-" + entry.index }) { index, entry ->
                val song = entry.value
                Row(verticalAlignment = Alignment.CenterVertically) {
                    if (selecting) Checkbox(modifier = Modifier.testTag("select_song_${song.id}"), checked = entry.index in selected,
                        onCheckedChange = { selected = if (it) selected + entry.index else selected - entry.index })
                    Box(Modifier.weight(1f)) { SongRow(song, vm, number = index + 1, current = index == playingIndex, rowTag = "song_entry_" + entry.index) { vm.playDetail(entries, index) } }
                }
            }
            if (!detail.loading && detail.albums.isEmpty() && detail.songs.isEmpty()) item { EmptyState(tr("Пока пусто"), tr("Здесь появится твоя музыка.")) }
        }
    }
}

@Composable private fun PlaylistRow(vm: MusicViewModel, playlist: Playlist) {
    val count = tr("Треков: {n}", "n" to playlist.songCount)
    val subtitle = if (isLocalId(playlist.id)) tr("На этом устройстве") + " · " + count else count
    MusicRow(playlist.name, subtitle, playlist.coverArt, vm.client) { vm.openPlaylist(playlist) }
}

@Composable private fun CreatePlaylistDialog(local: Boolean, close: () -> Unit, create: (String) -> Unit) {
    var name by rememberSaveable { mutableStateOf("") }
    AlertDialog(onDismissRequest = close, title = { Text(tr(if (local) "Новый плейлист на устройстве" else "Новый плейлист на сервере")) },
        text = { OutlinedTextField(name, { name = it }, singleLine = true, label = { Text(tr("Название")) }) },
        confirmButton = { TextButton(enabled = name.isNotBlank(), onClick = { create(name.trim()) }) { Text(tr("Создать")) } },
        dismissButton = { TextButton(onClick = close) { Text(tr("Отмена")) } })
}

@Composable private fun PlaylistPicker(vm: MusicViewModel, songs: List<Song>, close: () -> Unit) {
    val local = songs.all { isLocalId(it.id) }
    var creating by rememberSaveable { mutableStateOf(false) }
    if (creating) {
        CreatePlaylistDialog(local, { creating = false }) { name -> vm.createPlaylist(name, songs, local); close() }
        return
    }
    AlertDialog(onDismissRequest = close, title = { Text(tr("Добавить в плейлист")) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState())) {
            TextButton(onClick = { creating = true }) { Text(tr(if (local) "Новый плейлист на устройстве" else "Новый плейлист на сервере")) }
            (if (local) vm.devicePlaylists else vm.playlists).forEach { playlist ->
                TextButton(onClick = { vm.addToPlaylist(playlist, songs); close() }) { Text(playlist.name) }
            }
        }
    }, confirmButton = { TextButton(onClick = close) { Text(tr("Готово")) } })
}

@Composable private fun SongRow(song: Song, vm: MusicViewModel, number: Int? = null, current: Boolean = vm.playback.current?.id == song.id, rowTag: String? = null, action: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    var information by remember { mutableStateOf(false) }
    var playlistPicker by remember { mutableStateOf(false) }
    if (playlistPicker) PlaylistPicker(vm, listOf(song)) { playlistPicker = false }
    if (information) SongInformationDialog(song, vm) { information = false }
    val playable = vm.isPlayable(song)
    val accent = MaterialTheme.colorScheme.primary
    Row(
        Modifier.fillMaxWidth().then(if (rowTag == null) Modifier else Modifier.testTag(rowTag)).heightIn(min = 48.dp).clickable { if (playable) action() else vm.notice = tr("Трек не скачан — недоступен без сети") }
            .alpha(if (playable) 1f else 0.4f).padding(vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (number == null) Cover(song.coverArt, vm.client, Modifier.size(48.dp))
        else Box(Modifier.width(30.dp), contentAlignment = Alignment.Center) {
            if (current) Icon(Icons.Rounded.GraphicEq, tr("Текущий трек"), tint = accent, modifier = Modifier.size(20.dp))
            else Text(number.toString().padStart(2, '0'), fontFamily = ListeningMono, color = Muted, style = MaterialTheme.typography.labelMedium)
        }
        Column(Modifier.weight(1f).padding(horizontal = 12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(song.title, fontFamily = ListeningMono, color = if (current) accent else Ink, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.titleSmall)
            val artist = tr(song.artist)
            Text(if (song.id in vm.webEntries && !vm.isDownloaded(song)) "$artist · ${tr("Онлайн")}" else artist,
                color = Muted, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodySmall)
        }
        if (vm.isDownloaded(song)) Icon(Icons.Rounded.DownloadDone, tr("Скачано"), tint = Muted, modifier = Modifier.size(18.dp))
        key(vm.durationRevision) { Text(timeLabel(((vm.displayDuration(song) ?: 0.0) * 1000).toLong()), color = Muted, style = MaterialTheme.typography.bodySmall) }
        Box {
            IconButton(onClick = { menu = true }) { Icon(Icons.Rounded.MoreVert, tr("Действия с треком"), tint = Muted) }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                DropdownMenuItem(text = { Text(tr("Информация о треке")) }, onClick = { menu = false; information = true })
                if (!isLocalId(song.id) && !song.id.startsWith("radio:") && vm.client != null && !vm.offline) {
                    DropdownMenuItem(text = { Text(tr("Перескачать и перезапустить")) }, enabled = vm.repairingSongID == null, onClick = { menu = false; vm.repairTrack(song) })
                }
                DropdownMenuItem(text = { Text(tr("Сыграть следующим")) }, onClick = { menu = false; vm.playNext(listOf(song)) })
                DropdownMenuItem(text = { Text(tr("В конец очереди")) }, onClick = { menu = false; vm.appendToQueue(listOf(song)) })
                if (!isLocalId(song.id) && !song.id.startsWith("radio:") && vm.client != null && !vm.offline) {

                    DropdownMenuItem(text = { Text(tr("Микс по треку")) }, onClick = { menu = false; vm.playMix(song) })
                    DropdownMenuItem(text = { Text(tr("Поделиться")) }, onClick = { menu = false; vm.share(song) })
                    if (vm.isAutomatic(song)) DropdownMenuItem(text = { Text(tr("Сохранить для офлайна")) }, onClick = { menu = false; vm.download(listOf(song)) })
                    if (!vm.isDownloaded(song)) DropdownMenuItem(text = { Text(tr("Скачать")) }, onClick = { menu = false; vm.download(listOf(song)) })
                }
                vm.webEntries[song.id]?.let { entry ->
                    if (entry.status in setOf(WebTracks.Status.online, WebTracks.Status.removed, WebTracks.Status.failed))
                        DropdownMenuItem(text = { Text(tr("Скачать")) }, onClick = { menu = false; vm.downloadWeb(entry.link) })
                }
                if (vm.canSave(song)) {
                    DropdownMenuItem(text = { Text(tr("Добавить в плейлист")) }, onClick = { menu = false; playlistPicker = true })
                    DropdownMenuItem(text = { Text(tr(if (vm.isStarred(song)) "Убрать из избранного" else "В избранное")) },
                        onClick = { menu = false; vm.toggleStar(song) })
                }
                if (vm.isDownloaded(song)) DropdownMenuItem(text = { Text(tr("Удалить загрузку")) }, enabled = vm.repairingSongID != song.id, onClick = { menu = false; vm.removeDownload(song) })
                if (isLocalId(song.id)) DropdownMenuItem(text = { Text(tr(if (song.id in vm.webEntries) "Удалить ссылку из медиатеки" else "Удалить с телефона")) }, onClick = { menu = false; vm.removeLocal(song) })
            }
        }
    }
}

@Composable private fun SearchScreen(vm: MusicViewModel) {
    val keyboard = androidx.compose.ui.platform.LocalSoftwareKeyboardController.current
    var query by rememberSaveable { mutableStateOf("") }
    LaunchedEffect(query, vm.local, vm.downloaded, vm.offline, vm.playlists, vm.devicePlaylists) { vm.search(query.trim()) }
    LazyColumn(Modifier.widthIn(max = 800.dp).fillMaxWidth().testTag("search_page"),
        contentPadding = PaddingValues(horizontal = 18.dp, vertical = 16.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        item { ListeningPageTitle(tr("Поиск")) }
        item {
            OutlinedTextField(
                query, { query = it }, placeholder = { Text(tr("Трек, альбом, артист или плейлист")) },
                leadingIcon = { Icon(Icons.Rounded.Search, null, tint = MaterialTheme.colorScheme.primary) },
                trailingIcon = { if (query.isNotEmpty()) IconButton(onClick = { query = "" }) { Icon(Icons.Rounded.Close, tr("Очистить поиск")) } },
                modifier = Modifier.fillMaxWidth().testTag("catalog_search"),
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                keyboardActions = KeyboardActions(onSearch = { keyboard?.hide() }),
                singleLine = true, shape = rounded(8),
            )
        }
        if (query.isBlank()) {
            val suggestions = vm.recentSongs.ifEmpty { vm.local.ifEmpty { vm.downloaded } }.take(8)
            if (suggestions.isNotEmpty()) {
                val title = if (vm.recentSongs.isNotEmpty()) {
                    if (suggestions.any { it.created != null }) "Недавно добавленные треки" else "Треки альбома"
                } else if (vm.local.isNotEmpty()) "На телефоне" else "Загрузки"
                item { SectionTitle(tr(title)) }
                itemsIndexed(suggestions) { index, song -> SongRow(song, vm) { vm.play(suggestions, index) } }
            }
        }
        else {
            if (vm.searchLoading) item { Loading() }
            if (vm.searchFailed) item {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(tr("Нет связи с сервером"), Modifier.weight(1f), color = Muted)
                    TextButton(onClick = { vm.search(query.trim()) }) { Text(tr("Повторить")) }
                }
            }
            if (vm.search.playlists.isNotEmpty()) item { SectionTitle(tr("Плейлисты")) }
            items(vm.search.playlists) { PlaylistRow(vm, it) }
            if (vm.search.artists.isNotEmpty()) item { SectionTitle(tr("Исполнители")) }
            items(vm.search.artists) { artist -> MusicRow(artist.name, tr("Исполнитель"), artist.coverArt, vm.client) { vm.openArtist(artist) } }
            if (vm.search.albums.isNotEmpty()) item { SectionTitle(tr("Альбомы")) }
            items(vm.search.albums) { AlbumRow(it, vm) }
            if (vm.search.songs.isNotEmpty()) item { SectionTitle(tr("Треки")) }
            itemsIndexed(vm.search.songs) { index, song -> SongRow(song, vm) { vm.play(vm.search.songs, index) } }
            if (vm.moreSearchResults && !vm.searchLoading) item { TextButton(onClick = { vm.search(query.trim(), more = true) }) { Text(tr("Загрузить ещё")) } }
            if (!vm.searchLoading && !vm.searchFailed && vm.search == SearchResult()) item { EmptyState(tr("Ничего не найдено"), tr("Попробуй другое название или исполнителя.")) }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable private fun PlayerScreen(vm: MusicViewModel, initialQueue: Boolean, openAlbum: (Album) -> Unit, openSource: () -> Unit, close: () -> Unit) {
    val state = vm.playback
    val song = state.current ?: return
    var showInformation by remember { mutableStateOf(false) }
    if (showInformation) SongInformationDialog(song, vm) { showInformation = false }
    var showQueue by rememberSaveable { mutableStateOf(initialQueue) }
    var showLyrics by rememberSaveable { mutableStateOf(false) }
    var outputMenu by rememberSaveable { mutableStateOf(false) }
    var showLocalRoutes by rememberSaveable { mutableStateOf(false) }
    val context = LocalContext.current
    val accent = MaterialTheme.colorScheme.primary

    // Фон — по настройке: градиент акцента, размытая обложка или просто фон темы.
    Box(Modifier.fillMaxSize().background(Background)) {
        when (vm.settings.playerBackground) {
            PlayerBackground.gradient -> Box(Modifier.matchParentSize().background(Brush.verticalGradient(listOf(accent.copy(alpha = .22f), Background))))
            // Размытие есть с Android 12; на старых обложка просто сильно притушена — читаемость та же.
            PlayerBackground.cover -> {
                Cover(song.coverArt, vm.client, Modifier.matchParentSize().blur(80.dp).alpha(.6f))
                Box(Modifier.matchParentSize().background(Background.copy(alpha = .80f)))
            }
            PlayerBackground.solid -> Unit
        }
        BoxWithConstraints(Modifier.fillMaxSize().systemBarsPadding()) {
            val inspector = maxWidth >= 900.dp && maxWidth > maxHeight
            val compactLandscape = maxWidth > maxHeight && maxHeight < 420.dp
            BackHandler(inspector && showQueue) { showQueue = false }
            Row(Modifier.fillMaxSize()) {
                Column(Modifier.weight(1f).fillMaxHeight()) {
                    Column(Modifier.fillMaxWidth().testTag("player_header").playerSwipe(onDown = close)) {
                        Box(Modifier.align(Alignment.CenterHorizontally).padding(top = 3.dp).size(32.dp, 4.dp)
                            .clip(CircleShape).background(Muted.copy(alpha = .65f)))
                        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                            PlayerButton(Icons.AutoMirrored.Rounded.ArrowBack, tr("Свернуть"), close)
                            Text(tr("Сейчас играет"), Modifier.weight(1f), fontFamily = ListeningMono,
                                style = MaterialTheme.typography.titleSmall, maxLines = 2)
                            TrackOptions(vm) { showInformation = true }
                            PlayerButton(Icons.AutoMirrored.Rounded.QueueMusic, tr("Очередь"), { showQueue = !showQueue })
                        }
                    }
                    BoxWithConstraints(Modifier.weight(1f).fillMaxWidth().padding(horizontal = 16.dp)) {
                        val wide = (maxWidth >= 480.dp || (compactLandscape && maxWidth >= 432.dp)) && maxWidth > maxHeight * 1.15f
                        PlayerStage(vm, song, wide, constraints.maxHeight, openSource, openAlbum, close,
                            pinTransport = compactLandscape,
                            preview = !compactLandscape && !showQueue && (maxHeight >= 570.dp || wide) && androidx.compose.ui.platform.LocalDensity.current.fontScale <= 1.4f,
                            showQueue = { showQueue = true })
                    }
                    if (compactLandscape) PlayerTransport(vm, Modifier.align(Alignment.CenterHorizontally))
                    PlayerTools(vm, showLyrics = { showLyrics = true }, showOutput = {
                        outputMenu = true
                    })
                }
                if (inspector && showQueue) Surface(Modifier.width(320.dp).fillMaxHeight().testTag("queue_inspector"), color = Surface) {
                    PlayerQueue(vm) { showQueue = false }
                }
            }
            if (!inspector && showQueue) ModalBottomSheet(onDismissRequest = { showQueue = false },
                sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), containerColor = Surface) {
                SystemBarIcons()
                Box(Modifier.testTag("queue_sheet")) { PlayerQueue(vm) { showQueue = false } }
            }
        }
    }
    if (outputMenu) AlertDialog(onDismissRequest = { outputMenu = false }, title = { Text(tr("Аудиовыход")) },
        text = { Column {
            TextButton(onClick = { outputMenu = false; if (!showSystemAudioOutput(context)) showLocalRoutes = true }) { Text(tr("Выбрать устройство")) }
            TextButton(onClick = { outputMenu = false; vm.playback.current?.let(vm::reportSilentPlayback) }) { Text(tr("Пропал звук")) }
            vm.lastSoundReport()?.let { report -> TextButton(onClick = { outputMenu = false; vm.soundReport = report }) { Text(tr("Последний отчёт")) } }
        } }, confirmButton = { TextButton(onClick = { outputMenu = false }) { Text(tr("Готово")) } })
    vm.soundReport?.let { report ->
        AlertDialog(onDismissRequest = { vm.soundReport = null }, title = { Text(tr("Отчёт о звуке")) },
            text = { Text(tr("События последних 30 секунд сохранены на устройстве.")) },
            confirmButton = { TextButton(onClick = {
                context.getSystemService(android.content.ClipboardManager::class.java).setPrimaryClip(android.content.ClipData.newPlainText("Nocturne Player",report))
                vm.soundReport = null
            }) { Text(tr("Скопировать отчёт")) } },
            dismissButton = { TextButton(onClick = { vm.soundReport = null }) { Text(tr("Готово")) } })
    }
    if (showLocalRoutes) LocalOutputDialog { showLocalRoutes = false }
    if (showLyrics) ModalBottomSheet(onDismissRequest = { showLyrics = false }, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), containerColor = Background) {
        LaunchedEffect(song.id) { vm.loadLyrics(song) }
        SystemBarIcons()
        LyricsSheet(vm)
    }
}

private enum class PlayerDrag { Dismiss, ChangeTrack, Ignore }

private fun Modifier.playerSwipe(onDown: () -> Unit, canDismiss: () -> Boolean = { true },
    canScroll: (Float) -> Boolean = { false }, previous: () -> Unit = {}, next: () -> Unit = {},
    horizontal: Boolean = false): Modifier = composed {
    val dismiss by rememberUpdatedState(onDown)
    val atTop by rememberUpdatedState(canDismiss)
    val scrolling by rememberUpdatedState(canScroll)
    val goBack by rememberUpdatedState(previous)
    val goNext by rememberUpdatedState(next)
    pointerInput(horizontal) {
        val threshold = 52.dp.toPx()
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
            var drag: PlayerDrag? = null
            do {
                val touch = awaitPointerEvent(PointerEventPass.Initial).changes.firstOrNull { it.id == down.id } ?: break
                val delta = touch.position - down.position
                val x = kotlin.math.abs(delta.x)
                val y = kotlin.math.abs(delta.y)
                if (drag == null && maxOf(x, y) > viewConfiguration.touchSlop) {
                    // Даже выключенный свайп не должен превращаться в нажатие по альбому.
                    drag = when {
                        x > y * 1.25f -> if (horizontal) PlayerDrag.ChangeTrack else PlayerDrag.Ignore
                        delta.y > x * 1.25f && atTop() -> PlayerDrag.Dismiss
                        scrolling(delta.y) -> return@awaitEachGesture
                        else -> PlayerDrag.Ignore
                    }
                }
                if (drag != null) touch.consume()
                if (!touch.pressed) {
                    if (drag == PlayerDrag.Dismiss && delta.y >= threshold) dismiss()
                    if (drag == PlayerDrag.ChangeTrack && x >= threshold) { if (delta.x < 0) goNext() else goBack() }
                }
            } while (touch.pressed)
        }
    }
}

@Composable private fun PlayerStage(vm: MusicViewModel, song: Song, wide: Boolean, viewportHeight: Int,
    openSource: () -> Unit, openAlbum: (Album) -> Unit, close: () -> Unit, pinTransport: Boolean, preview: Boolean, showQueue: () -> Unit) {
    val scroll = rememberScrollState()
    val album = remember(song, vm.albums, vm.deviceAlbums, vm.playback.source) { vm.albumForSong(song) }
    Layout(modifier = Modifier.fillMaxWidth().testTag("player_stage").verticalScroll(scroll), content = {
        val albumAction = if (album != null) {
            val name = tr("Открыть альбом «{album}»", "album" to album.name)
            Modifier.semantics { contentDescription = name }.clickable(role = Role.Button) { openAlbum(album) }
        } else Modifier
        ListeningArtwork(song, vm, Modifier.fillMaxSize().testTag("player_artwork")
            .playerSwipe(onDown = close, canDismiss = { scroll.value == 0 },
                canScroll = { dy -> if (dy < 0) scroll.canScrollForward else scroll.canScrollBackward },
                previous = vm::previous, next = vm::next, horizontal = vm.settings.coverSwipe).then(albumAction))
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally)) {
            listOf(true to "Пластинка", false to "Обложка").forEach { (record, label) ->
                FilterChip(selected = vm.settings.recordArtwork == record, onClick = { vm.settings.chooseRecordArtwork(record) },
                    modifier = Modifier.testTag(if (record) "art_record" else "art_cover"),
                    label = { Text(tr(label), fontFamily = ListeningMono, style = MaterialTheme.typography.labelLarge) })
            }
        }
        val stageHeight = with(androidx.compose.ui.platform.LocalDensity.current) { viewportHeight.toDp() }
        val metadataHeight = if (pinTransport && wide && stageHeight < 152.dp) stageHeight else 0.dp
        PlayerControls(vm, song, pinTransport, metadataHeight, preview, openSource, showQueue)
    }) { (artContent, pickerContent, controlsContent), limits ->
        // Сначала измеряем настоящий заголовок и кнопки. Оставшаяся высота определяет размер пластинки.
        val width = limits.maxWidth
        val gutter = if (wide) 24.dp.roundToPx() else 0
        // В альбомной ориентации сохраняем четыре области касания по 48 dp и центральную кнопку.
        val transportWidth = 4 * 48.dp.roundToPx() + 68.dp.roundToPx()
        val artWidth = if (wide) minOf((width * .42f).toInt(), width - gutter - transportWidth) else width
        val controlsWidth = if (wide) width - artWidth - gutter else width
        val controls = controlsContent.measure(Constraints.fixedWidth(controlsWidth))
        val picker = pickerContent.measure(Constraints.fixedWidth(artWidth))
        val spacing = 6.dp.roundToPx()
        val textHeight = if (wide) 0 else controls.height + spacing
        val available = viewportHeight - textHeight - picker.height - 2 * spacing
        // Если альбом и переключатель вместе уже не помещаются, переключатель доступен прокруткой.
        val foldPicker = pinTransport && wide && available < 80.dp.roundToPx()
        val preferredArt = if (foldPicker) (viewportHeight - 2 * spacing).coerceAtLeast(0) else available.coerceAtLeast(80.dp.roundToPx())
        val artSize = minOf(artWidth, 430.dp.roundToPx(), preferredArt)
        val art = artContent.measure(Constraints.fixed(artSize, artSize))
        val pickerOffset = if (foldPicker) viewportHeight else art.height
        val artHeight = pickerOffset + picker.height
        val contentHeight = if (wide) maxOf(artHeight, controls.height) else artHeight + spacing + controls.height
        val height = maxOf(viewportHeight, contentHeight + 2 * spacing)
        layout(width, height) {
            val top = when {
                pinTransport && wide -> 0
                wide -> (height - artHeight) / 2
                else -> (height - contentHeight) / 2
            }
            art.placeRelative((artWidth - art.width) / 2, if (foldPicker) (viewportHeight - art.height) / 2 else top)
            picker.placeRelative(0, top + pickerOffset)
            if (wide) controls.placeRelative(artWidth + gutter, if (pinTransport) 0 else (height - controls.height) / 2)
            else controls.placeRelative(0, top + artHeight + spacing)
        }
    }
}

@Composable private fun TrackOptions(vm: MusicViewModel, showInformation: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    var timer by remember { mutableStateOf(false) }
    val timerOn = vm.sleepAt != null || vm.sleepAtTrackEnd
    Box {
        PlayerButton(Icons.Rounded.MoreVert, tr("Действия с треком"), { menu = true }, if (timerOn) MaterialTheme.colorScheme.primary else Ink)
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            DropdownMenuItem(text = { Text(tr("Восстановить звук")) }, onClick = {
                menu = false; vm.playback.current?.let(vm::restoreAudioOutput)
            })
            DropdownMenuItem(text = { Text(tr("Информация о треке")) }, onClick = { menu = false; showInformation() })
            DropdownMenuItem(text = { Text(tr(if (timerOn) "Таймер включён" else "Таймер сна")) }, onClick = { menu = false; timer = true })
        }
        DropdownMenu(expanded = timer, onDismissRequest = { timer = false }) {
            if (timerOn) DropdownMenuItem(text = { Text(tr("Выключить таймер")) }, onClick = { timer = false; vm.setSleepTimer(null) })
            DropdownMenuItem(text = { Text(tr("В конце трека")) }, onClick = { timer = false; vm.setSleepTimer(0) })
            listOf(15, 30, 45, 60, 90).forEach { minutes ->
                DropdownMenuItem(text = { Text(tr("{n} мин", "n" to minutes)) }, onClick = { timer = false; vm.setSleepTimer(minutes) })
            }
        }
    }
}

internal fun speedText(value: Float): String = java.text.NumberFormat.getNumberInstance(appLocale()).format(value) + "×"

@Composable private fun PlayerTools(vm: MusicViewModel, showLyrics: () -> Unit, showOutput: () -> Unit) {
    var speedMenu by remember { mutableStateOf(false) }
    Surface(color = Surface) {
        BoxWithConstraints(Modifier.fillMaxWidth()) {
            val rate = speedText(vm.settings.speed)
            val lyrics = tr("Текст песни")
            val speed = tr("Скорость {speed}", "speed" to rate)
            val output = tr("Аудиовыход")
            val measurer = rememberTextMeasurer()
            val style = MaterialTheme.typography.labelLarge
            val available = constraints.maxWidth / 3 - with(androidx.compose.ui.platform.LocalDensity.current) { 6.dp.roundToPx() }
            // Сокращаем видимые подписи до того, как Android начнёт переносить отдельные буквы.
            val compact = remember(measurer, available, style, lyrics, speed, output) {
                listOf(lyrics, speed, output).any { measurer.measure(it, style, softWrap = false).size.width > available }
            }
            HorizontalDivider(color = LocalPalette.current.line)
            Row(Modifier.fillMaxWidth().padding(top = 1.dp).testTag("player_tools"), verticalAlignment = Alignment.CenterVertically) {
                PlayerTool(Icons.AutoMirrored.Rounded.Subject, if (compact) tr("Текст") else lyrics, lyrics, "player_lyrics", Modifier.weight(1f), showLyrics)
                Box(Modifier.weight(1f)) {
                    PlayerTool(Icons.Rounded.Speed, if (compact) rate else speed, speed, "speed", Modifier.fillMaxWidth()) { speedMenu = true }
                    DropdownMenu(expanded = speedMenu, onDismissRequest = { speedMenu = false }) {
                        listOf(.5f, .75f, 1f, 1.25f, 1.5f, 1.75f, 2f).forEach { speed ->
                            DropdownMenuItem(text = { Text(speedText(speed)) },
                                trailingIcon = { if (speed == vm.settings.speed) Icon(Icons.Rounded.Check, tr("Выбрано")) },
                                onClick = { vm.setSpeed(speed); speedMenu = false }, modifier = Modifier.testTag("speed_$speed"))
                        }
                    }
                }
                PlayerTool(Icons.Rounded.Speaker, if (compact) tr("Выход") else output, output, "player_output", Modifier.weight(1f), showOutput)
            }
        }
    }
}

@Composable private fun PlayerTool(icon: ImageVector, title: String, spokenTitle: String, tag: String, modifier: Modifier, onClick: () -> Unit) {
    Column(modifier.testTag(tag).semantics { contentDescription = spokenTitle }.clickable(role = Role.Button, onClick = onClick).heightIn(min = 62.dp)
        .padding(horizontal = 3.dp, vertical = 5.dp), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(2.dp, Alignment.CenterVertically)) {
        Icon(icon, null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(22.dp))
        Text(title, modifier = Modifier.clearAndSetSemantics {}, style = MaterialTheme.typography.labelLarge, textAlign = TextAlign.Center)
    }
}

@Composable private fun ListeningArtwork(song: Song, vm: MusicViewModel, modifier: Modifier) {
    if (!vm.settings.recordArtwork) {
        Cover(song.coverArt, vm.client, modifier)
        return
    }
    var rotation by remember(song.coverArt) { mutableFloatStateOf(0f) }
    val playing = vm.playback.playing
    LaunchedEffect(playing, song.coverArt) {
        if (playing && android.animation.ValueAnimator.areAnimatorsEnabled()) {
            var previous = 0L
            while (true) withInfiniteAnimationFrameNanos { now ->
                if (previous != 0L) rotation = (rotation + (now - previous) / 1e9f * 15f) % 360f
                previous = now
            }
        }
    }
    Box(modifier, contentAlignment = Alignment.Center) {
        Canvas(Modifier.fillMaxSize()) {
            val radius = size.minDimension / 2
            drawCircle(Brush.sweepGradient(listOf(Color(0xFF171820), Color(0xFF444754), Color(0xFF14151C),
                Color(0xFF282A34), Color(0xFF464A58), Color(0xFF161820), Color(0xFF171820))))
            val groove = Stroke(width = .65.dp.toPx())
            for (ring in 0..55) drawCircle(Color.White.copy(alpha = if (ring % 7 == 0) .16f else .08f), radius * (.47f + ring * .0094f), style = groove)
        }
        Cover(song.coverArt, vm.client, Modifier.fillMaxSize(.44f).clip(CircleShape).graphicsLayer { rotationZ = rotation })
        Box(Modifier.fillMaxSize(.025f).clip(CircleShape).background(Color(0xFF12141A)))
    }
}

@Composable private fun PlayerQueue(vm: MusicViewModel, close: () -> Unit) {
    val state = vm.playback
    val current = state.current ?: return
    val accent = MaterialTheme.colorScheme.primary
    LazyColumn(contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        item {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(tr("Очередь"), Modifier.weight(1f), fontFamily = ListeningMono, style = MaterialTheme.typography.headlineSmall)
                IconButton(onClick = close, modifier = Modifier.testTag("close_queue")) { Icon(Icons.Rounded.Close, tr("Закрыть")) }
            }
            Text(tr("Сейчас играет"), color = Muted, style = MaterialTheme.typography.labelMedium)
            Row(Modifier.fillMaxWidth().clip(rounded(16)).background(LocalPalette.current.raised).padding(horizontal = 8.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Cover(current.coverArt, vm.client, Modifier.size(40.dp))
                Column(Modifier.weight(1f).padding(8.dp)) {
                    Text(current.title, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(tr(current.artist), color = Muted, maxLines = 1, style = MaterialTheme.typography.bodySmall)
                }
                PlayerButton(if (state.playing) Icons.Rounded.Pause else Icons.Rounded.PlayArrow, tr("Воспроизведение / пауза"), vm::toggle, accent)
            }
        }
        item {
            Text(tr("Дальше"), Modifier.padding(top = 8.dp), color = Muted, style = MaterialTheme.typography.labelMedium)
            if (state.index == state.queue.lastIndex) Text(tr("Это последний трек в очереди."), color = Muted, style = MaterialTheme.typography.bodyMedium)
        }
        itemsIndexed(state.queue.drop(state.index + 1)) { index, entry -> QueueSongRow(entry, vm, state.index + 1 + index) }
        if (state.index > 0) item { Text(tr("Ранее"), color = Muted, style = MaterialTheme.typography.labelMedium) }
        itemsIndexed(state.queue.take(state.index.coerceAtLeast(0))) { index, entry -> QueueSongRow(entry, vm, index) }
    }
}

@Composable private fun PlayerControls(vm: MusicViewModel, song: Song, pinTransport: Boolean, metadataHeight: Dp, preview: Boolean, openSource: () -> Unit, showQueue: () -> Unit) {
    val state = vm.playback
    val accent = MaterialTheme.colorScheme.primary
    var scrub by remember(song.id) { mutableFloatStateOf(-1f) }
    Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
        if (!pinTransport) PlayerSourceLink(vm, openSource)
        Row(Modifier.heightIn(min = metadataHeight), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(song.title, style = MaterialTheme.typography.headlineMedium, fontFamily = ListeningMono, fontWeight = FontWeight.SemiBold)
                Text(tr(song.artist), color = Muted, style = MaterialTheme.typography.titleMedium)
            }
            if (vm.canSave(song)) PlayerButton(
                if (vm.isStarred(song)) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,
                tr(if (vm.isStarred(song)) "Убрать из избранного" else "В избранное"), { vm.toggleStar(song) }, if (vm.isStarred(song)) accent else Ink,
            )
        }
        Column {
            val position = if (scrub >= 0) scrub.toLong() else state.position
            ListeningSeekBar(vm.waveformPath(song), value = position.toFloat(), duration = state.duration,
                onValueChange = { scrub = it }, onValueChangeFinished = { if (scrub >= 0) vm.seek(scrub.toLong()); scrub = -1f })
            Row {
                Text(timeLabel(position), color = Muted, fontFamily = ListeningMono, style = MaterialTheme.typography.bodyMedium)
                Spacer(Modifier.weight(1f))
                Text("−${timeLabel((state.duration - position).coerceAtLeast(0))}", color = Muted, fontFamily = ListeningMono, style = MaterialTheme.typography.bodyMedium)
            }
        }
        if (pinTransport) PlayerSourceLink(vm, openSource)
        else PlayerTransport(vm, Modifier.align(Alignment.CenterHorizontally))
        if (!preview) return@Column
        val nextSong = state.queue.getOrNull(state.index + 1)
        Row(Modifier.fillMaxWidth().clip(rounded(16)).background(Surface).clickable(onClick = showQueue)
            .heightIn(min = 52.dp).padding(horizontal = 12.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.AutoMirrored.Rounded.QueueMusic, null, tint = accent)
            Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                Text(tr("Дальше"), color = Muted, style = MaterialTheme.typography.labelMedium)
                Text(nextSong?.title ?: tr("Это последний трек в очереди."), maxLines = 1,
                    overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.titleSmall)
            }
            Icon(Icons.Rounded.ChevronRight, null, tint = Muted)
        }
    }
}

@Composable private fun PlayerSourceLink(vm: MusicViewModel, openSource: () -> Unit) {
    vm.playbackSource?.let { source ->
        TextButton(onClick = openSource, modifier = Modifier.testTag("player_source"), contentPadding = PaddingValues(horizontal = 4.dp)) {
            Text(tr(if (source.kind == "playlist") "Из плейлиста «{name}»" else "Из альбома «{name}»", "name" to source.title),
                maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
            Icon(Icons.Rounded.ChevronRight, null, Modifier.size(18.dp))
        }
    }
}

@Composable private fun PlayerTransport(vm: MusicViewModel, modifier: Modifier) {
    val state = vm.playback
    val accent = MaterialTheme.colorScheme.primary
    Row(modifier.widthIn(max = 360.dp).fillMaxWidth().testTag("player_transport"),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween) {
        ModeButton(Icons.Rounded.Shuffle, tr("Перемешивать"), tr(if (state.shuffle) "Включено" else "Выключено"), state.shuffle, vm::toggleShuffle)
        PlayerButton(Icons.Rounded.SkipPrevious, tr("Предыдущий трек"), vm::previous)
        val playLabel = tr(if (state.playing) "Пауза" else "Воспроизвести")
        FilledIconButton(
            onClick = vm::toggle, modifier = Modifier.size(68.dp).semantics { contentDescription = playLabel },
            colors = IconButtonDefaults.filledIconButtonColors(containerColor = accent, contentColor = MaterialTheme.colorScheme.onPrimary),
        ) {
            if (state.buffering) CircularProgressIndicator(Modifier.size(30.dp), color = MaterialTheme.colorScheme.onPrimary)
            else Icon(if (state.playing) Icons.Rounded.Pause else Icons.Rounded.PlayArrow, null, Modifier.size(38.dp))
        }
        PlayerButton(Icons.Rounded.SkipNext, tr("Следующий трек"), vm::next)
        ModeButton(
            if (state.repeat == PlaybackQueue.Repeat.one) Icons.Rounded.RepeatOne else Icons.Rounded.Repeat,
            tr("Режим повтора"), tr(when (state.repeat) { PlaybackQueue.Repeat.off -> "Выключено"; PlaybackQueue.Repeat.one -> "Один трек"; PlaybackQueue.Repeat.all -> "Вся очередь" }),
            state.repeat != PlaybackQueue.Repeat.off, vm::cycleRepeat,
        )
    }
}

@Composable private fun QueueSongRow(song: Song, vm: MusicViewModel, index: Int) {
    var menu by remember(index, song.id) { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.weight(1f).testTag("queue_song_$index").clickable { vm.selectQueue(index) }.heightIn(min = 52.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Cover(song.coverArt, vm.client, Modifier.size(38.dp))
            Column(Modifier.weight(1f).padding(horizontal = 10.dp)) {
                Text(song.title, fontFamily = ListeningMono, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.titleSmall)
                Text(tr(song.artist), maxLines = 1, overflow = TextOverflow.Ellipsis, color = Muted, style = MaterialTheme.typography.bodySmall)
            }
        }
        Box {
            IconButton(onClick = { menu = true }, modifier = Modifier.testTag("queue_options_$index")) { Icon(Icons.Rounded.MoreVert, tr("Действия с треком"), tint = Muted) }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                if (index > vm.playback.index + 1) DropdownMenuItem(text = { Text(tr("Выше")) }, onClick = { menu = false; vm.moveUpcoming(index, -1) })
                if (index > vm.playback.index && index < vm.playback.queue.lastIndex) DropdownMenuItem(text = { Text(tr("Ниже")) }, onClick = { menu = false; vm.moveUpcoming(index, 1) })
                DropdownMenuItem(text = { Text(tr("Убрать из очереди")) }, onClick = { menu = false; vm.removeFromQueue(index) })
            }
        }
    }
}

@Composable private fun ListeningPageTitle(title: String, modifier: Modifier = Modifier) {
    Text(title, modifier, fontFamily = ListeningMono, fontWeight = FontWeight.SemiBold,
        style = MaterialTheme.typography.headlineLarge, fontSize = 36.sp, lineHeight = 43.sp)
}

@Composable private fun ModeButton(icon: ImageVector, label: String, status: String, active: Boolean, onClick: () -> Unit) {
    IconButton(onClick = onClick, modifier = Modifier.semantics { stateDescription = status }) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(icon, label, tint = if (active) MaterialTheme.colorScheme.primary else Ink, modifier = Modifier.size(27.dp))
            if (active) Box(Modifier.size(5.dp).background(MaterialTheme.colorScheme.primary, CircleShape))
        }
    }
}

@Composable private fun PlayerButton(icon: ImageVector, label: String, click: () -> Unit, tint: Color = Ink) {
    IconButton(onClick = click) { Icon(icon, label, tint = tint, modifier = Modifier.size(27.dp)) }
}

@Composable internal fun Cover(id: String?, client: NavidromeClient?, modifier: Modifier = Modifier) {
    val shape = rounded(12)
    val previewCover = demoCoverResource(id)
    if (previewCover != null) {
        androidx.compose.foundation.Image(androidx.compose.ui.res.painterResource(previewCover), null,
            modifier.clip(shape), contentScale = ContentScale.Crop)
        return
    }
    if (id?.startsWith("demo-") == true) {
        val seed = id.last().digitToIntOrNull() ?: 0
        val palettes = listOf(Color(0xFF95647E), Color(0xFFC8AB78), Color(0xFF7FA9B8), Color(0xFFA66B83), Color(0xFF78619C), Color(0xFF58928A))
        Canvas(modifier.clip(shape)) {
            drawRect(Brush.verticalGradient(listOf(palettes[seed % palettes.size], Color(0xFF142338))))
            drawCircle(Color(0xFFE3C7A0), size.width * .085f, Offset(size.width * .72f, size.height * .28f))
            repeat(4) { layer ->
                val path = Path().apply {
                    moveTo(0f, size.height)
                    for (step in 0..24) {
                        val x = step / 24f * size.width
                        val y = size.height * (.55f + layer * .12f + sin(step * .28f + (seed + layer) * 1.8f) * .1f)
                        lineTo(x, y)
                    }
                    lineTo(size.width, size.height); close()
                }
                drawPath(path, Color(0xFF142338).copy(alpha = .35f + layer * .16f))
            }
        }
    } else {
        val context = LocalContext.current
        val saved = LocalCoverFiles.current
        val source = remember(id, client, saved) { coverSource(id, client, saved) }
        val request = remember(source) {
            ImageRequest.Builder(context).data(source).diskCachePolicy(CachePolicy.DISABLED).crossfade(true).build()
        }
        Box(modifier.clip(shape).background(LocalPalette.current.raised), contentAlignment = Alignment.Center) {
            Icon(Icons.Rounded.MusicNote, null, tint = Muted, modifier = Modifier.fillMaxSize(.35f))
            AsyncImage(request, contentDescription = null, modifier = Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        }
    }
}

@Composable private fun Loading() { Box(Modifier.fillMaxWidth().padding(30.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator() } }

@Composable private fun EmptyState(title: String, subtitle: String) {
    Column(Modifier.fillMaxWidth().padding(vertical = 32.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(Icons.Rounded.MusicNote, null, Modifier.size(44.dp), tint = MaterialTheme.colorScheme.primary)
        Text(title, style = MaterialTheme.typography.titleLarge)
        Text(subtitle, color = Muted, style = MaterialTheme.typography.bodyMedium)
    }
}

@Composable private fun SectionTitle(title: String) { Text(title, fontFamily = ListeningMono, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.titleLarge) }

private fun timeLabel(milliseconds: Long): String {
    val seconds = milliseconds.coerceAtLeast(0) / 1000
    return "${seconds / 60}:${(seconds % 60).toString().padStart(2, '0')}"
}

/**
 * Текст песни. У синхронного текста подсвечивается текущая строка, список едет за ней сам,
 * и по строке можно перемотать — так же, как в приложении на iPhone.
 */
@Composable private fun LyricsSheet(vm: MusicViewModel) {
    val lyrics = vm.lyrics
    val lines = lyrics?.lines.orEmpty()
    val synced = lyrics?.synced == true
    val position = vm.playback.position
    val active = if (synced) lines.indexOfLast { (it.start ?: Int.MAX_VALUE) <= position } else -1
    val listState = rememberLazyListState()
    val scale = vm.settings.lyricsScale
    val lyricStyle = MaterialTheme.typography.bodyLarge.copy(fontSize = 21.sp * scale, lineHeight = 31.sp * scale)
    val context = androidx.compose.ui.platform.LocalConfiguration.current

    LaunchedEffect(active, lines) { if (active >= 0) listState.animateScrollToItem(active) }

    Column(Modifier.widthIn(max = 680.dp).fillMaxWidth().padding(horizontal = 24.dp).padding(bottom = 16.dp).heightIn(min = 150.dp, max = (context.screenHeightDp.dp * .76f).coerceAtLeast(150.dp)), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        SectionTitle(tr("Текст песни"))
        when {
            lyrics == null -> Loading()
            lines.isEmpty() -> Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(tr("Текст для этого трека не найден."), color = Muted)
                // LRCLIB выключен — предлагаем включить прямо здесь, а не прятать это в настройках.
                if (!vm.demo && !vm.offline && !vm.settings.lrclib) {
                    Text(tr("Можно поискать в открытой базе lrclib.net — туда уйдут название и исполнитель."), color = Muted, style = MaterialTheme.typography.bodySmall)
                    FilledTonalButton(onClick = vm::searchLrclib) { Text(tr("Искать в LRCLIB")) }
                }
            }
            else -> LazyColumn(state = listState, modifier = Modifier.fillMaxWidth().testTag("lyrics_lines"), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                itemsIndexed(lines) { index, line ->
                    val start = line.start
                    Text(
                        line.value.ifEmpty { " " },
                        style = lyricStyle,
                        textAlign = if (vm.settings.lyricsCenter) androidx.compose.ui.text.style.TextAlign.Center else null,
                        fontWeight = if (synced && index == active) FontWeight.Bold else FontWeight.Normal,
                        color = if (!synced || index == active) Ink else Muted,
                        modifier = Modifier.fillMaxWidth().testTag("lyric_$index").then(
                            if (synced && start != null) Modifier.semantics { selected = index == active }.clickable { vm.seek(start.toLong()) } else Modifier
                        ),
                    )
                }
            }
        }
    }
}

internal fun demoCoverResource(id: String?) = when (id) {
    "demo-0" -> R.drawable.listening_parallels
    "demo-1" -> R.drawable.listening_hours
    "demo-2" -> R.drawable.listening_relay
    "demo-3" -> R.drawable.listening_tidal
    "demo-4" -> R.drawable.listening_glass
    else -> null
}

/** Обложка своего файла лежит на диске, скачанная — рядом с треком, серверная — по подписанному адресу. */
internal fun coverSource(id: String?, client: NavidromeClient?, saved: Map<String, String>): Any? = when {
    id == null -> null
    id.startsWith("file://") -> android.net.Uri.parse(id)
    id.startsWith(LocalLibrary.FILE_COVER_PREFIX) -> File(id.removePrefix(LocalLibrary.FILE_COVER_PREFIX))
    saved[id] != null -> File(saved.getValue(id))
    else -> client?.cover(id)
}

/**
 * Цвет обложки играющего трека — для акцента «Из обложки». Считается по копии 24×24, как на iPhone.
 * Пока грузится новая обложка, остаётся прежний цвет: акцент не мигает базовым цветом между треками.
 */
@Composable internal fun rememberCoverHue(id: String?, client: NavidromeClient?, saved: Map<String, String>, enabled: Boolean): Pair<Float, Float>? {
    val context = LocalContext.current
    var hue by remember { mutableStateOf<Pair<Float, Float>?>(null) }
    LaunchedEffect(id, client, saved[id], enabled) {
        if (!enabled || id == null || id.startsWith("demo-")) { hue = null; return@LaunchedEffect }
        val source = coverSource(id, client, saved) ?: run { hue = null; return@LaunchedEffect }
        val request = ImageRequest.Builder(context).data(source).size(24).allowHardware(false).build()
        val bitmap = (context.imageLoader.execute(request).drawable as? android.graphics.drawable.BitmapDrawable)?.bitmap
        if (bitmap == null) { hue = null; return@LaunchedEffect }
        val pixels = IntArray(bitmap.width * bitmap.height)
        bitmap.getPixels(pixels, 0, bitmap.width, 0, 0, bitmap.width, bitmap.height)
        hue = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) { app.nocturne.core.CoverColor.vibrant(pixels) }
    }
    return hue
}

@OptIn(ExperimentalLayoutApi::class)
@Composable internal fun AccentPicker(settings: Settings) {
    val main = listOf(AccentTheme.indigo, AccentTheme.cobalt, AccentTheme.iris, AccentTheme.lagoon, AccentTheme.glacier, AccentTheme.orchid, AccentTheme.raspberry, AccentTheme.custom)
    var expanded by rememberSaveable { mutableStateOf(settings.accent !in main) }
    var edit by rememberSaveable { mutableStateOf(false) }
    Column {
        Text(tr("Цвет акцента"), style = MaterialTheme.typography.bodyMedium)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            AccentTheme.entries.filter { (it in main || expanded) && (it != AccentTheme.system || Build.VERSION.SDK_INT >= 31) }.forEach { choice ->
                val selected = settings.accent == choice
                val swatch = if (selected) MaterialTheme.colorScheme.primary else accentColor(choice, LocalPalette.current, customAccent = settings.customAccent)
                FilterChip(selected = selected, modifier = Modifier.testTag("accent_${choice.name}"), onClick = {
                    if (choice == AccentTheme.custom) edit = true else settings.chooseAccent(choice)
                }, leadingIcon = {
                    Box(Modifier.size(18.dp).background(swatch, CircleShape), contentAlignment = Alignment.Center) {
                        if (selected) Icon(Icons.Rounded.Check, null, Modifier.size(14.dp), tint = if (androidx.core.graphics.ColorUtils.calculateLuminance(swatch.toArgb()) > .18) Color.Black else Color.White)
                    }
                }, label = { Text(tr(choice.title)) })
            }
            TextButton(onClick = { expanded = !expanded }) {
                Text(tr("Другие цвета")); Icon(if (expanded) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore, null)
            }
        }
    }
    if (edit) {
        var hex by rememberSaveable { mutableStateOf("%06X".format(settings.customAccent)) }
        val value = hex.takeIf { it.length == 6 }?.toIntOrNull(16)
        val rgb = value ?: settings.customAccent
        AlertDialog(onDismissRequest = { edit = false }, title = { Text(tr("Свой цвет")) }, text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                OutlinedTextField(hex, { input ->
                    val digits = input.removePrefix("#")
                    if (digits.length <= 6 && digits.all { it.digitToIntOrNull(16) != null }) hex = digits.uppercase()
                }, label = { Text("HEX") }, prefix = { Text("#") }, singleLine = true,
                    supportingText = { Text(tr("Шесть символов, например A6ADFF")) },
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Ascii, imeAction = ImeAction.Done),
                    trailingIcon = {
                    Box(Modifier.size(24.dp).background(Color(0xFF000000.toInt() or rgb), CircleShape))
                })
                listOf("Красный" to 16, "Зелёный" to 8, "Синий" to 0).forEach { (name, shift) ->
                    val channel = (rgb shr shift) and 255
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text(tr(name), Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
                        Text(channel.toString(), color = Muted, style = MaterialTheme.typography.labelLarge)
                    }
                    Slider(channel.toFloat(), { new ->
                        val updated = (rgb and (255 shl shift).inv()) or (new.toInt() shl shift)
                        hex = "%06X".format(updated)
                    }, valueRange = 0f..255f, modifier = Modifier.semantics { contentDescription = tr(name); stateDescription = channel.toString() })
                }
            }
        }, confirmButton = { TextButton(enabled = value != null, modifier = Modifier.testTag("custom_confirm"), onClick = { value?.let(settings::chooseCustomAccent); edit = false }) { Text(tr("Готово")) } },
            dismissButton = { TextButton(onClick = { edit = false }) { Text(tr("Отмена")) } })
    }
}

@Composable private fun SongInformationDialog(song: Song, vm: MusicViewModel, close: () -> Unit) {
    val context = LocalContext.current
    var copied by remember { mutableStateOf(false) }
    val current = vm.playback.current?.id == song.id
    val output by produceState<AudioOutputInfo?>(null, current, song.id) {
        if (!current) value = null
        else while (true) {
            value = vm.audioOutput(song)
            kotlinx.coroutines.delay(750)
        }
    }
    fun percent(value: Float?) = value?.let { java.text.NumberFormat.getPercentInstance(appLocale()).format(it) } ?: "—"
    val source = when (vm.trackSource(song)) { SourceKind.local -> tr("Локальный файл"); SourceKind.download -> tr("Скачанная копия"); else -> tr(if (song.id in vm.webEntries) "Аудиоссылка" else "Сервер") }
    val rows = listOf(
        tr("Название") to song.title, tr("Исполнитель") to tr(song.artist), tr("Источник") to source,
        tr("Длительность в каталоге") to (song.duration?.let { timeLabel((it * 1000).toLong()) } ?: "—"),
        tr("Формат оригинала") to (song.suffix?.uppercase() ?: "—"),
        tr("Битрейт оригинала") to (song.bitRate?.let { "$it kbps" } ?: "—"),
        tr("Частота оригинала") to (song.samplingRate?.let { "$it Hz" } ?: "—"),
        tr("Размер оригинала") to (song.size?.let { android.text.format.Formatter.formatFileSize(context, it) } ?: "—"),
    ) + if (current) listOf(tr("Длительность в плеере") to (vm.mediaDuration(song)?.let(::timeLabel) ?: "—")) else emptyList()
    AlertDialog(onDismissRequest = close, title = { Text(tr("Информация о треке")) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (current) output?.let { info ->
                Text(tr("Аудиовыход"), style = MaterialTheme.typography.titleMedium)
                Text(info.routes.joinToString(", ") { tr(it.label) })
                listOf(tr("Системная громкость") to percent(info.systemVolume), tr("Громкость плеера") to percent(info.playerVolume)).forEach { (label, value) ->
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text(label, Modifier.weight(1f)); Text(value)
                    }
                }
                OutlinedButton(onClick = { vm.restoreAudioOutput(song) }, modifier = Modifier.testTag("restore_audio")) { Text(tr("Восстановить звук")) }
                HorizontalDivider()
            }
            rows.forEach { (label, value) -> Column { Text(label, color = Muted, style = MaterialTheme.typography.labelMedium); Text(value) } }
            if (!isLocalId(song.id) && !song.id.startsWith("radio:") && vm.client != null && !vm.offline) {
                TextButton(onClick = { vm.repairTrack(song); close() }, enabled = vm.repairingSongID == null) { Text(tr("Перескачать и перезапустить")) }
            }
        }
    }, confirmButton = { TextButton(onClick = close) { Text(tr("Готово")) } }, dismissButton = {
        TextButton(onClick = {
            val clipboard = context.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
            clipboard.setPrimaryClip(android.content.ClipData.newPlainText("Nocturne Player", vm.trackDiagnostics(song)))
            copied = true
        }) { Text(tr(if (copied) "Скопировано" else "Скопировать диагностику")) }
    })
}
