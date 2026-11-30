package app.nocturne.music

import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.QueueMusic
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import android.os.Build
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.font.FontWeight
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

/**
 * Обложки, скачанные рядом с треками. Через локальное значение, а не параметром: обложку рисуют
 * восемь разных мест, и всем нужен один и тот же список.
 */
internal val LocalCoverFiles = staticCompositionLocalOf<Map<String, String>> { emptyMap() }

@OptIn(ExperimentalMaterial3Api::class)
@Composable internal fun NocturneApp(vm: MusicViewModel) {
    var tab by rememberSaveable { mutableIntStateOf(0) }
    var settingsOpen by rememberSaveable { mutableStateOf(false) }
    var fullPlayer by rememberSaveable { mutableStateOf(false) }
    val accent = MaterialTheme.colorScheme.primary

    if (vm.client == null && !vm.demo && !vm.onDeviceOnly) {
        Surface(color = Background, modifier = Modifier.fillMaxSize()) { ConnectionScreen(vm) {} }
    } else {
        BackHandler(vm.detail != null) { vm.closeDetail() }
        val titles = if (vm.onDeviceOnly) listOf(tr("На телефоне"), tr("Медиатека"), tr("Поиск")) else listOf(tr("Главная"), tr("Медиатека"), tr("Поиск"))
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
                        title = { Text(detail?.kind?.let { tr(it) } ?: titles[tab], fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                        navigationIcon = { if (detail != null) IconButton(onClick = vm::closeDetail) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, tr("Назад")) } },
                        actions = { IconButton(onClick = { settingsOpen = true }) { Icon(Icons.Rounded.Settings, tr("Настройки")) } },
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
                                    .clickable { fullPlayer = true }.padding(10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Cover(song.coverArt, vm.client, Modifier.size(46.dp))
                                Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                                    Text(song.title, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.titleSmall)
                                    Text(tr(song.artist), color = Muted, maxLines = 1, style = MaterialTheme.typography.bodySmall)
                                }
                                PlayerButton(if (vm.playback.playing || vm.playback.buffering) Icons.Rounded.Pause else Icons.Rounded.PlayArrow, tr("Воспроизведение / пауза"), vm::toggle)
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
                                0 -> HomeScreen(vm) { settingsOpen = true }
                                1 -> LibraryScreen(vm)
                                else -> SearchScreen(vm)
                            }
                        }
                    }
                }
            }
        }
    }

    if (settingsOpen) ModalBottomSheet(onDismissRequest = { if (!vm.connecting) settingsOpen = false }, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), containerColor = Surface) {
        SystemBarIcons()
        SettingsScreen(vm) { settingsOpen = false }
    }
    if (fullPlayer && vm.playback.current != null) Dialog(onDismissRequest = { fullPlayer = false }, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        SystemBarIcons()
        Surface(Modifier.fillMaxSize(), color = Background) { PlayerScreen(vm) { fullPlayer = false } }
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

@Composable private fun ConnectionScreen(vm: MusicViewModel, done: () -> Unit) {
    var server by remember { mutableStateOf(vm.client?.credentials?.server?.toString().orEmpty()) }
    var username by remember { mutableStateOf(vm.client?.credentials?.username.orEmpty()) }
    var password by remember { mutableStateOf("") }
    Column(
        Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).imePadding().padding(24.dp).statusBarsPadding(),
        verticalArrangement = Arrangement.spacedBy(18.dp),
    ) {
        Icon(Icons.Rounded.GraphicEq, null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.padding(top = 16.dp).size(64.dp))
        Text("Nocturne Player", style = MaterialTheme.typography.headlineLarge, fontWeight = FontWeight.Bold)
        OutlinedButton(onClick = { vm.useOnDevice(); done() }, enabled = !vm.connecting, modifier = Modifier.fillMaxWidth()) {
            Text(tr("Слушать музыку с телефона — без сервера"))
        }
        Text(tr("Подключить Navidrome"), style = MaterialTheme.typography.titleLarge)
        OutlinedTextField(server, { server = it }, label = { Text(tr("Адрес сервера")) }, placeholder = { Text("https://music.example.com") }, modifier = Modifier.fillMaxWidth(), singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri))
        OutlinedTextField(username, { username = it }, label = { Text(tr("Логин")) }, modifier = Modifier.fillMaxWidth(), singleLine = true)
        OutlinedTextField(password, { password = it }, label = { Text(tr("Пароль Navidrome")) }, modifier = Modifier.fillMaxWidth(), singleLine = true, visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password))
        Button(
            onClick = { vm.connect(server, username, password) { password = ""; done() } },
            enabled = !vm.connecting && server.isNotBlank() && username.isNotBlank() && password.isNotEmpty(),
            modifier = Modifier.fillMaxWidth().height(54.dp), shape = rounded(16),
        ) {
            if (vm.connecting) CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp) else Text(tr("Подключиться"), fontWeight = FontWeight.SemiBold)
        }
        Text(tr("Данные входа зашифрованы ключом из Android Keystore и исключены из резервной копии."), color = Muted, style = MaterialTheme.typography.bodySmall)
        if (vm.client == null) TextButton(onClick = { vm.useDemo(); done() }, enabled = !vm.connecting, modifier = Modifier.fillMaxWidth()) { Text(tr("Посмотреть демоверсию")) }

    }
}

/** «Играло на компьютере»: трек и место, где остановились на другом устройстве. */
@Composable private fun RemoteQueueBanner(vm: MusicViewModel, remote: app.nocturne.core.RemoteQueue) {
    val song = remote.songs.firstOrNull { it.id == remote.currentId } ?: remote.songs.first()
    val seconds = remote.positionMillis / 1000
    val fromComputer = remote.changedBy == "NocturneDesktop"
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

@Composable private fun HomeScreen(vm: MusicViewModel, settings: () -> Unit) {
    val onDisk = remember(vm.local, vm.downloaded) { vm.local + vm.downloaded }
    if (vm.onDeviceOnly || vm.offline) {
        LazyColumn(contentPadding = PaddingValues(24.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            item { OfflineBanner(vm) }
            item {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(if (vm.offline) tr("Доступно без сети") else tr("Моя музыка"), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                    if (onDisk.isNotEmpty()) IconButton(onClick = { vm.play(onDisk, 0, shuffle = true) }) { Icon(Icons.Rounded.Shuffle, tr("Перемешать всё")) }
                }
            }
            item { LocalControls(vm) }
            if (onDisk.isEmpty()) item { Text(tr("На телефоне пока нет музыки"), color = Muted) }
            itemsIndexed(onDisk) { index, song -> SongRow(song, vm) { vm.play(onDisk, index) } }
        }
        return
    }
    LazyVerticalGrid(GridCells.Adaptive(148.dp), contentPadding = PaddingValues(24.dp), horizontalArrangement = Arrangement.spacedBy(16.dp), verticalArrangement = Arrangement.spacedBy(22.dp)) {
        if (vm.demo) item(span = { GridItemSpan(maxLineSpan) }) {
            Column(Modifier.fillMaxWidth().clip(rounded(18)).background(Surface).clickable(onClick = settings).padding(18.dp)) {
                Text(tr("Твоя музыка будет здесь"), fontWeight = FontWeight.SemiBold)
                Text(tr("Демоверсия · Подключить Navidrome"), color = Muted, style = MaterialTheme.typography.bodySmall)
            }
        }
        if (vm.starred.isNotEmpty()) {
            item(span = { GridItemSpan(maxLineSpan) }) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(tr("Любимые треки"), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                    IconButton(onClick = { vm.play(vm.starred, 0) }) { Icon(Icons.Rounded.PlayArrow, tr("Слушать избранное")) }
                }
            }
            items(vm.starred.take(4), span = { GridItemSpan(maxLineSpan) }, key = { "starred-${it.id}" }) { song ->
                SongRow(song, vm) { vm.play(vm.starred, vm.starred.indexOf(song)) }
            }
        }
        item(span = { GridItemSpan(maxLineSpan) }) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(tr("Недавно добавлено"), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                IconButton(onClick = { vm.refresh() }, enabled = !vm.loading && !vm.demo) { Icon(Icons.Rounded.Refresh, tr("Обновить")) }
            }
        }
        items(vm.albums, key = { it.id }) { AlbumCard(it, vm) }
        if (vm.recentSongs.isNotEmpty()) {
            item(span = { GridItemSpan(maxLineSpan) }) { SectionTitle(tr(if (vm.recentSongs.any { it.created != null }) "Недавно добавленные треки" else "Треки альбома")) }
            items(vm.recentSongs, key = { "recent-track-" + it.id }, span = { GridItemSpan(maxLineSpan) }) { song ->
                SongRow(song, vm) { vm.play(vm.recentSongs, vm.recentSongs.indexOf(song)) }
            }
        }
        if (vm.loading) item(span = { GridItemSpan(maxLineSpan) }) { Loading() }
        if (!vm.loading && vm.albums.isEmpty()) item(span = { GridItemSpan(maxLineSpan) }) { EmptyState(tr("Здесь пока тихо"), tr("Добавь музыку в Navidrome и обнови медиатеку.")) }
        if (vm.hasMore) item(span = { GridItemSpan(maxLineSpan) }) { TextButton(onClick = { vm.refresh(more = true) }, enabled = !vm.loading) { Text(tr("Загрузить ещё")) } }
    }
}

@Composable private fun AlbumCard(album: Album, vm: MusicViewModel) {
    Column(Modifier.clickable { vm.openAlbum(album) }, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Cover(album.coverArt, vm.client, Modifier.fillMaxWidth().aspectRatio(1f))
        Text(album.name, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.titleSmall)
        Text(tr(album.artist), maxLines = 1, overflow = TextOverflow.Ellipsis, color = Muted, style = MaterialTheme.typography.bodySmall)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable private fun LibraryScreen(vm: MusicViewModel) {
    // Своё и скачанное — первыми: за ними лезут чаще всего, особенно когда сети нет.
    val categories = remember(vm.onDeviceOnly, vm.offline, vm.settings.language) {
        when {
            vm.onDeviceOnly -> listOf(tr("На телефоне"))
            vm.offline -> listOf(tr("На телефоне"), tr("Загрузки"), tr("Плейлисты"))
            else -> listOf(tr("На телефоне"), tr("Загрузки"), tr("Альбомы"), tr("Артисты"), tr("Плейлисты"), tr("Избранное"))
        }
    }
    var category by rememberSaveable { mutableIntStateOf(0) }
    val current = categories.getOrElse(category) { categories.first() }

    LazyColumn(contentPadding = PaddingValues(24.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        item {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.horizontalScroll(rememberScrollState())) {
                categories.forEachIndexed { index, title ->
                    val badge = when (title) {
                        tr("На телефоне") -> vm.local.size
                        tr("Загрузки") -> vm.downloaded.size
                        else -> 0
                    }
                    FilterChip(
                        selected = current == title,
                        onClick = { category = index },
                        label = { Text(if (badge > 0) "$title · $badge" else title) },
                    )
                }
            }
        }
        item { OfflineBanner(vm) }
        when (current) {
            tr("На телефоне") -> localSection(vm)
            tr("Загрузки") -> downloadsSection(vm)
            tr("Альбомы") -> {
                items(vm.albums, key = { it.id }) { AlbumRow(it, vm) }
                if (vm.hasMore) item { TextButton(onClick = { vm.refresh(true) }, enabled = !vm.loading) { Text(tr("Загрузить ещё")) } }
            }
            tr("Артисты") -> items(vm.artists, key = { it.id }) { artist ->
                MusicRow(artist.name, tr("Альбомов: {n}", "n" to artist.albumCount), artist.coverArt, vm.client) { vm.openArtist(artist) }
            }
            tr("Плейлисты") -> {
                if (vm.playlists.isEmpty()) item { EmptyState(tr("Плейлистов пока нет"), tr("Плейлисты из Navidrome появятся здесь.")) }
                items(vm.playlists, key = { it.id }) { playlist ->
                    MusicRow(playlist.name, tr("Треков: {n}", "n" to playlist.songCount), playlist.coverArt, vm.client) { vm.openPlaylist(playlist) }
                }
            }
            else -> {
                if (vm.starred.isEmpty()) item { EmptyState(tr("Избранного пока нет"), tr("Отмечай треки сердцем — они соберутся здесь.")) }
                itemsIndexed(vm.starred) { index, song -> SongRow(song, vm) { vm.play(vm.starred, index) } }
            }
        }
    }
}

private fun androidx.compose.foundation.lazy.LazyListScope.localSection(vm: MusicViewModel) {
    item { LocalControls(vm) }
    if (vm.local.isEmpty()) {
        item { EmptyState(tr("На телефоне пока нет музыки"), tr("Добавь файлы или папку кнопками выше. Поддерживаются MP3, M4A, AAC, FLAC, WAV, OGG.")) }
    } else {
        item { Text(tr("Треков: {n}", "n" to vm.local.size), color = Muted, style = MaterialTheme.typography.bodySmall) }
        itemsIndexed(vm.local) { index, song -> SongRow(song, vm) { vm.play(vm.local, index) } }
    }
}

private fun androidx.compose.foundation.lazy.LazyListScope.downloadsSection(vm: MusicViewModel) {
    item {
        Text(
            tr("Треки с сервера, сохранённые для прослушивания без сети.") +
                if (vm.downloading.isNotEmpty()) tr(" Сейчас скачивается: {n}.", "n" to vm.downloading.size) else "",
            color = Muted, style = MaterialTheme.typography.bodySmall,
        )
    }
    if (vm.downloaded.isEmpty()) {
        item { EmptyState(tr("Загрузок пока нет"), tr("Открой альбом и нажми «Скачать», чтобы слушать без сети.")) }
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

@Composable private fun LocalControls(vm: MusicViewModel) {
    val files = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris: List<Uri> -> vm.importMusic(uris) }
    val folder = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri: Uri? -> uri?.let { vm.importMusic(listOf(it)) } }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button(onClick = { files.launch(arrayOf("audio/*")) }, enabled = !vm.importing) {
                Icon(Icons.Rounded.LibraryAdd, null); Spacer(Modifier.width(6.dp)); Text(tr("Файлы"))
            }
            OutlinedButton(onClick = { folder.launch(null) }, enabled = !vm.importing) { Text(tr("Папка")) }
            OutlinedButton(onClick = vm::rescan, enabled = !vm.importing) { Text(tr("Обновить")) }
        }
        if (vm.importing) Text(tr("Добавляю музыку…"), color = Muted, style = MaterialTheme.typography.bodySmall)
        if (vm.importFailures.isNotEmpty()) TextButton(onClick = { vm.importMusic(vm.importFailures) }, enabled = !vm.importing) {
            Text(tr("Повторить импорт: {n}", "n" to vm.importFailures.size))
        }
    }
}

@Composable private fun AlbumRow(album: Album, vm: MusicViewModel) =
    MusicRow(album.name, "${tr(album.artist)} · ${album.year ?: ""}", album.coverArt, vm.client) { vm.openAlbum(album) }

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
    var selecting by remember(detail.title) { mutableStateOf(false) }
    var selected by remember(detail.songs) { mutableStateOf(setOf<Int>()) }
    var playlistPicker by remember { mutableStateOf(false) }
    val entries = remember(detail.songs, query, order, vm.downloaded) { order.entries(detail.songs, query, vm::displayDuration) }
    val songs = remember(entries) { entries.map { it.value } }
    val chosen = entries.filter { it.index in selected }.map { it.value }
    val playingId = vm.playback.current?.id
    val playingIndex = remember(songs, playingId, vm.playback.queue, vm.playback.index) {
        if (playingId == null) return@remember null
        val occurrence = vm.playback.queue.take(vm.playback.index.coerceAtLeast(0)).count { it.id == playingId }
        songs.indices.asSequence().filter { songs[it].id == playingId }.drop(occurrence).firstOrNull()
    }
    val scroll = rememberLazyListState()
    var revealId by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(revealId, songs) {
        revealId?.let { id ->
            val index = if (id == vm.playback.current?.id) playingIndex ?: -1 else songs.indexOfFirst { it.id == id }
            if (index >= 0) scroll.animateScrollToItem(2 + detail.albums.size + (if (detail.loading) 1 else 0) + index)
            revealId = null
        }
    }
    if (playlistPicker) PlaylistPicker(vm, chosen) { playlistPicker = false }
    var toolsOpen by rememberSaveable(detail.title) { mutableStateOf(false) }
    LazyColumn(state = scroll, modifier = Modifier.fillMaxSize().testTag("detail_list"),
        contentPadding = PaddingValues(horizontal = 20.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        item {
            BoxWithConstraints(Modifier.fillMaxWidth().padding(bottom = 8.dp)) {
                val coverSize = minOf(204.dp, maxWidth * .58f)
                val wide = maxWidth >= 540.dp
                val info: @Composable () -> Unit = {
                    Column(horizontalAlignment = if (wide) Alignment.Start else Alignment.CenterHorizontally) {
                        Text(detail.title, style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold,
                            textAlign = if (wide) TextAlign.Start else TextAlign.Center)
                        detail.artist?.let { Text(tr(it), color = Muted, style = MaterialTheme.typography.titleMedium) }
                        if (detail.kind == "Альбом" && vm.client != null) {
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
                        if (detail.kind == "Плейлист" && vm.client != null && !detail.loading && detail.available) {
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
                        if (detail.songs.isNotEmpty()) {
                            Spacer(Modifier.height(14.dp))
                            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                Button(onClick = { vm.play(songs, songs.indexOfFirst(vm::isPlayable)) }, enabled = vm.demo || songs.any(vm::isPlayable), modifier = Modifier.heightIn(min = 48.dp)) {
                                    Icon(Icons.Rounded.PlayArrow, null, Modifier.size(18.dp)); Spacer(Modifier.width(6.dp)); Text(tr("Слушать"))
                                }
                                FilledTonalButton(onClick = { vm.play(songs, songs.indexOfFirst(vm::isPlayable), shuffle = true) }, enabled = vm.demo || songs.any(vm::isPlayable), modifier = Modifier.heightIn(min = 48.dp)) {
                                    Icon(Icons.Rounded.Shuffle, null, Modifier.size(18.dp)); Spacer(Modifier.width(6.dp)); Text(tr("Перемешать"))
                                }
                            }
                        }
                    }
                }
                if (wide) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(24.dp)) {
                    Cover(detail.cover, vm.client, Modifier.size(192.dp))
                    Box(Modifier.weight(1f)) { info() }
                } else Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Cover(detail.cover, vm.client, Modifier.size(coverSize))
                    info()
                }
            }
        }
        if (detail.loading) item { Loading() }
        items(detail.albums, key = { it.id }) { AlbumRow(it, vm) }
        if (detail.songs.isNotEmpty()) item {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        SectionTitle(tr("Треки"))
                        val duration = remember(songs, vm.downloaded) { songs.sumOf { vm.displayDuration(it) ?: 0.0 } }
                        Text(tr("Треков: {n}", "n" to songs.size) + if (duration > 0) " · ${timeLabel((duration * 1000).toLong())}" else "",
                            style = MaterialTheme.typography.bodySmall, color = Muted)
                    }
                    if (vm.client != null && !vm.offline) {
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
                        OutlinedButton(onClick = { playlistPicker = true }, enabled = chosen.isNotEmpty() && vm.playlists.isNotEmpty() && !vm.offline) { Text(tr("Добавить в плейлист")) }
                    }
                }
            }
        }
        itemsIndexed(entries, key = { _, entry -> "track-" + entry.index }) { index, entry ->
            val song = entry.value
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (selecting) Checkbox(modifier = Modifier.testTag("select_song_${song.id}"), checked = entry.index in selected,
                    onCheckedChange = { selected = if (it) selected + entry.index else selected - entry.index })
                Box(Modifier.weight(1f)) { SongRow(song, vm, number = index + 1, current = index == playingIndex, rowTag = "song_entry_" + entry.index) { vm.play(songs, index) } }
            }
        }
        if (!detail.loading && detail.albums.isEmpty() && detail.songs.isEmpty()) item { EmptyState(tr("Пока пусто"), tr("Здесь появится твоя музыка.")) }
    }
}

@Composable private fun PlaylistPicker(vm: MusicViewModel, songs: List<Song>, close: () -> Unit) {
    AlertDialog(onDismissRequest = close, title = { Text(tr("Добавить в плейлист")) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState())) {
            vm.playlists.forEach { playlist ->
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
            else Text(number.toString().padStart(2, '0'), color = Muted, style = MaterialTheme.typography.labelMedium)
        }
        Column(Modifier.weight(1f).padding(horizontal = 12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(song.title, color = if (current) accent else Ink, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.titleSmall)
            Text(tr(song.artist), color = Muted, maxLines = 1, style = MaterialTheme.typography.bodySmall)
        }
        if (vm.isDownloaded(song)) Icon(Icons.Rounded.DownloadDone, tr("Скачано"), tint = Muted, modifier = Modifier.size(18.dp))
        Text(timeLabel(((vm.displayDuration(song) ?: 0.0) * 1000).toLong()), color = Muted, style = MaterialTheme.typography.bodySmall)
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
                    if (vm.playlists.isNotEmpty()) DropdownMenuItem(text = { Text(tr("Добавить в плейлист")) }, onClick = { menu = false; playlistPicker = true })
                    DropdownMenuItem(text = { Text(tr("Микс по треку")) }, onClick = { menu = false; vm.playMix(song) })
                    DropdownMenuItem(text = { Text(tr("Поделиться")) }, onClick = { menu = false; vm.share(song) })
                    DropdownMenuItem(
                        text = { Text(if (vm.isStarred(song)) tr("Убрать из избранного") else tr("В избранное")) },
                        onClick = { menu = false; vm.toggleStar(song) },
                    )
                    if (vm.isAutomatic(song)) DropdownMenuItem(text = { Text(tr("Сохранить для офлайна")) }, onClick = { menu = false; vm.download(listOf(song)) })
                    if (!vm.isDownloaded(song)) DropdownMenuItem(text = { Text(tr("Скачать")) }, onClick = { menu = false; vm.download(listOf(song)) })
                }
                if (vm.isDownloaded(song)) DropdownMenuItem(text = { Text(tr("Удалить загрузку")) }, enabled = vm.repairingSongID != song.id, onClick = { menu = false; vm.removeDownload(song) })
                if (isLocalId(song.id)) DropdownMenuItem(text = { Text(tr("Удалить с телефона")) }, onClick = { menu = false; vm.removeLocal(song) })
            }
        }
    }
}

@Composable private fun SearchScreen(vm: MusicViewModel) {
    var query by rememberSaveable { mutableStateOf("") }
    LaunchedEffect(query, vm.local, vm.downloaded, vm.offline) { vm.search(query.trim()) }
    LazyColumn(contentPadding = PaddingValues(24.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        item {
            OutlinedTextField(
                query, { query = it }, placeholder = { Text(tr("Поиск в медиатеке")) },
                leadingIcon = { Icon(Icons.Rounded.Search, null) }, modifier = Modifier.fillMaxWidth(),
                singleLine = true, shape = rounded(18),
            )
        }
        if (query.isBlank()) item { EmptyState(tr("Найди своё звучание"), tr("Альбомы, исполнители и любимые треки.")) }
        else {
            if (vm.searchLoading) item { Loading() }
            if (vm.searchFailed) item {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(tr("Нет связи с сервером"), Modifier.weight(1f), color = Muted)
                    TextButton(onClick = { vm.search(query.trim()) }) { Text(tr("Повторить")) }
                }
            }
            if (vm.search.artists.isNotEmpty()) item { SectionTitle(tr("Исполнители")) }
            items(vm.search.artists) { artist -> MusicRow(artist.name, tr("Исполнитель"), artist.coverArt, vm.client) { vm.openArtist(artist) } }
            if (vm.search.albums.isNotEmpty()) item { SectionTitle(tr("Альбомы")) }
            items(vm.search.albums) { AlbumRow(it, vm) }
            if (vm.search.songs.isNotEmpty()) item { SectionTitle(tr("Треки")) }
            itemsIndexed(vm.search.songs) { index, song -> SongRow(song, vm) { vm.play(vm.search.songs, index) } }
            if (!vm.searchLoading && !vm.searchFailed && vm.search == SearchResult()) item { EmptyState(tr("Ничего не найдено"), tr("Попробуй другое название или исполнителя.")) }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable private fun PlayerScreen(vm: MusicViewModel, close: () -> Unit) {
    val state = vm.playback
    val song = state.current ?: return
    var showInformation by remember { mutableStateOf(false) }
    if (showInformation) SongInformationDialog(song, vm) { showInformation = false }
    var showQueue by remember { mutableStateOf(false) }
    var showLyrics by remember { mutableStateOf(false) }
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
        BoxWithConstraints(Modifier.fillMaxSize().systemBarsPadding().padding(horizontal = 20.dp)) {
            val wide = maxWidth >= 560.dp && maxHeight >= 300.dp
            val artSize = if (wide) minOf(maxWidth * .40f, maxHeight - 78.dp, 400.dp)
                else minOf(maxWidth * .82f, maxHeight * .34f, 336.dp)
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    PlayerButton(Icons.AutoMirrored.Rounded.ArrowBack, tr("Свернуть"), close)
                    Text(tr("Сейчас играет"), Modifier.weight(1f), textAlign = TextAlign.Center, style = MaterialTheme.typography.titleMedium)
                    PlayerButton(Icons.AutoMirrored.Rounded.QueueMusic, tr("Очередь"), { showQueue = true })
                }
                val controls: @Composable () -> Unit = {
                    PlayerControls(vm, song, wide, showQueue = { showQueue = true }, showLyrics = { showLyrics = true; vm.loadLyrics(song) },
                        showInformation = { showInformation = true })
                }
                if (wide) {
                    Row(horizontalArrangement = Arrangement.spacedBy(32.dp), verticalAlignment = Alignment.CenterVertically) {
                        Cover(song.coverArt, vm.client, Modifier.size(artSize))
                        Box(Modifier.weight(1f)) { controls() }
                    }
                } else {
                    Cover(song.coverArt, vm.client, Modifier.size(artSize).align(Alignment.CenterHorizontally))
                    controls()
                }
                Spacer(Modifier.height(8.dp))
            }
        }
    }

    if (showQueue) ModalBottomSheet(onDismissRequest = { showQueue = false }, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), containerColor = Surface) {
        SystemBarIcons()
        val upcoming = state.queue.drop(state.index + 1)
        val earlier = state.queue.take(state.index)
        LazyColumn(contentPadding = PaddingValues(horizontal = 20.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            item {
                SectionTitle(tr("Очередь"))
                Text(tr("Сейчас играет"), Modifier.padding(top = 12.dp, bottom = 6.dp), color = Muted, style = MaterialTheme.typography.labelMedium)
                Row(Modifier.fillMaxWidth().clip(rounded(16)).background(LocalPalette.current.raised).padding(horizontal = 8.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.weight(1f)) { SongRow(song, vm) { showQueue = false } }
                    PlayerButton(if (state.playing) Icons.Rounded.Pause else Icons.Rounded.PlayArrow, tr("Воспроизведение / пауза"), vm::toggle, accent)
                    IconButton(onClick = { vm.removeFromQueue(state.index) }) { Icon(Icons.Rounded.Close, tr("Убрать из очереди"), tint = Muted) }
                }
            }
            item {
                Text(tr("Дальше"), Modifier.padding(top = 8.dp), color = Muted, style = MaterialTheme.typography.labelMedium)
                if (upcoming.isEmpty()) Text(tr("Это последний трек в очереди."), color = Muted, style = MaterialTheme.typography.bodyMedium)
            }
            itemsIndexed(upcoming) { index, entry -> QueueSongRow(entry, vm, state.index + 1 + index) }
            if (earlier.isNotEmpty()) item { Text(tr("Ранее"), Modifier.padding(top = 8.dp), color = Muted, style = MaterialTheme.typography.labelMedium) }
            itemsIndexed(earlier) { index, entry -> QueueSongRow(entry, vm, index) }
        }
    }
    if (showLyrics) ModalBottomSheet(onDismissRequest = { showLyrics = false }, containerColor = Background) {
        SystemBarIcons()
        LyricsSheet(vm)
    }
}

@Composable private fun PlayerControls(vm: MusicViewModel, song: Song, wide: Boolean, showQueue: () -> Unit, showLyrics: () -> Unit, showInformation: () -> Unit) {
    val state = vm.playback
    val accent = MaterialTheme.colorScheme.primary
    var scrub by remember(song.id) { mutableFloatStateOf(-1f) }
    var sleepMenu by remember { mutableStateOf(false) }
    val timerOn = vm.sleepAt != null || vm.sleepAtTrackEnd
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(song.title, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
                Text(tr(song.artist), color = Muted, style = MaterialTheme.typography.titleMedium)
            }
            if (!isLocalId(song.id) && vm.client != null) PlayerButton(
                if (vm.isStarred(song)) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,
                tr(if (vm.isStarred(song)) "Убрать из избранного" else "В избранное"), { vm.toggleStar(song) }, if (vm.isStarred(song)) accent else Ink,
            )
        }
        Column {
            Slider(
                value = if (scrub >= 0) scrub else state.position.toFloat().coerceIn(0f, state.duration.coerceAtLeast(1).toFloat()),
                onValueChange = { scrub = it },
                modifier = Modifier.semantics { contentDescription = tr("Позиция воспроизведения") },
                onValueChangeFinished = { vm.seek(scrub.toLong()); scrub = -1f },
                valueRange = 0f..state.duration.coerceAtLeast(1).toFloat(),
            )
            Row {
                Text(timeLabel(state.position), color = Muted, style = MaterialTheme.typography.bodySmall)
                Spacer(Modifier.weight(1f))
                Text("−${timeLabel((state.duration - state.position).coerceAtLeast(0))}", color = Muted, style = MaterialTheme.typography.bodySmall)
            }
        }
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween) {
            PlayerButton(Icons.Rounded.Shuffle, tr("Перемешивать"), vm::toggleShuffle, if (state.shuffle) accent else Ink)
            PlayerButton(Icons.Rounded.SkipPrevious, tr("Предыдущий трек"), vm::previous)
            FilledIconButton(
                onClick = vm::toggle, modifier = Modifier.size(68.dp),
                colors = IconButtonDefaults.filledIconButtonColors(containerColor = accent, contentColor = MaterialTheme.colorScheme.onPrimary),
            ) {
                if (state.buffering) CircularProgressIndicator(Modifier.size(30.dp), color = MaterialTheme.colorScheme.onPrimary)
                else Icon(if (state.playing) Icons.Rounded.Pause else Icons.Rounded.PlayArrow, tr("Воспроизведение / пауза"), Modifier.size(38.dp))
            }
            PlayerButton(Icons.Rounded.SkipNext, tr("Следующий трек"), vm::next)
            PlayerButton(
                if (state.repeat == PlaybackQueue.Repeat.one) Icons.Rounded.RepeatOne else Icons.Rounded.Repeat,
                tr("Режим повтора"), vm::cycleRepeat, if (state.repeat == PlaybackQueue.Repeat.off) Ink else accent,
            )
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
            TextButton(onClick = showLyrics) { Text(tr("Текст")) }
            Box {
                var speedMenu by remember { mutableStateOf(false) }
                val speed = vm.settings.speed
                val label = (if (speed == speed.toInt().toFloat()) "${speed.toInt()}" else "$speed".replace('.', ',')) + "×"
                TextButton(onClick = { speedMenu = true }, modifier = Modifier.testTag("speed")) {
                    Text(label, color = if (speed == 1f) Muted else MaterialTheme.colorScheme.primary)
                }
                DropdownMenu(expanded = speedMenu, onDismissRequest = { speedMenu = false }) {
                    listOf(0.5f, 0.75f, 1f, 1.25f, 1.5f, 1.75f, 2f).forEach { value ->
                        val text = (if (value == value.toInt().toFloat()) "${value.toInt()}" else "$value".replace('.', ',')) + "×"
                        DropdownMenuItem(text = { Text(if (value == speed) "$text  ✓" else text) }, onClick = { speedMenu = false; vm.setSpeed(value) })
                    }
                }
            }
            Box {
                TextButton(onClick = { sleepMenu = true }) { Text(if (timerOn) tr("Таймер включён") else tr("Таймер сна")) }
                DropdownMenu(expanded = sleepMenu, onDismissRequest = { sleepMenu = false }) {
                    if (timerOn) DropdownMenuItem(text = { Text(tr("Выключить таймер")) }, onClick = { sleepMenu = false; vm.setSleepTimer(null) })
                    DropdownMenuItem(text = { Text(tr("В конце трека")) }, onClick = { sleepMenu = false; vm.setSleepTimer(0) })
                    listOf(15, 30, 45, 60, 90).forEach { minutes ->
                        DropdownMenuItem(text = { Text(tr("{n} мин", "n" to minutes)) }, onClick = { sleepMenu = false; vm.setSleepTimer(minutes) })
                    }
                }
            }
            PlayerButton(Icons.Rounded.Info, tr("Информация о треке"), showInformation, Muted)
        }
        val nextSongs = state.queue.drop(state.index + 1).take(if (wide) 4 else 1)
        Row(Modifier.fillMaxWidth().clip(rounded(16)).background(Surface).clickable(onClick = showQueue)
            .heightIn(min = 64.dp).padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.AutoMirrored.Rounded.QueueMusic, null, tint = accent)
            Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                Text(tr("Дальше"), color = Muted, style = MaterialTheme.typography.labelMedium)
                if (nextSongs.isEmpty()) Text(tr("Это последний трек в очереди."), style = MaterialTheme.typography.titleSmall)
                nextSongs.forEach { next ->
                    Text(next.title, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.titleSmall)
                }
            }
            Icon(Icons.Rounded.ChevronRight, null, tint = Muted)
        }
    }
}

@Composable private fun QueueSongRow(song: Song, vm: MusicViewModel, index: Int) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.weight(1f)) { SongRow(song, vm, current = false) { vm.selectQueue(index) } }
        IconButton(onClick = { vm.removeFromQueue(index) }) { Icon(Icons.Rounded.Close, tr("Убрать из очереди"), tint = Muted) }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable private fun SettingsScreen(vm: MusicViewModel, close: () -> Unit) {
    val settings = vm.settings
    Column(
        Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(24.dp),
        verticalArrangement = Arrangement.spacedBy(18.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(tr("Настройки"), Modifier.weight(1f), style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
            TextButton(onClick = close) { Text(tr("Готово")) }
        }

        SectionTitle(tr("Сервер"))
        when {
            vm.client != null -> {
                Text(vm.client?.credentials?.account.orEmpty(), color = Muted, style = MaterialTheme.typography.bodySmall)
                TextButton(onClick = { vm.disconnect(); close() }) { Text(tr("Отключить сервер"), color = MaterialTheme.colorScheme.error) }
            }
            else -> TextButton(onClick = { vm.showConnect(); close() }) { Text(tr("Подключить Navidrome")) }
        }

        SectionTitle(tr("Оформление"))
        ChipRow(tr("Тема"), ThemeMode.entries, settings.theme, { tr(it.title) }, settings::chooseTheme)
        AccentPicker(settings)
        ChipRow(tr("Язык"), AppLanguage.entries, settings.language, { tr(it.title) }, settings::chooseLanguage)
        ChipRow(tr("Углы"), Corners.entries, settings.corners, { tr(it.title) }, settings::chooseCorners)
        ChipRow(tr("Фон плеера"), PlayerBackground.entries, settings.playerBackground, { tr(it.title) }, settings::choosePlayerBackground)
        ChipRow(tr("Размер текста песни"), listOf(0.85f, 1f, 1.2f, 1.45f), settings.lyricsScale, {
            when (it) { 0.85f -> tr("Мелкий"); 1f -> tr("Обычный"); 1.2f -> tr("Крупный"); else -> tr("Огромный") }
        }, settings::chooseLyricsScale)
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(tr("Текст песни по центру"), Modifier.weight(1f))
            Switch(checked = settings.lyricsCenter, onCheckedChange = settings::useLyricsCenter)
        }

        SectionTitle(tr("Качество потока"))
        QualityPicker("Wi-Fi", settings.wifiQuality) { settings.chooseWifiQuality(it) }
        QualityPicker(tr("Мобильная сеть"), settings.cellularQuality) { settings.chooseCellularQuality(it) }
        Text(tr("Новое качество применяется со следующего трека."), color = Muted, style = MaterialTheme.typography.bodySmall)

        SectionTitle(tr("Громкость"))
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.horizontalScroll(rememberScrollState())) {
            ReplayGainMode.entries.forEach { mode ->
                FilterChip(
                    selected = settings.replayGain == mode,
                    onClick = { settings.chooseReplayGain(mode) },
                    label = { Text(when (mode) { ReplayGainMode.off -> tr("Выключено"); ReplayGainMode.track -> tr("По треку"); ReplayGainMode.album -> tr("По альбому"); ReplayGainMode.auto -> tr("Авто") }) },
                )
            }
        }

        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.horizontalScroll(rememberScrollState())) {
            listOf(0f, 2f, 4f, 6f, 8f).forEach { seconds ->
                FilterChip(
                    selected = settings.fadeSeconds == seconds,
                    onClick = { settings.chooseFadeSeconds(seconds) },
                    label = { Text(if (seconds == 0f) tr("Без затухания") else tr("{n} с", "n" to seconds.toInt())) },
                )
            }
        }
        Text(tr("Затухание между треками."), color = Muted, style = MaterialTheme.typography.bodySmall)
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(tr("Бесконечное воспроизведение"))
                Text(tr("Очередь закончилась — дальше играет похожая музыка, как радио по последнему треку."), color = Muted, style = MaterialTheme.typography.bodySmall)
            }
            Switch(checked = settings.endless, onCheckedChange = { settings.useEndless(it) })
        }

        SectionTitle(tr("Эквалайзер"))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(tr("Включить"), Modifier.weight(1f))
            Switch(checked = settings.equalizerEnabled, onCheckedChange = { settings.enableEqualizer(it) })
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.horizontalScroll(rememberScrollState())) {
            Settings.EQ_PRESETS.forEach { (title, gains) ->
                AssistChip(onClick = { settings.enableEqualizer(true); settings.saveEqualizerGains(gains) }, label = { Text(tr(title)) })
            }
        }
        Settings.EQ_BANDS.forEachIndexed { index, band ->
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(if (band >= 1000) tr("{n}к", "n" to band / 1000) else "$band", Modifier.width(44.dp), color = Muted, style = MaterialTheme.typography.bodySmall)
                Slider(
                    value = settings.equalizerGains.getOrElse(index) { 0f },
                    onValueChange = { value ->
                        settings.saveEqualizerGains(settings.equalizerGains.toMutableList().also { it[index] = value })
                    },
                    valueRange = -12f..12f, steps = 47, enabled = settings.equalizerEnabled, modifier = Modifier.weight(1f),
                )
            }
        }

        SectionTitle(tr("Текст песни"))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(tr("Искать тексты в LRCLIB"))
                Text(tr("Если у Navidrome текста нет, он берётся из открытой базы lrclib.net. Туда уходят название, исполнитель и длительность трека."), color = Muted, style = MaterialTheme.typography.bodySmall)
            }
            Switch(checked = settings.lrclib, onCheckedChange = { settings.useLrclib(it) })
        }

        SectionTitle(tr("Загрузки"))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(tr("Только по Wi-Fi"), Modifier.weight(1f))
            Switch(checked = settings.downloadOverWifiOnly, onCheckedChange = { settings.limitDownloadsToWifi(it) })
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(tr("Скачивать избранное"), Modifier.weight(1f))
            Switch(checked = settings.downloadFavorites, onCheckedChange = { settings.autoDownloadFavorites(it) })
        }

        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(tr("Готовить очередь для офлайна"), Modifier.weight(1f))
            Switch(checked = settings.prepareQueue, onCheckedChange = { settings.prepareQueue(it) }, modifier = Modifier.testTag("offline-preparation"))
        }
        Text(tr("До трёх следующих треков на неограниченной сети, до 256 МБ. Ручные загрузки не удаляются."), style = MaterialTheme.typography.bodySmall)
        Text(tr("Лимит места"), style = MaterialTheme.typography.titleSmall)
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf(0, 1024, 2048, 5120, 10240).forEach { value ->
                FilterChip(selected = settings.downloadLimitMB == value, onClick = { settings.limitDownloadSpace(value) }, label = { Text(if (value == 0) tr("Без лимита") else "${value / 1024} GB") })
            }
        }

        SectionTitle(tr("Приложение"))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text("Nocturne Player ${BuildConfig.VERSION_NAME}")
                Text(tr("Обновления ставятся поверх установленной версии — настройки, загрузки и вход на сервер остаются."), color = Muted, style = MaterialTheme.typography.bodySmall)
            }
            TextButton(onClick = { vm.checkForAppUpdate(manual = true) }) { Text(tr("Проверить")) }
        }


    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable private fun QualityPicker(title: String, current: StreamQuality, choose: (StreamQuality) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(title, style = MaterialTheme.typography.bodyMedium)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.horizontalScroll(rememberScrollState())) {
            StreamQuality.entries.forEach { quality ->
                FilterChip(
                    selected = current == quality,
                    onClick = { choose(quality) },
                    label = {
                        Text(
                            when (quality) {
                                StreamQuality.original -> tr("Оригинал")
                                StreamQuality.mp3High -> "MP3 320"
                                StreamQuality.mp3Medium -> "MP3 192"
                                StreamQuality.mp3Low -> "MP3 128"
                            }
                        )
                    },
                )
            }
        }
    }
}

@Composable private fun PlayerButton(icon: ImageVector, label: String, click: () -> Unit, tint: Color = Ink) {
    IconButton(onClick = click) { Icon(icon, label, tint = tint, modifier = Modifier.size(27.dp)) }
}

@Composable private fun Cover(id: String?, client: NavidromeClient?, modifier: Modifier = Modifier) {
    val shape = rounded(12)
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

@Composable private fun SectionTitle(title: String) { Text(title, fontWeight = FontWeight.Bold, style = MaterialTheme.typography.titleLarge) }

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

    LaunchedEffect(active) { if (active >= 0) listState.animateScrollToItem(active) }

    Column(Modifier.padding(horizontal = 24.dp).padding(bottom = 24.dp).heightIn(min = 200.dp, max = 460.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        SectionTitle(tr("Текст песни"))
        when {
            lyrics == null -> Loading()
            lines.isEmpty() -> Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(tr("Navidrome не нашёл текст для этого трека."), color = Muted)
                // LRCLIB выключен — предлагаем включить прямо здесь, а не прятать это в настройках.
                if (!vm.settings.lrclib) {
                    Text(tr("Можно поискать в открытой базе lrclib.net — туда уйдут название и исполнитель."), color = Muted, style = MaterialTheme.typography.bodySmall)
                    FilledTonalButton(onClick = vm::searchLrclib) { Text(tr("Искать в LRCLIB")) }
                }
            }
            else -> LazyColumn(state = listState, verticalArrangement = Arrangement.spacedBy(if (synced) 14.dp else 6.dp)) {
                itemsIndexed(lines) { index, line ->
                    val start = line.start
                    Text(
                        line.value.ifEmpty { " " },
                        style = (if (synced) MaterialTheme.typography.titleMedium else MaterialTheme.typography.bodyLarge).let { base ->
                            base.copy(fontSize = base.fontSize * vm.settings.lyricsScale, lineHeight = base.lineHeight * vm.settings.lyricsScale)
                        },
                        textAlign = if (vm.settings.lyricsCenter) androidx.compose.ui.text.style.TextAlign.Center else null,
                        fontWeight = if (synced && index == active) FontWeight.Bold else FontWeight.Normal,
                        color = if (!synced || index == active) Ink else Muted,
                        modifier = Modifier.fillMaxWidth().then(
                            if (synced && start != null) Modifier.clickable { vm.seek(start.toLong()) } else Modifier
                        ),
                    )
                }
            }
        }
    }
}

/** Обложка своего файла лежит на диске, скачанная — рядом с треком, серверная — по подписанному адресу. */
private fun coverSource(id: String?, client: NavidromeClient?, saved: Map<String, String>): Any? = when {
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
@Composable private fun AccentPicker(settings: Settings) {
    val main = listOf(AccentTheme.indigo, AccentTheme.cobalt, AccentTheme.iris, AccentTheme.custom)
    var expanded by rememberSaveable { mutableStateOf(settings.accent !in main) }
    var edit by rememberSaveable { mutableStateOf(false) }
    Column {
        Text(tr("Цвет акцента"), style = MaterialTheme.typography.bodyMedium)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            AccentTheme.entries.filter { (it in main || expanded) && (it != AccentTheme.system || Build.VERSION.SDK_INT >= 31) }.forEach { choice ->
                val selected = settings.accent == choice
                val swatch = accentColor(choice, LocalPalette.current, customAccent = settings.customAccent)
                FilterChip(selected = selected, onClick = {
                    if (choice == AccentTheme.custom) edit = true else settings.chooseAccent(choice)
                }, leadingIcon = {
                    Box(Modifier.size(18.dp).background(swatch, CircleShape), contentAlignment = Alignment.Center) {
                        if (selected) Icon(Icons.Rounded.Check, null, Modifier.size(14.dp), tint = MaterialTheme.colorScheme.onPrimary)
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
                }, label = { Text("HEX") }, prefix = { Text("#") }, singleLine = true, trailingIcon = {
                    Box(Modifier.size(24.dp).background(Color(0xFF000000.toInt() or rgb), CircleShape))
                })
                listOf("Красный" to 16, "Зелёный" to 8, "Синий" to 0).forEach { (name, shift) ->
                    val channel = (rgb shr shift) and 255
                    Text(tr(name), style = MaterialTheme.typography.labelMedium)
                    Slider(channel.toFloat(), { new ->
                        val updated = (rgb and (255 shl shift).inv()) or (new.toInt() shl shift)
                        hex = "%06X".format(updated)
                    }, valueRange = 0f..255f, modifier = Modifier.semantics { contentDescription = tr(name) })
                }
            }
        }, confirmButton = { TextButton(enabled = value != null, onClick = { value?.let(settings::chooseCustomAccent); edit = false }) { Text(tr("Готово")) } },
            dismissButton = { TextButton(onClick = { edit = false }) { Text(tr("Отмена")) } })
    }
}

@Composable private fun <T> ChipRow(title: String, options: List<T>, selected: T, label: (T) -> String, choose: (T) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(title, style = MaterialTheme.typography.bodyMedium)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.horizontalScroll(rememberScrollState())) {
            options.forEach { option ->
                FilterChip(selected = option == selected, onClick = { choose(option) }, label = { Text(label(option)) })
            }
        }
    }
}

@Composable private fun SongInformationDialog(song: Song, vm: MusicViewModel, close: () -> Unit) {
    val context = LocalContext.current
    var copied by remember { mutableStateOf(false) }
    val source = when (vm.trackSource(song)) { SourceKind.local -> tr("Локальный файл"); SourceKind.download -> tr("Скачанная копия"); else -> tr("Сервер") }
    val rows = listOf(
        tr("Название") to song.title, tr("Исполнитель") to tr(song.artist), tr("Источник") to source,
        tr("Длительность в каталоге") to (song.duration?.let { timeLabel((it * 1000).toLong()) } ?: "—"),
        tr("Формат оригинала") to (song.suffix?.uppercase() ?: "—"),
        tr("Битрейт оригинала") to (song.bitRate?.let { "$it kbps" } ?: "—"),
        tr("Частота оригинала") to (song.samplingRate?.let { "$it Hz" } ?: "—"),
        tr("Размер оригинала") to (song.size?.let { android.text.format.Formatter.formatFileSize(context, it) } ?: "—"),
    ) + if (vm.playback.current?.id == song.id) listOf(tr("Длительность в плеере") to timeLabel(vm.playback.duration)) else emptyList()
    AlertDialog(onDismissRequest = close, title = { Text(tr("Информация о треке")) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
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
