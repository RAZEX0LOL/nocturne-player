package app.nocturne.music

import android.app.Application
import android.content.ComponentName
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Bundle
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import androidx.media3.common.*
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import app.nocturne.core.*
import java.io.File
import kotlinx.coroutines.*

internal data class Detail(
    val title: String,
    val cover: String?,
    val kind: String,
    val artist: String? = null,
    val songs: List<Song> = emptyList(),
    val albums: List<Album> = emptyList(),
    val loading: Boolean = true,
    val id: String,
    val available: Boolean = true,
    val checkedAt: Long? = null,
    val cached: Boolean = false,
    val addedIds: Set<String> = emptySet(),
)

internal data class Playback(
    val current: Song? = null,
    val playing: Boolean = false,
    val buffering: Boolean = false,
    val position: Long = 0,
    val duration: Long = 0,
    val shuffle: Boolean = false,
    val repeat: PlaybackQueue.Repeat = PlaybackQueue.Repeat.off,
    val queue: List<Song> = emptyList(),
    val index: Int = 0,
    val source: CollectionTrack? = null,
)

internal class MusicViewModel(application: Application) : AndroidViewModel(application) {
    var client: NavidromeClient? by mutableStateOf(null); private set
    var demo by mutableStateOf(false); private set
    private var demoFiles by mutableStateOf<Map<Int, String>>(emptyMap())
    val demoReady: Boolean get() = !demo || demoFiles.isNotEmpty()
    private fun demoPath(song: Song) = if (demo && song.id.startsWith("demo-")) song.id.substringAfterLast('-').toIntOrNull()?.let(demoFiles::get) else null
    /** Сервер сохранён, но недоступен: играем то, что на телефоне. */
    var offline by mutableStateOf(false); private set
    /** Человек выбрал обходиться без сервера вовсе. */
    var onDeviceOnly by mutableStateOf(false); private set

    var connectionFormOpen by mutableStateOf(false); private set
    var checkingFirstLaunch by mutableStateOf(false); private set

    var albums by mutableStateOf(emptyList<Album>()); private set
    var recentlyPlayed by mutableStateOf<Album?>(null); private set
    var favorites by mutableStateOf(emptyList<Album>()); private set
    var starred by mutableStateOf(emptyList<Song>()); private set
    var artists by mutableStateOf(emptyList<Artist>()); private set
    var playlists by mutableStateOf(emptyList<Playlist>()); private set
    private val webTracks = WebTracks.get(application)
    var webEntries by mutableStateOf(webTracks.entries.value); private set
    var sharedAudioLink by mutableStateOf<String?>(null)
    var checkingWebLink by mutableStateOf(false); private set
    var deviceLibraryLoaded by mutableStateOf(false); private set
    private var deviceFiles by mutableStateOf(emptyList<Song>())
    val local by androidx.compose.runtime.derivedStateOf { deviceFiles + webEntries.values.filter { it.verified }.sortedBy { it.title.lowercase() }.map { it.song } }
    var downloaded by mutableStateOf(emptyList<Song>()); private set
    private val localById by androidx.compose.runtime.derivedStateOf { local.associateBy { it.id } }
    private val localIds get() = localById.keys
    private val downloadedByID by androidx.compose.runtime.derivedStateOf { downloaded.associateBy { it.id } }
    private val durationKeys = android.util.LruCache<Pair<String,Song>,String>(1024)
    private fun cachedDurationKey(account: String, song: Song): String? {
        val lookup = account to song
        return (durationKeys.get(lookup) ?: durationKey(account,song).orEmpty().also { durationKeys.put(lookup,it) }).ifEmpty { null }
    }

    private val durations = application.getSharedPreferences("completed-streams", android.content.Context.MODE_PRIVATE)
    var durationRevision by mutableStateOf(0); private set
    private val durationWatcher = android.content.SharedPreferences.OnSharedPreferenceChangeListener { _, _ -> durationRevision++ }
    init { durations.registerOnSharedPreferenceChangeListener(durationWatcher) }
    fun displayDuration(song: Song): Double? {
        song.measuredDuration(downloadedByID[song.id])?.let { return it }
        webEntries[song.id]?.duration?.let { return it }
        if (!isLocalId(song.id)) client?.credentials?.account?.let { owner ->
            val key = cachedDurationKey(owner, song)
            if (key != null && durations.contains(key)) return durations.getLong(key,0) / 1000.0
        }
        return song.duration
    }
    var downloading by mutableStateOf(emptySet<String>()); private set
    var importing by mutableStateOf(false); private set
    private val detailHistory = mutableListOf<Detail>()
    private var pinStore: PinnedPlaylists? = null
    private var pinSync: Job? = null
    private val pinRevision = mutableMapOf<String, Long>()
    private fun nextPinRevision(id: String): Long = ((pinRevision[id] ?: 0L) + 1).also { pinRevision[id] = it }
    var failedDownloads by mutableStateOf(emptySet<String>()); private set
    var downloadsFull by mutableStateOf(false); private set
    var pinnedIds by mutableStateOf(emptySet<String>()); private set
    var libraryCheckedAt by mutableStateOf<Long?>(null); private set
    var refreshFailed by mutableStateOf(false); private set
    private fun libraryTimeKey(api: NavidromeClient) = "catalog-time:" + accountHash(api.credentials.account)
    var featuredLoading by mutableStateOf(false); private set
    var recentSongs by mutableStateOf(emptyList<Song>()); private set
    var importFailures by mutableStateOf(emptyList<Uri>()); private set
    var searchFailed by mutableStateOf(false); private set
    var detail by mutableStateOf<Detail?>(null); private set
    var focusOnSource by mutableStateOf<Pair<CollectionTrack, String>?>(null); private set
    val playbackSource: CollectionTrack?
        get() {
            playback.source?.let { source ->
                // Старая очередь могла ссылаться на виртуальный альбом из тегов.
                if (source.kind == "album" && isLocalId(source.collectionId) && source.collectionId !in deviceAlbumSongs) return null
                return source
            }
            val song = playback.current ?: return null
            if (isLocalId(song.id)) return null
            val album = song.albumId?.takeIf { it.isNotBlank() } ?: return null
            return if ((client != null || demo) && song.album.isNotBlank()) CollectionTrack("album", album, song.album, 0) else null
        }
    private val deviceCollections = DeviceCollections(application)
    private var savedAlbums by mutableStateOf(deviceCollections.albums())
    private val deviceAlbumSongs by androidx.compose.runtime.derivedStateOf {
        val byId = local.associateBy { it.id }
        savedAlbums.associate { album -> album.id to album.tracks.mapNotNull(byId::get) }
    }
    val deviceAlbums by androidx.compose.runtime.derivedStateOf {
        savedAlbums.map { album ->
            val songs = deviceAlbumSongs.getValue(album.id)
            val artists = songs.map { it.artist }.distinct()
            Album(album.id, album.name, artists.singleOrNull() ?: if (artists.isEmpty()) "Альбом на устройстве" else "Разные исполнители",
                songs.firstNotNullOfOrNull { it.coverArt }, songs.size)
        }
    }
    private val deviceArtistAlbums by androidx.compose.runtime.derivedStateOf {
        deviceAlbums.flatMap { album -> deviceAlbumSongs.getValue(album.id).map { it.artist }.distinct().map { it to album } }
            .groupBy({ it.first }, { it.second })
    }
    val deviceArtists by androidx.compose.runtime.derivedStateOf {
        local.groupBy { it.artist }.map { (name, songs) ->
            Artist("local:artist:" + accountHash(name), name, deviceArtistAlbums[name].orEmpty().size, songs.first().coverArt)
        }.sortedBy { it.name.lowercase() }
    }
    private var collectionRevision by mutableStateOf(0)
    val recapOwner: String? get() = client?.credentials?.account?.let(::accountHash)
    val devicePlaylists by androidx.compose.runtime.derivedStateOf {
        collectionRevision
        deviceCollections.lists(recapOwner)
    }
    private var deviceStars by mutableStateOf(deviceCollections.favoriteIds)
    val favoriteSongs by androidx.compose.runtime.derivedStateOf { local.filter { it.id in deviceStars } + starred }
    val allPlaylists get() = devicePlaylists + playlists
    fun canSave(song: Song) = isLocalId(song.id) || (client != null && !offline && !song.id.startsWith("radio:"))
    var pinSnapshots by mutableStateOf(emptyList<PinnedPlaylists.Snapshot>()); private set
    private fun readPinSnapshots() {
        val store = pinStore
        pinSnapshots = store?.ids?.mapNotNull { store.read(it) }?.sortedBy { it.playlist.name.lowercase() }.orEmpty()
        pinnedIds = pinSnapshots.mapTo(mutableSetOf()) { it.playlist.id }
    }
    var downloadJobs by mutableStateOf(emptyList<DownloadStore.Job>()); private set
    var activeDownload by mutableStateOf<String?>(null); private set
    fun retryDownloads() {
        if (offline) retry() else {
            for (snapshot in pinSnapshots) queuePinned(snapshot.songs)
            DownloadService.resume(getApplication())
        }
    }
    fun jobStatus(job: DownloadStore.Job): String = when {
        activeDownload == job.song.id -> tr("Скачивается")
        offline -> tr("Нет связи с сервером")
        !downloads.allowedNetwork(settings, job.automatic) -> tr(if (settings.downloadOverWifiOnly && !onWifi) "Ожидает Wi-Fi" else "Ожидает подходящей сети")
        downloadsFull -> tr("Достигнут лимит места")
        job.song.id in failedDownloads -> tr("Ошибка загрузки · Повторить")
        else -> tr("В очереди")
    }

    fun albumForSong(song: Song): Album? {
        if (song.id.startsWith("radio:")) return null
        val source = playbackSource?.takeIf { playback.current?.id == song.id && it.kind == "album" }
        if (isLocalId(song.id)) {
            val matches = savedAlbums.filter { song.id in it.tracks }
            val id = matches.firstOrNull { it.id == source?.collectionId }?.id ?: matches.singleOrNull()?.id
            return deviceAlbums.firstOrNull { it.id == id }
        }
        val id = song.albumId?.takeIf(String::isNotBlank) ?: source?.collectionId
        if (id != null) {
            return albums.firstOrNull { it.id == id } ?: Album(id, song.album.ifBlank { source?.title ?: tr("Альбом") }, song.artist, song.coverArt)
        }
        return albums.singleOrNull { it.name.equals(song.album, true) && it.artist.equals(song.artist, true) }
    }

    fun finishSourceFocus() { focusOnSource = null }
    fun openPlaybackSource() {
        val source = playbackSource ?: return
        val song = playback.current ?: return
        clearDetails()
        when (source.kind) {
            "playlist" -> openPlaylist(allPlaylists.firstOrNull { it.id == source.collectionId } ?: Playlist(source.collectionId, source.title))
            "album" -> openAlbum(deviceAlbums.firstOrNull { it.id == source.collectionId } ?: albums.firstOrNull { it.id == source.collectionId }
                ?: Album(source.collectionId, source.title, song.artist, song.coverArt))
            else -> return
        }
        focusOnSource = source to song.id
    }
    var search by mutableStateOf(SearchResult()); private set
    private data class SearchOffsets(val songs: Int, val albums: Int, val artists: Int) {
        val hasMore: Boolean get() = songs >= 0 || albums >= 0 || artists >= 0
    }
    private var searchOffsets by mutableStateOf(SearchOffsets(-1, -1, -1))
    private val seenSearchIds = mutableSetOf<Pair<String, String>>()
    val moreSearchResults: Boolean get() = searchOffsets.hasMore
    var searchLoading by mutableStateOf(false); private set
    private var recentJob: Job? = null
    private var recentError by mutableStateOf(false)
    private var recentCheckedAt by mutableStateOf<Long?>(null)
    val lastSuccessfulCheck get() = if (recentError) recentCheckedAt else libraryCheckedAt
    val catalogIsStale: Boolean get() = refreshFailed || recentError
    private var refreshPending = false
    var loading by mutableStateOf(false); private set
    var connecting by mutableStateOf(false); private set
    var hasMore by mutableStateOf(false); private set
    var error by mutableStateOf<String?>(null)
    var notice by mutableStateOf<String?>(null)
    var playback by mutableStateOf(Playback()); private set
    private var lyricsJob: Job? = null
    private var lyricsSongId: String? = null
    var lyrics by mutableStateOf<Lyrics?>(null); private set
    var sleepAt by mutableStateOf<Long?>(null); private set
    /** Остановиться, когда текущий трек закончится: отдельный вариант таймера сна, как на iPhone. */
    var sleepAtTrackEnd by mutableStateOf(false); private set
    /** Обложки, скачанные рядом с треками: показываются и без сети. */
    var coverFiles by mutableStateOf<Map<String, String>>(emptyMap()); private set
    /** Очередь, которую другое устройство сохранило позже нас: предлагается продолжить, а не подменяется молча. */
    var remoteQueue by mutableStateOf<RemoteQueue?>(null); private set
    /** Вышедшая новая версия приложения и ход её загрузки (null — не качается). */
    var appUpdate by mutableStateOf<app.nocturne.core.AppUpdate?>(null); private set
    var checkingForAppUpdate by mutableStateOf(false); private set
    var updateProgress by mutableStateOf<Float?>(null); private set

    val settings = Settings(application)

    private val vault = CredentialVault(application)
    private val localLibrary = LocalLibrary(application)
    private val downloads = DownloadStore.get(application)
    private val scrobbles = PendingScrobbles(application)
    private val snapshots = QueueSnapshots(application)
    private val syncPrefs = application.getSharedPreferences("sync", android.content.Context.MODE_PRIVATE)
    private var syncJob: Job? = null
    /** С запуска: первая плановая отправка — не раньше чем через полминуты, после проверки чужой очереди. */
    private var lastServerSync = System.currentTimeMillis()
    private var lastRemoteCheck = 0L
    private val updater = AppUpdater(application)
    private var lastUpdateCheck = 0L
    private var wasPlaying = false
    /** Очередь возвращаем один раз за запуск — и только когда плеер и диск уже готовы. */
    private var restored = false
    private var queue: PlaybackQueue? = null
    private var sessionVersion = 0
    private var detailJob: Job? = null
    private var searchJob: Job? = null
    private var sleepJob: Job? = null
    private var startedAt = 0L
    private var scrobbled = false
    private var listening: ListeningSession? = null
    private var restoringQueue = false
    private var restoringSession: ListeningSession? = null
    private var flushingScrobbles = false
    private var controller: MediaController? = null
    private val controllerFuture = MediaController.Builder(application, SessionToken(application, ComponentName(application, PlaybackService::class.java))).buildAsync()

    private val queueWriter = syncPrefs.getString("installation-writer", null) ?: (NavidromeClient.CLIENT_NAME + "-" + java.util.UUID.randomUUID()).also {
        syncPrefs.edit().putString("installation-writer", it).apply()
    }
    private fun newClient(credentials: Credentials) = NavidromeClient(credentials, cache = CatalogCache(getApplication(), credentials.account), queueWriter = queueWriter)

    init {
        UpdateEvents.listener = { message -> error = message; updateProgress = null }
        val mode = vault.mode()
        try {
            if (mode == null || mode == CredentialVault.Mode.server) client = vault.load()?.let(::newClient)
        } catch (_: Exception) {
            onDeviceOnly = true
            error = tr("Не удалось прочитать сохранённый вход. Подключи сервер заново.")
        }
        when {
            mode == CredentialVault.Mode.demo -> useDemo()
            client != null -> vault.rememberMode(CredentialVault.Mode.server)
            mode != null || onDeviceOnly -> onDeviceOnly = true
            else -> checkingFirstLaunch = true
        }
        downloads.use(client?.credentials?.account)
        client?.let(::openPins)
        viewModelScope.launch {
            downloads.changes.collect {
                val api = client
                downloadJobs = downloads.jobs(api?.credentials?.account)
                downloading = downloadJobs.mapTo(mutableSetOf()) { it.song.id }
                activeDownload = downloads.activeSongId
                failedDownloads = downloads.failed
                downloadsFull = downloads.outOfSpace
                val songs = downloads.load()
                if (client === api) { downloaded = songs; coverFiles = downloads.coverFiles() }
            }
        }
        viewModelScope.launch { webTracks.entries.collect { webEntries = it } }
        if (downloads.jobs().isNotEmpty() || webTracks.hasJobs()) DownloadService.resume(application)
        viewModelScope.launch {
            try {
                reloadOnDisk()
                if (checkingFirstLaunch && client == null && !demo &&
                    (local.isNotEmpty() || savedAlbums.isNotEmpty() || devicePlaylists.isNotEmpty() || deviceStars.isNotEmpty())) {
                    onDeviceOnly = true
                    vault.rememberMode(CredentialVault.Mode.device)
                } else if (checkingFirstLaunch && client == null && !demo && !onDeviceOnly &&
                    withContext(Dispatchers.IO) { File(application.cacheDir, "listening-demo-v1/demo_0.m4a").isFile }) {
                    // До появления выбора режима о посещении демо свидетельствовала только подготовленная аудиозапись.
                    useDemo()
                }
            } finally { checkingFirstLaunch = false }
        }
        if (client != null) {
            client?.cacheOnly = true
            offline = true
            refresh()
            viewModelScope.launch { reconnect() }
        }
        controllerFuture.addListener({
            try {
                controller = controllerFuture.get().apply {
                    addListener(object : Player.Listener {
                        override fun onEvents(player: Player, events: Player.Events) = updatePlayback()
                        override fun onMediaItemTransition(item: MediaItem?, reason: Int) = onTrackChanged()
                        override fun onPlayerError(error: PlaybackException) {
                            this@MusicViewModel.error = tr(if (controller?.currentMediaItem?.mediaId?.startsWith(DirectAudioLink.PREFIX) == true)
                                "Не удалось воспроизвести аудиоссылку. Проверь интернет и доступность файла."
                            else "Не удалось воспроизвести трек. Проверь сеть и транскодирование Navidrome.")
                        }
                    })
                }
                controller?.setPlaybackSpeed(settings.speed)
                updatePlayback()
                restoreQueue()
            } catch (_: Exception) { error = tr("Аудиосервис недоступен. Перезапусти приложение.") }
        }, ContextCompat.getMainExecutor(application))
        viewModelScope.launch {
            var lastSavedSecond = -1L
            while (isActive) {
                updatePlayback()
                checkScrobble()
                // Позицию сохраняем раз в несколько секунд: чаще незачем, реже — потеряется место.
                val second = playback.position / 5000
                val paused = wasPlaying && !playback.playing
                if (second != lastSavedSecond || paused) {
                    lastSavedSecond = second
                    // На паузе точное место нужно и для восстановления на этом устройстве.
                    saveQueue(soon = paused)
                }
                wasPlaying = playback.playing
                delay(500)
            }
        }
        // Фейды идут отдельным, более частым тиком: на полсекунды затухание слышно ступеньками.
        viewModelScope.launch {
            while (isActive) {
                applyFade()
                delay(100)
            }
        }
    }

    /**
     * Затухание в конце трека и нарастание в начале — тем же правилом, что на iPhone и десктопе:
     * только если трек заметно длиннее самого перехода.
     */
    private fun applyFade() {
        val player = controller ?: return
        // Итоговая громкость — произведение: затухание × выравнивание ReplayGain × таймер сна.
        // Раньше здесь была только громкость затухания, и ReplayGain на Android не действовал вовсе.
        val level = replayGainVolume() * sleepFactor
        val volume = level * playbackFade(player.currentPosition, player.duration, settings.fadeSeconds)
        if (player.volume != volume) player.volume = volume
    }

    /** «Авто» выравнивания: по альбому, если альбом играет подряд, иначе по треку. */
    private fun replayGainVolume(): Float {
        val prepared = queue ?: return 1f
        val song = prepared.current?.song ?: return 1f
        val mode = settings.replayGain.resolved(prepared.items.map { it.song }, prepared.position, prepared.shuffle)
        return mode.volume(song)
    }

    /** Множитель таймера сна: последние полминуты плавно уходит в ноль. */
    private var sleepFactor = 1f

    // MARK: - Скорость, бесконечное воспроизведение, микс, «Поделиться»

    fun setSpeed(value: Float) {
        val speed = value.coerceIn(0.5f, 2f)
        settings.chooseSpeed(speed)
        // Media3 меняет скорость без изменения высоты голоса.
        controller?.setPlaybackSpeed(speed)
    }

    private var extending = false

    /** Играет последний трек очереди — дописываем похожие, которых ещё не было, без паузы на стыке. */
    private fun extendWithSimilar() {
        val api = client ?: return
        val prepared = queue ?: return
        val seed = prepared.current?.song ?: return
        if (!settings.endless || extending || offline || demo || isLocalId(seed.id)) return
        if (prepared.position < prepared.items.lastIndex || prepared.repeatMode != PlaybackQueue.Repeat.off) return
        extending = true
        viewModelScope.launch {
            try {
                val known = prepared.items.map { it.song.id }.toSet()
                val fresh = runCatching { api.similarSongs(seed.id, 40) }.getOrDefault(emptyList())
                    .filter { it.id !in known && isPlayable(it) }.take(20)
                if (fresh.isEmpty() || queue !== prepared || prepared.current?.song?.id != seed.id) return@launch
                prepared.append(fresh)
                // Добавляем в плеер, не пересобирая очередь: играющий трек не прерывается.
                controller?.addMediaItems(prepared.items.takeLast(fresh.size).map { mediaItem(it.song, api, recapEntry(prepared,it.id), null) })
                updatePlayback()
                saveQueue()
            } finally { extending = false }
        }
    }

    /** «Микс по треку»: сам трек и похожие на него. */
    fun playMix(song: Song) {
        val api = client ?: return
        viewModelScope.launch {
            val similar = runCatching { api.similarSongs(song.id) }.getOrDefault(emptyList()).filter { it.id != song.id }
            if (similar.isEmpty()) { notice = tr("Похожих треков не нашлось"); return@launch }
            play(listOf(song) + similar)
        }
    }

    /** Ссылка Navidrome — в системный лист «Поделиться»: мессенджеры, почта, буфер обмена. */
    fun share(song: Song) {
        val api = client ?: return
        viewModelScope.launch {
            val url = runCatching { api.createShare(song.id) }.getOrNull()
            if (url == null) { error = tr("Не удалось создать ссылку. Включи «Поделиться» в настройках Navidrome (EnableSharing)."); return@launch }
            val send = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(android.content.Intent.EXTRA_TEXT, "${song.title} — ${song.artist}\n$url")
            }
            val chooser = android.content.Intent.createChooser(send, tr("Поделиться")).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
            getApplication<android.app.Application>().startActivity(chooser)
        }
    }

    // MARK: - Подключение

    fun checkConnection() {
        val api = client ?: return
        if (connecting) return
        connecting = true
        viewModelScope.launch {
            try {
                api.request("ping", allowCachedFallback = false)
                if (client === api) notice = tr("Navidrome доступен. Вход выполнен.")
            } catch (e: Exception) { if (client === api) report(e) }
            finally { connecting = false }
        }
    }

    fun connect(server: String, username: String, password: String, onSuccess: () -> Unit) {
        if (connecting) return
        connecting = true; error = null
        viewModelScope.launch {
            try {
                val credentials = Credentials(server, username, password)
                val candidate = newClient(credentials)
                candidate.request("ping")
                withContext(Dispatchers.IO) { vault.save(credentials); vault.rememberMode(CredentialVault.Mode.server) }
                resetSession(); client = candidate; demo = false; offline = false; onDeviceOnly = false
                downloads.use(candidate.credentials.account)
                openPins(candidate)
                reloadOnDisk()
                refresh(); connectionFormOpen = false; onSuccess()
                // Только что вошли — может, на этом сервере уже играло что-то на компьютере.
                checkRemoteQueue()
                flushScrobbles()
            } catch (error: Exception) { report(error) }
            finally { connecting = false }
        }
    }

    /** Режим без сервера: только музыка с телефона. */
    fun useOnDevice() {
        connectionFormOpen = false
        resetSession(); client = null; demo = false; offline = false; onDeviceOnly = true
        vault.rememberMode(CredentialVault.Mode.device)
        viewModelScope.launch { reloadOnDisk() }
    }

    fun useDemo() {
        connectionFormOpen = false
        vault.rememberMode(CredentialVault.Mode.demo)
        resetSession(); client = null; demo = true; onDeviceOnly = false; offline = false
        val version = sessionVersion
        viewModelScope.launch {
            val context = getApplication<Application>()
            val files = try {
                withContext(Dispatchers.IO) {
                    val folder = File(context.cacheDir, "listening-demo-v1").apply { mkdirs() }
                    (0 until 5).associateWith { index ->
                        val file = File(folder, "demo_$index.m4a")
                        if (!file.isFile) {
                            val temp = File.createTempFile("audio", ".part", folder)
                            try {
                                context.assets.open("listening/demo_$index.m4a").use { input ->
                                    temp.outputStream().use { output -> input.copyTo(output) }
                                }
                                if (!temp.renameTo(file) && !file.isFile) throw java.io.IOException("Could not prepare demo audio")
                            } finally { temp.delete() }
                        }
                        file.absolutePath
                    }
                }
            } catch (error: java.io.IOException) {
                if (sessionVersion == version) report(error)
                return@launch
            }
            if (sessionVersion == version) demoFiles = files
        }
        albums = DemoLibrary.albums; favorites = albums.takeLast(2)
        artists = albums.map { Artist(it.id, it.artist, 1, it.coverArt) }
    }

    fun showConnect() { connectionFormOpen = true }
    fun closeConnect() { if (!connecting) connectionFormOpen = false }

    fun disconnect() {
        try {
            snapshots.clear()
            vault.clear()
            useOnDevice()
        } catch (_: Exception) { error = tr("Не удалось удалить сохранённый вход.") }
    }

    /**
     * Повторная проверка связи живёт в области жизни модели, а не экрана: как только связь
     * возвращается, баннер исчезает, и работа, привязанная к нему, оборвалась бы на полпути —
     * вместе с досылкой отметок о прослушивании.
     */
    fun retry() { viewModelScope.launch { reconnect() } }

    /** Проверяет связь: при успехе подтягивает библиотеку и досылает отметки о прослушивании. */
    suspend fun reconnect() {
        val api = client ?: return
        try {
            api.request("ping")
            if (client !== api) return
            api.cacheOnly = false
            offline = false
            restoreQueue()
            refresh()
            flushScrobbles()
            checkRemoteQueue()
        } catch (failure: Exception) {
            if (client !== api) return
            if (failure is MusicException && failure.kind == MusicException.Kind.auth) report(failure)
            api.cacheOnly = true
            offline = true
            refresh()
        }
    }

    private fun resetSession() {
        recentJob?.cancel(); recentError = false; recentCheckedAt = null; lastRemoteCheck = 0L; activeDownload = null; downloadJobs = emptyList(); pinSnapshots = emptyList()
        syncJob?.cancel(); remoteQueue = null; listening = null; restored = false
        downloads.use(null)
        pinSync?.cancel(); pinRevision.clear(); pinStore = null; pinnedIds = emptySet(); detailHistory.clear()
        demoFiles = emptyMap(); libraryCheckedAt = null; refreshFailed = false; featuredLoading = false
        recentSongs = emptyList(); downloaded = emptyList(); coverFiles = emptyMap(); downloading = emptySet()
        searchFailed = false; refreshPending = false
        sessionVersion++; detailJob?.cancel(); searchJob?.cancel(); lyricsJob?.cancel(); lyricsSongId = null; lyrics = null; controller?.stop(); controller?.clearMediaItems()
        queue = null
        albums = emptyList(); favorites = emptyList(); starred = emptyList(); artists = emptyList(); playlists = emptyList()
        focusOnSource = null; recentlyPlayed = null; detail = null; search = SearchResult(); searchLoading = false; loading = false; hasMore = false; error = null
    }

    // MARK: - Библиотека сервера

    fun refresh(more: Boolean = false, forceRecent: Boolean = false) {
        val api = client ?: return
        if (!more && !api.cacheOnly) refreshRecent(api, forceRecent)
        if (loading) {
            if (!more) refreshPending = true
            return
        }
        val wasCacheOnly = api.cacheOnly
        val version = sessionVersion
        loading = true; error = null
        viewModelScope.launch {
            try {
                if (more) {
                    val next = api.albums(offset = albums.size)
                    if (version == sessionVersion) { albums = albums + next; hasMore = next.size == 40 }
                } else {
                    val results = coroutineScope {
                        val recent = async { api.albums(allowCachedFallback = false) }
                        val played = async { runCatching { api.albums("recent").firstOrNull() }.getOrDefault(recentlyPlayed) }
                        val starredAlbums = async { runCatching { api.albums("starred") }.getOrDefault(favorites) }
                        val people = async { runCatching { api.artists(allowCachedFallback = false) } }
                        val lists = async { runCatching { api.playlists(allowCachedFallback = false) } }
                        val songs = async { runCatching { api.starredSongs() }.getOrDefault(starred) }
                        val artistResult = people.await()
                        val playlistResult = lists.await()
                        LibraryResult(recent.await(), starredAlbums.await(), artistResult.getOrDefault(artists), playlistResult.getOrDefault(playlists),
                            songs.await(), played.await(), artistResult.isSuccess && playlistResult.isSuccess)
                    }
                    if (version == sessionVersion) {
                        if (wasCacheOnly != api.cacheOnly) return@launch
                        refreshFailed = wasCacheOnly || !results.complete
                        if (!refreshFailed) {
                            val checked = System.currentTimeMillis()
                            libraryCheckedAt = checked
                            syncPrefs.edit().putLong(libraryTimeKey(api), checked).apply()
                        }
                        albums = results.albums; recentlyPlayed = results.recentlyPlayed; favorites = results.favorites; artists = results.artists
                        playlists = (results.playlists + pinnedIds.mapNotNull { pinStore?.read(it)?.playlist }).distinctBy { it.id }
                        starred = results.starred
                        if (!api.cacheOnly) syncPins(api)
                        hasMore = albums.size == 40
                        if (settings.downloadFavorites) download(results.starred.filter { !downloads.isDownloaded(it.id) })
                    }
                }
            } catch (error: Exception) {
                if (version == sessionVersion && wasCacheOnly == api.cacheOnly) {
                    refreshFailed = true
                    if (error is MusicException && error.kind == MusicException.Kind.network) offline = true
                    else if (more || (error is MusicException && error.kind == MusicException.Kind.auth)) report(error)
                }
            } finally {
                if (version == sessionVersion) {
                    loading = false
                    if (refreshPending) { refreshPending = false; refresh() }
                }
            }
        }
    }

    private fun refreshRecent(api: NavidromeClient, force: Boolean) {
        val key = "recent-tracks-time:" + accountHash(api.credentials.account)
        if (recentJob?.isActive == true || (!force && System.currentTimeMillis() - syncPrefs.getLong(key, 0) < 10 * 60_000)) return
        recentJob = viewModelScope.launch {
            try {
                val songs = withContext(Dispatchers.IO) { api.recentSongs() }
                if (client !== api) return@launch
                recentSongs = songs
                recentError = false
                val checked = System.currentTimeMillis()
                recentCheckedAt = checked
                syncPrefs.edit().putLong(key, checked).apply()
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) { if (client === api) recentError = true }
        }
    }

    fun openRecentSongs() {
        loadDetail(Detail(tr("Недавно добавленные треки"), null, "Треки", id = "recent-tracks")) {
            copy(songs = recentSongs, loading = false)
        }
    }

    fun createDeviceAlbum(name: String, selectedIds: Set<String>) {
        val ids = local.map { it.id }.filter { it in selectedIds }
        if (name.isBlank() || ids.isEmpty()) return
        deviceCollections.createAlbum(name.trim(), ids)
        savedAlbums = deviceCollections.albums()
    }

    fun deleteDeviceAlbum() {
        val item = detail?.takeIf { it.kind == "Альбом" && it.id in deviceAlbumSongs } ?: return
        deviceCollections.remove(item.id)
        savedAlbums = deviceCollections.albums()
        search = search.copy(albums = search.albums.filterNot { it.id == item.id })
        closeDetail()
    }

    fun openAlbum(album: Album) {
        if (isLocalId(album.id)) {
            val songs = deviceAlbumSongs[album.id] ?: return
            loadDetail(Detail(album.name, album.coverArt, "Альбом", album.artist, id = album.id)) {
                copy(songs = songs, loading = false)
            }
            return
        }
        val api = client
        val old = api?.cachedSongs(album.id)
        val key = "album-check:" + accountHash("${api?.credentials?.account}:${album.id}")
        val previousIds = syncPrefs.getStringSet("$key-tracks", null)
        val initial = Detail(album.name, album.coverArt, "Альбом", artist = album.artist, id = album.id,
            songs = old.orEmpty(), checkedAt = syncPrefs.getLong(key, 0L).takeIf { it > 0 }, cached = old != null)
        loadDetail(initial) {
            if (demo) return@loadDetail copy(songs = DemoLibrary.songs(album), loading = false)
            if (api == null || (api.cacheOnly && old == null)) {
                val saved = downloaded.filter { it.albumId == album.id }.sortedBy { it.track ?: Int.MAX_VALUE }
                return@loadDetail copy(songs = saved, loading = false, cached = true, available = saved.isNotEmpty())
            }
            if (api.cacheOnly && old != null) return@loadDetail copy(loading = false)
            try {
                val fresh = api.songs(album.id, allowCachedFallback = false)
                val now = System.currentTimeMillis().takeUnless { api.cacheOnly }
                val ids = fresh.mapTo(mutableSetOf()) { it.id }
                if (now != null) syncPrefs.edit().putLong(key, now).putStringSet("$key-tracks", ids).apply()
                val added = if (previousIds == null || now == null) emptySet() else ids - previousIds
                copy(songs = fresh, loading = false, checkedAt = now ?: checkedAt, cached = now == null, addedIds = added)
            } catch (failure: Exception) {
                if (old == null || failure is CancellationException) throw failure
                copy(loading = false, cached = true)
            }
        }
    }

    fun openArtist(artist: Artist) = loadDetail(Detail(artist.name, artist.coverArt, "Исполнитель", id = artist.id)) {
        if (isLocalId(artist.id)) return@loadDetail copy(albums = deviceArtistAlbums[artist.name].orEmpty(),
            songs = local.filter { it.artist == artist.name }, loading = false)
        copy(albums = if (demo) albums.filter { it.artist == artist.name } else client?.artistAlbums(artist.id).orEmpty(), loading = false)
    }

    fun openPlaylist(playlist: Playlist) {
        if (isLocalId(playlist.id)) {
            val songs = visibleDevicePlaylist(playlist.id)
            loadDetail(Detail(playlist.name, songs.firstOrNull()?.coverArt, "Плейлист", id = playlist.id)) {
                copy(songs = songs, loading = false)
            }
            return
        }
        val store = pinStore
        val saved = store?.read(playlist.id)
        val revision = nextPinRevision(playlist.id)
        loadDetail(Detail(playlist.name, playlist.coverArt, "Плейлист", id = playlist.id, songs = saved?.songs.orEmpty())) {
            val api = client ?: return@loadDetail copy(loading = false)
            if (saved != null && (offline || api.cacheOnly)) return@loadDetail copy(loading = false)
            try {
                val entries = api.playlistSongs(playlist.id, allowCachedFallback = saved == null)
                if (playlist.id in pinnedIds && pinRevision[playlist.id] != revision)
                    return@loadDetail copy(songs = store?.read(playlist.id)?.songs ?: entries, loading = false)
                if (store != null && pinStore === store && playlist.id in pinnedIds && !api.cacheOnly) {
                    store.save(playlist, entries)
                    readPinSnapshots()
                    queuePinned(entries)
                }
                copy(songs = entries, loading = false)
            } catch (failure: Exception) {
                if (saved == null || failure is CancellationException) throw failure
                copy(loading = false, cached = true)
            }
        }
    }

    fun checkAlbum() { detail?.takeIf { it.kind == "Альбом" }?.let { openAlbum(Album(it.id, it.title, it.artist.orEmpty(), coverArt = it.cover)) } }

    private fun openPins(api: NavidromeClient) {
        libraryCheckedAt = syncPrefs.getLong(libraryTimeKey(api), 0L).takeIf { it > 0 }
        val store = PinnedPlaylists(getApplication(), api.credentials.account)
        pinStore = store
        readPinSnapshots()
        playlists = pinSnapshots.map { it.playlist }
        recentSongs = api.cachedRecentSongs()
        recentCheckedAt = syncPrefs.getLong("recent-tracks-time:" + accountHash(api.credentials.account), 0).takeIf { it > 0 }
    }

    fun togglePin() {
        val current = detail?.takeIf { it.kind == "Плейлист" && !isLocalId(it.id) && !it.loading } ?: return
        val store = pinStore ?: return
        nextPinRevision(current.id)
        if (current.id in pinnedIds) {
            store.remove(current.id)
            val keep = store.ids.flatMap { store.read(it)?.songs.orEmpty() }.mapTo(mutableSetOf()) { it.id }
            client?.let { downloads.cancelUnusedPins(it.credentials.account, keep) }
        } else {
            store.save(Playlist(current.id, current.title, current.songs.size, current.cover), current.songs)
            queuePinned(current.songs)
        }
        readPinSnapshots()
    }

    private fun queuePinned(songs: List<Song>) {
        val pending = songs.distinctBy { it.id }.filter { !downloads.isDownloaded(it.id) || downloads.isAutomatic(it.id) }
        val api = client ?: return
        if (pending.isNotEmpty() && !offline) {
            downloads.enqueue(api.credentials.account, pending, settings.quality(onWifi), pinOnly = true)
            DownloadService.resume(getApplication())
        }
    }

    fun pinStatus(): String = when {
        downloadsFull -> tr("Достигнут лимит места")
        offline -> tr("Нет связи с сервером") + " · " + tr("Повторить")
        settings.downloadOverWifiOnly && !onWifi -> tr("Ожидает Wi-Fi")
        detail?.songs?.any { it.id in failedDownloads } == true -> tr("Ошибка загрузки · Повторить")
        detail?.songs?.any { it.id == activeDownload } == true -> tr("Скачивается")
        detail?.songs?.any { it.id in downloading } == true -> tr("В очереди")
        else -> tr("Повторить загрузку")
    }

    fun retryPin() {
        val item = detail?.takeIf { it.id in pinnedIds && it.kind == "Плейлист" } ?: return
        if (offline) retry() else queuePinned(item.songs)
    }

    fun checkPinnedPlaylists() {
        val api = client ?: return
        if (pinnedIds.isEmpty() || offline || api.cacheOnly || pinSync?.isActive == true) return
        syncPins(api)
    }

    private fun syncPins(api: NavidromeClient) {
        val store = pinStore ?: return
        pinSync?.cancel()
        pinSync = viewModelScope.launch {
            for (id in store.ids) {
                val saved = store.read(id) ?: continue
                val summary = playlists.firstOrNull { it.id == id } ?: saved.playlist
                try { refreshPin(api, store, summary) }
                catch (cancelled: CancellationException) { throw cancelled }
                catch (_: Exception) {
                    if (client === api && pinStore === store && id in pinnedIds) queuePinned(store.read(id)?.songs.orEmpty())
                }
            }
        }
    }

    private suspend fun refreshPin(api: NavidromeClient, store: PinnedPlaylists, playlist: Playlist) {
        if (client !== api || pinStore !== store || playlist.id !in pinnedIds) return
        if (api.cacheOnly) throw MusicException("Нет связи с сервером", MusicException.Kind.network)
        val revision = nextPinRevision(playlist.id)
        val songs = api.playlistSongs(playlist.id, allowCachedFallback = false)
        if (client !== api || pinStore !== store || playlist.id !in pinnedIds || pinRevision[playlist.id] != revision) return
        val updated = playlist.copy(songCount = songs.size)
        store.save(updated, songs)
        readPinSnapshots()
        queuePinned(songs)
        playlists = playlists.map { if (it.id == updated.id) updated else it }
        detail?.takeIf { it.kind == "Плейлист" && it.id == updated.id && !it.loading }?.let { detail = it.copy(songs = songs) }
    }

    private fun loadDetail(initial: Detail, block: suspend Detail.() -> Detail) {
        val current = detail
        if (current != null && (current.id != initial.id || current.kind != initial.kind)) detailHistory.add(current)
        detailJob?.cancel(); detail = initial
        detailJob = viewModelScope.launch {
            try { val result = initial.block(); ensureActive(); detail = result }
            catch (error: Exception) { if (error !is CancellationException) { report(error); detail = initial.copy(loading = false, available = false) } }
        }
    }

    fun closeDetail() { finishSourceFocus(); detailJob?.cancel(); detail = detailHistory.removeLastOrNull() }
    fun clearDetails() { finishSourceFocus(); detailJob?.cancel(); detailHistory.clear(); detail = null }

    fun search(query: String, more: Boolean = false) {
        if (more && (searchLoading || !moreSearchResults || query.isBlank())) return
        val offsets = if (more) searchOffsets else SearchOffsets(0, 0, 0)
        if (!more) { searchOffsets = SearchOffsets(-1, -1, -1); seenSearchIds.clear() }
        searchJob?.cancel()
        searchFailed = false
        val onDisk = if (query.isBlank()) emptyList() else (local + downloaded).distinctBy { it.id }.filter {
            listOf(it.title, it.artist, it.album).any { field -> field.contains(query, ignoreCase = true) }
        }
        val localResults = if (query.isBlank()) SearchResult() else SearchResult(
            albums = deviceAlbums.filter { it.name.contains(query, true) || it.artist.contains(query, true) },
            artists = deviceArtists.filter { it.name.contains(query, true) },
            playlists = allPlaylists.filter { it.name.contains(query, ignoreCase = true) }, songs = onDisk,
        )
        val previous = if (more) search else localResults
        search = previous
        searchLoading = query.isNotBlank() && online
        if (!searchLoading) return
        searchJob = viewModelScope.launch {
            try {
                if (!more) delay(300)
                val remote = if (demo) SearchResult(
                    albums.filter { (it.name + it.artist).contains(query, ignoreCase = true) },
                    albums.flatMap(DemoLibrary::songs).filter { it.title.contains(query, ignoreCase = true) },
                    artists.filter { it.name.contains(query, ignoreCase = true) },
                ) else client?.search(query, offsets.songs, offsets.albums, offsets.artists) ?: SearchResult()
                ensureActive()
                search = remote.copy(songs = (previous.songs + remote.songs).distinctBy { it.id },
                    albums = (previous.albums + remote.albums).distinctBy { it.id },
                    artists = (previous.artists + remote.artists).distinctBy { it.id }, playlists = localResults.playlists)
                if (!demo) {
                    // Сервер может урезать страницу или игнорировать offset. Локальные совпадения
                    // не должны скрывать следующие страницы тех же треков из каталога сервера.
                    fun next(offset: Int, kind: String, ids: List<String>): Int {
                        if (offset < 0) return -1
                        val fresh = ids.count { seenSearchIds.add(kind to it) }
                        return if (fresh > 0) offset + ids.size else -1
                    }
                    searchOffsets = SearchOffsets(next(offsets.songs, "song", remote.songs.map { it.id }),
                        next(offsets.albums, "album", remote.albums.map { it.id }),
                        next(offsets.artists, "artist", remote.artists.map { it.id }))
                }
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) { searchFailed = true }
            finally { if (isActive) searchLoading = false }
        }
    }

    fun toggleStar(song: Song) {
        if (isLocalId(song.id)) {
            deviceCollections.setFavorite(song.id, song.id !in deviceStars)
            deviceStars = deviceCollections.favoriteIds
            return
        }
        val api = client ?: return
        if (!online) return
        val starring = starred.none { it.id == song.id }
        starred = if (starring) listOf(song) + starred else starred.filterNot { it.id == song.id }
        viewModelScope.launch {
            try { api.favorite(song.id, starring) }
            catch (cancelled: CancellationException) { throw cancelled }
            catch (error: Exception) {
                if (client !== api) return@launch
                report(error)
                starred = if (starring) starred.filterNot { it.id == song.id } else (listOf(song) + starred).distinctBy { it.id }
            }
        }
    }

    fun isStarred(song: Song) = if (isLocalId(song.id)) song.id in deviceStars else starred.any { it.id == song.id }

    fun loadLyrics(song: Song) {
        lyricsJob?.cancel()
        lyricsSongId = song.id
        val api = client
        if (demo || offline) { lyrics = Lyrics(false, emptyList()); return }
        lyrics = null
        lyricsJob = viewModelScope.launch {
            val fromServer = if (api != null && !isLocalId(song.id)) runCatching { api.lyrics(song) }.getOrNull() else null
            ensureActive()
            val found = fromServer?.takeIf { it.lines.isNotEmpty() }
                ?: if (settings.lrclib) runCatching { LrclibClient().lyrics(song) }.getOrNull() else null
            ensureActive()
            lyrics = found ?: Lyrics(false, emptyList())
        }
    }

    /** Включить LRCLIB с экрана текста и сразу поискать для играющего трека. */
    fun searchLrclib() {
        settings.useLrclib(true)
        playback.current?.let(::loadLyrics)
    }

    fun addToPlaylist(playlist: Playlist, songs: List<Song>) {
        if (isLocalId(playlist.id)) {
            if (songs.any { !isLocalId(it.id) }) return
            deviceCollections.save(playlist.id, playlist.name, deviceCollections.tracks(playlist.id) + songs.map { it.id })
            collectionRevision++
            if (detail?.id == playlist.id) openPlaylist(playlist)
            notice = tr("Добавлено в «{playlist}»", "playlist" to playlist.name)
            return
        }
        if (songs.any { isLocalId(it.id) }) return
        val api = client ?: return
        if (offline || songs.isEmpty()) return
        notice = null
        val store = pinStore
        viewModelScope.launch {
            try {
                api.addToPlaylist(playlist.id, songs.map { it.id })
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (failure: Exception) {
                if (client === api) report(failure)
                return@launch
            }
            if (client !== api || pinStore !== store) return@launch
            try {
                if (store != null && playlist.id in pinnedIds) {
                    refreshPin(api, store, playlist)
                } else {
                    val updated = api.playlists()
                    if (client === api) playlists = updated
                }
                if (client === api) notice = tr("Добавлено в «{playlist}»", "playlist" to playlist.name)
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) {
                if (client !== api) return@launch
                // Изменение уже подтверждено сервером. Повторная отправка могла бы создать дубликат.
                notice = tr("Треки добавлены. Состав «{playlist}» обновится при подключении.", "playlist" to playlist.name)
            }
        }
    }

    fun removeDeviceEntries(rows: Set<Int>) {
        val item = detail?.takeIf { it.kind == "Плейлист" && isLocalId(it.id) } ?: return
        val visibleIds = item.songs.mapTo(mutableSetOf()) { it.id }
        val stored = deviceCollections.tracks(item.id)
        val visibleIndices = stored.indices.filter { stored[it] in visibleIds }
        val removed = rows.mapNotNull(visibleIndices::getOrNull).toSet()
        if (removed.isEmpty()) return
        val updated = item.songs.filterIndexed { index, _ -> index !in rows }
        deviceCollections.save(item.id, item.title, stored.filterIndexed { index, _ -> index !in removed })
        collectionRevision++
        detail = item.copy(songs = updated)
    }

    fun deleteDevicePlaylist() {
        val item = detail?.takeIf { it.kind == "Плейлист" && isLocalId(it.id) } ?: return
        deviceCollections.remove(item.id)
        collectionRevision++
        closeDetail()
    }

    fun createPlaylist(name: String, songs: List<Song>, onDevice: Boolean = songs.isNotEmpty() && songs.all { isLocalId(it.id) }) {
        if (name.isBlank()) return
        if (onDevice) {
            if (songs.any { !isLocalId(it.id) }) return
            deviceCollections.create(name.trim(), songs.map { it.id })
            collectionRevision++
            notice = tr("Плейлист «{name}» создан", "name" to name.trim())
            return
        }
        if (offline || songs.any { isLocalId(it.id) }) return
        val api = client ?: return
        viewModelScope.launch {
            try {
                api.createPlaylist(name, songs.map { it.id })
                if (client !== api) return@launch
                notice = tr("Плейлист «{name}» создан", "name" to name)
                val updated = api.playlists()
                if (client === api) playlists = (updated + pinSnapshots.map { it.playlist }).distinctBy { it.id }
            } catch (error: Exception) { if (client === api) report(error) }
        }
    }

    // MARK: - Своя музыка и загрузки

    suspend fun reloadOnDisk() {
        val api = client
        downloads.use(api?.credentials?.account)
        deviceFiles = runCatching { localLibrary.scan() + downloads.legacySongs() }.getOrDefault(emptyList())
        val copies = runCatching { downloads.load() }.getOrDefault(emptyList())
        if (client !== api) return
        downloaded = copies
        deviceLibraryLoaded = true
        coverFiles = downloads.coverFiles()
        // Что играбельно, теперь известно — можно вернуть сохранённую очередь.
        restoreQueue()
    }

    fun importMusic(uris: List<Uri>) {
        if (uris.isEmpty() || importing) return
        importing = true
        viewModelScope.launch {
            try {
                val result = localLibrary.import(uris)
                importFailures = result.failed
                reloadOnDisk()
                notice = if (result.added == 0 && result.duplicates == 0 && result.failed.isEmpty()) tr("Новых треков не найдено")
                else tr("Добавлено {added} · Уже есть {duplicates} · Ошибок {failed}",
                    "added" to result.added, "duplicates" to result.duplicates, "failed" to result.failed.size)
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (failure: Exception) { importFailures = uris; report(failure) }
            finally { importing = false }
        }
    }

    var incomingPlaylist by mutableStateOf<LocalLibrary.PlaylistImport?>(null); private set
    fun inspectPlaylist(uri: Uri) {
        if (importing || incomingPlaylist != null) return
        importing = true
        viewModelScope.launch {
            try { incomingPlaylist = localLibrary.inspectPlaylist(uri) }
            catch (e: CancellationException) { throw e }
            catch (_: Exception) { error = tr("Не удалось прочитать файл плейлиста. Проверь формат и целостность.") }
            finally { importing = false }
        }
    }

    fun closePlaylistImport() {
        val item = incomingPlaylist ?: return
        incomingPlaylist = null
        viewModelScope.launch(Dispatchers.IO) { item.staging.deleteRecursively() }
    }

    fun acceptPlaylistImport() {
        val item = incomingPlaylist ?: return
        if (importing) return
        importing = true
        incomingPlaylist = null
        viewModelScope.launch {
            try {
                localLibrary.installPlaylist(item, deviceCollections)
                reloadOnDisk()
                collectionRevision++
                notice = tr("Плейлист сохранён на устройстве")
            } catch (e: CancellationException) { throw e }
            catch (_: Exception) { error = tr("Не удалось сохранить плейлист. Проверь свободное место.") }
            finally { withContext(NonCancellable + Dispatchers.IO) { item.staging.deleteRecursively() }; importing = false }
        }
    }

    private fun visibleDevicePlaylist(id: String): List<Song> {
        val catalog = deviceCollections.serverTracks(id, recapOwner).associateBy { it.id } + localById
        return PlaylistPackage.visibleTracks(deviceCollections.tracks(id), catalog)
    }
    fun saveRecap(year: Int, songs: List<Song>) {
        if (songs.isEmpty()) return
        val owner = recapOwner.takeIf { songs.any { song -> !isLocalId(song.id) } }
        if (owner == null && songs.any { !isLocalId(it.id) }) return
        val title = tr("Мой {year}", "year" to year)
        deviceCollections.saveRecap(year, title, owner, songs)
        collectionRevision++
        notice = tr("Плейлист «{name}» сохранён", "name" to title)
    }
    private fun exportOrder(id: String) = PlaylistPackage.exportOrder(visibleDevicePlaylist(id),localLibrary::pathOf)
    fun canExportPlaylist(id: String) = exportOrder(id) != null

    fun exportPlaylist(id: String, uri: Uri) {
        val list = devicePlaylists.firstOrNull { it.id == id } ?: return
        val ids = exportOrder(id) ?: run { error = tr("Для переноса нужны локальные аудиофайлы всех треков."); return }
        viewModelScope.launch {
            try { localLibrary.exportPlaylist(uri,list.name,ids); notice = tr("Плейлист экспортирован") }
            catch (e: CancellationException) { throw e }
            catch (_: Exception) { error = tr("Не удалось экспортировать файлы плейлиста.") }
        }
    }

    fun rescan() { viewModelScope.launch { reloadOnDisk(); notice = tr("Треков на телефоне: {n}", "n" to local.size) } }

    enum class WebAction { play, queue, download }

    fun addWebLink(raw: String, action: WebAction, done: () -> Unit) {
        if (checkingWebLink) return
        val link = DirectAudioLink.parse(raw) ?: run { error = tr("Введи прямую ссылку на аудиофайл (http или https)."); return }
        if (action == WebAction.download) {
            downloadWeb(link)
            done()
            return
        }
        val version = sessionVersion
        checkingWebLink = true
        viewModelScope.launch {
            try {
                val entry = withContext(Dispatchers.IO) { webTracks.prepare(link) }
                if (version != sessionVersion) return@launch
                webEntries = webTracks.entries.value
                if (action == WebAction.play) play(listOf(entry.song))
                else if (queue != null) appendToQueue(listOf(entry.song))
                else {
                    val prepared = PlaybackQueue(listOf(entry.song), 0, false)
                    queue = prepared
                    controller?.pause()
                    pushQueue(prepared, play = false)
                    notice = tr("Добавлено в очередь")
                }
                done()
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) { error = tr("Не удалось открыть аудиофайл. Проверь ссылку и подключение к интернету.") }
            finally { checkingWebLink = false }
        }
    }

    fun replaceWebSource(id: String, raw: String) {
        val link = DirectAudioLink.parse(raw) ?: return
        webTracks.replaceSource(id,link)
        DownloadService.resume(getApplication())
    }

    fun downloadWeb(link: DirectAudioLink) {
        webTracks.enqueue(link)
        if (webTracks.hasJobs()) {
            DownloadService.resume(getApplication())
            notice = tr("Добавлено в загрузки")
        } else notice = tr("Скачано")
    }

    fun webStatus(entry: WebTracks.Entry): String = when (entry.status) {
        WebTracks.Status.online -> tr("Аудиоссылка")
        WebTracks.Status.queued -> tr(if (downloads.allowedNetwork(settings, false)) "В очереди" else "Ожидает подходящей сети")
        WebTracks.Status.downloading -> tr("Скачивается")
        WebTracks.Status.saved -> tr("Скачано")
        WebTracks.Status.removed -> tr("Копия удалена")
        WebTracks.Status.failed -> tr("Ошибка загрузки · Повторить")
    }

    fun removeLocal(song: Song) {
        viewModelScope.launch {
            try {
                withContext(Dispatchers.IO) {
                    when {
                        song.id.startsWith(DirectAudioLink.PREFIX) -> webTracks.remove(song.id, copyOnly = false)
                        song.id.startsWith("local:legacy:") -> downloads.removeLegacy(song.id)
                        else -> localLibrary.remove(song)
                    }
                }
            } catch (_: java.io.IOException) { error = tr("Не удалось удалить файл."); return@launch }
            webEntries = webTracks.entries.value
            reloadOnDisk()
            if (local.none { it.id == song.id }) {
                deviceCollections.forgetTrack(song.id)
                savedAlbums = deviceCollections.albums()
                deviceStars = deviceCollections.favoriteIds
                collectionRevision++
            }
        }
    }

    fun download(songs: List<Song>) {
        val api = client ?: return
        downloads.use(api.credentials.account)
        downloads.enqueue(api.credentials.account, songs, settings.quality(onWifi))
        DownloadService.resume(getApplication())
    }

    private fun prepareOffline() {
        val api = client ?: return
        val prepared = queue ?: return
        if (!settings.prepareQueue || offline) return
        val upcoming = prepared.upcoming.map { it.song }
        val currentId = prepared.current?.song?.id
        viewModelScope.launch {
            downloads.prepare(api, upcoming, currentId, settings)
            if (client === api && downloads.jobs().isNotEmpty()) DownloadService.resume(getApplication())
        }
    }

    fun removeDownload(song: Song) {
        if (song.id in webEntries) {
            viewModelScope.launch {
                try { withContext(Dispatchers.IO) { webTracks.remove(song.id, copyOnly = true) } }
                catch (_: java.io.IOException) { error = tr("Не удалось удалить файл.") }
            }
            return
        }
        if (repairingSongID == song.id) return
        if (pinnedIds.any { pinStore?.read(it)?.songs?.any { track -> track.id == song.id } == true }) {
            notice = tr("Трек хранится в закреплённом плейлисте")
            return
        }
        val api = client
        viewModelScope.launch {
            downloads.remove(song)
            val copies = runCatching { downloads.load() }.getOrDefault(downloaded)
            if (api !== client) return@launch
            downloaded = copies
            coverFiles = downloads.coverFiles()
        }
    }

    var repairingSongID: String? by mutableStateOf(null); private set

    fun repairTrack(song: Song) {
        val api = client ?: return
        if (repairingSongID != null || offline || isLocalId(song.id)) return
        val prepared = queue
        val entry = prepared?.current?.id
        repairingSongID = song.id
        viewModelScope.launch {
            try {
                downloads.repair(api, song, settings, settings.quality(onWifi))
                if (client !== api) return@launch
                val copies = downloads.load()
                if (client !== api) return@launch
                downloaded = copies; coverFiles = downloads.coverFiles()
                if (prepared != null && queue === prepared && prepared.current?.id == entry && playback.current?.id == song.id) {
                    val playing = controller?.playWhenReady == true
                    pushQueue(prepared, play = playing)
                    if (!playing) controller?.pause()
                }
                notice = tr("Загрузка обновлена")
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) { if (client === api) error = tr("Не удалось обновить загрузку. Старая копия сохранена.") }
            finally { repairingSongID = null }
        }
    }

    fun trackSource(song: Song): SourceKind {
        val uri = if (playback.current?.id == song.id) controller?.currentMediaItem?.localConfiguration?.uri else null
        if (uri != null) return if (uri.scheme == "file" || uri.scheme == "content") {
            if (isLocalId(song.id) && song.id !in webEntries) SourceKind.local else SourceKind.download
        } else SourceKind.stream
        return sourceOf(song)
    }

    fun trackDiagnostics(song: Song): String {
        return org.json.JSONObject().apply {
            put("app", "Nocturne Player"); put("platform", "Android"); put("version", BuildConfig.VERSION_NAME)
            put("title", song.title); put("source", trackSource(song).name)
            song.duration?.let { put("catalogDurationSeconds", it) }; song.suffix?.let { put("originalFormat", it) }
            currentPlayer(song)?.let { player ->
                val output = audioOutputInfo(getApplication(), player.volume)
                player.duration.takeIf { it > 0 }?.let { put("playerDurationSeconds", it / 1000.0) }
                put("positionSeconds", player.currentPosition / 1000.0)
                put("playing", player.isPlaying)
                put("outputPortTypes", output.routes.joinToString(",") { it.name })
                output.systemVolume?.let { put("systemVolume", it.toDouble()) }
                put("playerVolume", output.playerVolume.toDouble())
                put("eqEnabled", settings.equalizerEnabled)
                put("fadeSeconds", settings.fadeSeconds.toDouble())
                put("replayGainMode", settings.replayGain.name)
            }
        }.toString(2)
    }

    private fun currentPlayer(song: Song) = controller?.takeIf { it.currentMediaItem?.mediaId == song.id }

    fun audioOutput(song: Song) = currentPlayer(song)?.let { audioOutputInfo(getApplication(), it.volume) }
    fun mediaDuration(song: Song) = currentPlayer(song)?.duration?.takeIf { it > 0 }

    var soundReport by mutableStateOf<String?>(null)
    fun reportSilentPlayback(song: Song) {
        val player = currentPlayer(song) ?: return
        val context = getApplication<Application>()
        soundReport = PlaybackEvidence.capture(context, player.currentPosition, player.playWhenReady, settings.equalizerEnabled,
            settings.fadeSeconds, audioOutputInfo(context,player.volume))
        restoreAudioOutput(song)
    }
    fun lastSoundReport() = getApplication<Application>().getSharedPreferences("audio-incident", android.content.Context.MODE_PRIVATE).getString("last",null)
    fun restoreAudioOutput(song: Song) {
        val player = currentPlayer(song) ?: return
        val resume = player.playWhenReady && player.playbackState != Player.STATE_ENDED
        // В Media3 stop освобождает аудиорендерер и сохраняет текущий элемент, позицию и очередь.
        player.stop()
        player.playWhenReady = resume
        player.prepare()
    }

    fun isAutomatic(song: Song) = downloads.isAutomatic(song.id)
    fun isDownloaded(song: Song) = webEntries[song.id]?.status == WebTracks.Status.saved || downloads.isDownloaded(song.id)

    private val online: Boolean get() = (client != null && !offline) || demo

    private val onWifi: Boolean
        get() {
            val manager = getApplication<Application>().getSystemService(ConnectivityManager::class.java) ?: return true
            val capabilities = manager.getNetworkCapabilities(manager.activeNetwork) ?: return false
            return capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) || capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
        }

    /** Можно ли сыграть трек прямо сейчас — правило из shared/cases/source.json. */
    fun isPlayable(song: Song) = sourceOf(song) != SourceKind.unavailable

    private fun sourceOf(song: Song): SourceKind {
        webEntries[song.id]?.let { return when {
            it.status == WebTracks.Status.saved -> SourceKind.download
            it.verified -> SourceKind.stream
            else -> SourceKind.unavailable
        } }
        if (demoPath(song) != null) return SourceKind.local
        return chooseSource(song.id, Availability(
            local = localIds, downloaded = downloadedByID.keys, online = client != null && !offline,
        ))
    }

    // MARK: - Воспроизведение

    fun playDetail(entries: List<IndexedValue<Song>>, index: Int, shuffle: Boolean = false) {
        val collection = detail ?: return
        val kind = if (collection.kind == "Плейлист") "playlist" else if (collection.kind == "Альбом") "album" else null
        playCollection(collection.songs, entries, index, shuffle, kind, collection.id, collection.title)
    }

    fun playFeatured(album: Album) {
        if (featuredLoading) return
        val version = sessionVersion
        val startingQueue = queue
        featuredLoading = true
        viewModelScope.launch {
            try {
                val songs = when {
                    isLocalId(album.id) -> deviceAlbumSongs[album.id].orEmpty()
                    demo -> DemoLibrary.songs(album)
                    else -> client?.songs(album.id).orEmpty()
                }
                if (version != sessionVersion || startingQueue !== queue) return@launch
                val first = songs.indexOfFirst(::isPlayable)
                if (first < 0) { notice = tr("Нет доступных треков"); return@launch }
                playCollection(songs, songs.withIndex().toList(), first, false, "album", album.id, album.name)
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                if (version == sessionVersion) report(error)
            } finally { if (version == sessionVersion) featuredLoading = false }
        }
    }

    private fun playCollection(songs: List<Song>, entries: List<IndexedValue<Song>>, index: Int, shuffle: Boolean, kind: String?, collectionId: String, title: String) {
        val occurrences = mutableMapOf<String, Int>()
        val sources = if (kind == null) emptyList() else songs.map { song ->
            val occurrence = occurrences.getOrDefault(song.id, 0)
            occurrences[song.id] = occurrence + 1
            CollectionTrack(kind, collectionId, title, occurrence)
        }
        play(entries.map { it.value }, index, shuffle, entries.map { sources.getOrNull(it.index) })
    }

    fun play(songs: List<Song>, index: Int = 0, shuffle: Boolean = false, sources: List<CollectionTrack?> = emptyList()) {
        val chosen = songs.getOrNull(index) ?: return
        if (!isPlayable(chosen)) { notice = tr("Трек не скачан — недоступен без сети"); return }
        val entries = songs.withIndex().filter { isPlayable(it.value) }
        val prepared = PlaybackQueue(entries.map { it.value }, entries.indexOfFirst { it.index == index }, shuffle, entries.map { sources.getOrNull(it.index) })
        queue = prepared
        pushQueue(prepared, play = true)
    }

    fun playNext(songs: List<Song>) {
        val prepared = queue ?: return play(songs)
        val playable = songs.filter { isPlayable(it) }
        if (playable.isEmpty()) return
        prepared.insertNext(playable)
        pushQueue(prepared, play = false, keepPosition = true)
        notice = if (playable.size == 1) tr("Сыграет следующим") else tr("Следующими: {n}", "n" to playable.size)
    }

    fun appendToQueue(songs: List<Song>) {
        val prepared = queue ?: return play(songs)
        val playable = songs.filter { isPlayable(it) }
        if (playable.isEmpty()) return
        prepared.append(playable)
        pushQueue(prepared, play = false, keepPosition = true)
        notice = if (playable.size == 1) tr("Добавлено в очередь") else tr("В очередь: {n}", "n" to playable.size)
    }

    fun removeFromQueue(index: Int) {
        val prepared = queue ?: return
        val entry = prepared.items.getOrNull(index) ?: return
        if (index == prepared.position) return
        prepared.remove(entry.id)
        controller?.removeMediaItem(index)
        updatePlayback(); saveQueue(); prepareOffline()
    }

    fun moveUpcoming(index: Int, direction: Int) {
        val prepared = queue ?: return
        val relative = index - prepared.position - 1
        val destination = relative + direction
        if (relative !in prepared.upcoming.indices || destination !in prepared.upcoming.indices) return
        prepared.moveUpcoming(listOf(relative), destination)
        // Media3 переносит только выбранный элемент и сохраняет текущий аудиобуфер.
        controller?.moveMediaItem(index, index + direction)
        updatePlayback(); saveQueue(); prepareOffline()
    }

    fun waveformPath(song: Song): String? = when (sourceOf(song)) {
        SourceKind.local -> demoPath(song) ?: localLibrary.pathOf(song.id) ?: downloads.legacyPath(song.id)
        SourceKind.download -> webTracks.path(song.id) ?: downloads.pathOf(song.id)
        else -> null
    }

    /**
     * Порядок треков задаёт общая очередь из ядра, а ExoPlayer только проигрывает готовый список:
     * своё перемешивание у него другое, и «назад» после него ведёт не туда.
     */
    private fun pushQueue(prepared: PlaybackQueue, play: Boolean, keepPosition: Boolean = false, startAtMillis: Long = 0) {
        val api = client
        val player = controller ?: run { error = tr("Аудиосервис ещё подключается. Попробуй через секунду."); return }
        val items = prepared.items.mapIndexed { index, entry ->
            val resume = listening?.startedAt?.takeIf { (restoringQueue || keepPosition) && index == prepared.position && listening?.songId == entry.song.id }
            mediaItem(entry.song, api, recapEntry(prepared,entry.id), resume)
        }
        // Место старта задаём вместе со списком: отдельная перемотка сразу после setMediaItems теряется.
        val position = if (keepPosition) player.currentPosition else startAtMillis
        if (keepPosition) restoringSession = listening?.copy()
        player.setMediaItems(items, prepared.position, position)
        player.repeatMode = when (prepared.repeatMode) {
            PlaybackQueue.Repeat.off -> Player.REPEAT_MODE_OFF
            PlaybackQueue.Repeat.all -> Player.REPEAT_MODE_ALL
            PlaybackQueue.Repeat.one -> Player.REPEAT_MODE_ONE
        }
        player.prepare()
        if (play || player.isPlaying) player.play()
        updatePlayback()
        // Восстановленную при запуске очередь (play = false) сразу на сервер не шлём: там может
        // лежать более свежая с другого устройства, и её сначала надо предложить.
        saveQueue(soon = play)
        prepareOffline()
    }

    private var recorderQueue: PlaybackQueue? = null
    private var recorderQueueId = ""
    private fun recapEntry(queue: PlaybackQueue, id: String): String {
        if (recorderQueue !== queue) {
            recorderQueue = queue
            recorderQueueId = java.util.UUID.randomUUID().toString()
        }
        return "$recorderQueueId:$id"
    }

    private fun mediaItem(song: Song, api: NavidromeClient?, queueEntry: String, resume: Long?): MediaItem {
        val source = sourceOf(song)
        val quality = settings.quality(onWifi)
        val uri = when (source) {
            SourceKind.local -> waveformPath(song)?.let { Uri.fromFile(File(it)).toString() }
            SourceKind.download -> waveformPath(song)?.let { Uri.fromFile(File(it)).toString() }
            SourceKind.stream -> webEntries[song.id]?.source?.url ?: api?.stream(song.id, quality)
            SourceKind.unavailable -> null
        }
        val extras = Bundle().apply {
            if (!demo && !YearRecap.isRadio(song.id)) {
                putString("recapOwner", if (isLocalId(song.id)) YearRecap.DEVICE else recapOwner)
                putString("recapEntry", queueEntry)
                if (resume != null) putLong("recapResume", resume)
            }
            putString("coverId", song.coverArt)
            if (source == SourceKind.stream && quality == StreamQuality.original && api != null && !isLocalId(song.id)) {
                cachedDurationKey(api.credentials.account,song)?.let { putString("durationKey",it) }
            }
            putLong("durationMillis", ((song.duration ?: 0.0) * 1000).toLong())
        }
        val artwork = song.coverArt?.let { cover ->
            if (cover.startsWith(LocalLibrary.FILE_COVER_PREFIX)) Uri.fromFile(File(cover.removePrefix(LocalLibrary.FILE_COVER_PREFIX)))
            else api?.cover(cover)?.let(Uri::parse)
        }
        return MediaItem.Builder().setMediaId(song.id).setUri(uri).setMediaMetadata(
            MediaMetadata.Builder().setTitle(song.title).setArtist(song.artist).setAlbumTitle(song.album)
                .setArtworkUri(artwork).setExtras(extras).build()
        ).build()
    }

    fun toggle() {
        controller?.let {
            if (it.playWhenReady) it.pause() else {
                if (it.playbackState == Player.STATE_ENDED) it.seekToDefaultPosition()
                it.play()
            }
        }
    }

    fun next() {
        val prepared = queue ?: return controller?.seekToNextMediaItem() ?: Unit
        val position = prepared.nextPosition(false) ?: return
        prepared.jump(position)
        controller?.seekToDefaultPosition(position)
        controller?.play()
    }

    fun previous() {
        val player = controller ?: return
        // Первые секунды «назад» означает «в начало», дальше — к предыдущему треку.
        if (player.currentPosition > 3000) return player.seekTo(0)
        val prepared = queue ?: return player.seekToPrevious()
        val position = prepared.previousPosition() ?: return player.seekTo(0)
        prepared.jump(position)
        player.seekToDefaultPosition(position)
        player.play()
    }

    fun seek(position: Long) { controller?.seekTo(position.coerceAtLeast(0)) }

    fun selectQueue(index: Int) {
        queue?.jump(index)
        controller?.let { it.seekToDefaultPosition(index); it.play() }
    }

    fun toggleShuffle() {
        val prepared = queue ?: return
        prepared.setShuffle(!prepared.shuffle)
        pushQueue(prepared, play = false, keepPosition = true)
    }

    fun cycleRepeat() {
        val prepared = queue ?: return
        prepared.repeatMode = when (prepared.repeatMode) {
            PlaybackQueue.Repeat.off -> PlaybackQueue.Repeat.all
            PlaybackQueue.Repeat.all -> PlaybackQueue.Repeat.one
            PlaybackQueue.Repeat.one -> PlaybackQueue.Repeat.off
        }
        controller?.repeatMode = when (prepared.repeatMode) {
            PlaybackQueue.Repeat.off -> Player.REPEAT_MODE_OFF
            PlaybackQueue.Repeat.all -> Player.REPEAT_MODE_ALL
            PlaybackQueue.Repeat.one -> Player.REPEAT_MODE_ONE
        }
        updatePlayback()
    }

    /** Таймер сна: `null` выключает, `0` — остановиться в конце текущего трека. */
    fun setSleepTimer(minutes: Int?) {
        sleepJob?.cancel()
        sleepAt = null
        sleepAtTrackEnd = minutes == 0
        if (minutes == null || minutes <= 0) return
        val deadline = System.currentTimeMillis() + minutes * 60_000L
        sleepAt = deadline
        // Последние полминуты музыка плавно затихает — тишина не будит резким обрывом.
        val fadeMillis = minOf(30_000L, minutes * 60_000L)
        sleepJob = viewModelScope.launch {
            try {
                delay(minutes * 60_000L - fadeMillis)
                val steps = (fadeMillis / 100).toInt().coerceAtLeast(1)
                for (step in 1..steps) {
                    delay(100)
                    sleepFactor = kotlin.math.cos(step.toFloat() / steps * Math.PI.toFloat() / 2)
                }
                controller?.pause()
                sleepAt = null
                notice = tr("Таймер сна: музыка остановлена")
            } finally { sleepFactor = 1f }
        }
    }

    /** Кому принадлежит очередь: сервер или режим без сервера. Чужую не восстанавливаем. */
    private val queueOwner: String?
        get() = client?.credentials?.account ?: if (onDeviceOnly) "on-device" else null

    private fun saveQueue(soon: Boolean = false) {
        val prepared = queue ?: return
        val owner = queueOwner ?: return
        syncToServer(soon)
        snapshots.save(
            QueueSnapshots.Snapshot(
                account = owner,
                natural = prepared.natural.map { it.song },
                currentId = prepared.current?.song?.id,
                shuffle = prepared.shuffle,
                repeat = prepared.repeatMode,
                positionMillis = playback.position,
                startedAt = startedAt,
                scrobbled = scrobbled,
                listening = listening,
                queueState = prepared.snapshot(),
            )
        )
    }

    // MARK: - Очередь на сервере

    /**
     * Сохраняет очередь на сервер: сразу после смены трека, правки очереди или паузы, а во время
     * игры — раз в полминуты. Только треки с сервера: свои файлы другим устройствам не сыграть.
     */
    private fun syncToServer(soon: Boolean) {
        val api = client ?: return
        val prepared = queue ?: return
        if (offline || demo || restoringQueue || remoteQueue != null || (!soon && (!playback.playing || System.currentTimeMillis() - lastServerSync < 30_000))) return
        val entries = prepared.items.withIndex().filterNot { isLocalId(it.value.song.id) || it.value.song.id.startsWith("radio:") || it.value.song.id.startsWith("radio-") }
        val index = entries.indexOfFirst { it.index == prepared.position }
        if (index < 0) return
        val ids = entries.map { it.value.song.id }
        val position = playback.position
        lastServerSync = System.currentTimeMillis()
        syncJob?.cancel()
        syncJob = viewModelScope.launch {
            if (soon) delay(1500)
            if (client === api && remoteQueue == null) runCatching { api.saveIndexedQueue(ids, index, position) }
        }
    }

    /** Спрашивает сервер, не сохранило ли другое устройство очередь позже нас. */
    /**
     * Новая версия: при открытии приложения не чаще раза в 6 часов и молча, по кнопке — с ответом.
     * В отладочной сборке сама не проверяет: её подпись другая, поверх неё релиз не встанет.
     */
    fun checkForAppUpdate(manual: Boolean = false) {
        val now = System.currentTimeMillis()
        if (checkingForAppUpdate || !manual && (BuildConfig.DEBUG || now - lastUpdateCheck < 6 * 60 * 60 * 1000L)) return
        checkingForAppUpdate = true
        lastUpdateCheck = now
        viewModelScope.launch {
            runCatching { updater.check() }
                .onSuccess { found ->
                    android.util.Log.i("Nocturne", "update check: installed ${updater.installedCode}, available ${found?.versionName ?: "none newer"}")
                    appUpdate = found
                    if (manual && found == null) notice = tr("Установлена последняя версия")
                }
                .onFailure {
                    android.util.Log.w("Nocturne", "update check failed", it)
                    if (manual) error = "${tr("Не удалось проверить обновления.")} ${it.message.orEmpty()}"
                }
            checkingForAppUpdate = false
        }
    }

    /** Скачать и поставить поверх. Первый раз Android попросит разрешить установку из Nocturne. */
    fun installAppUpdate() {
        val update = appUpdate ?: return
        if (updateProgress != null) return
        if (!updater.canInstall()) {
            notice = tr("Разреши установку из Nocturne Player и нажми «Обновить» ещё раз")
            getApplication<Application>().startActivity(updater.permissionIntent())
            return
        }
        viewModelScope.launch {
            updateProgress = 0f
            try {
                val file = updater.download(update) { done -> updateProgress = done }
                withContext(Dispatchers.IO) { updater.install(file) }
            } catch (failure: Exception) {
                error = "${tr("Не удалось установить обновление.")} ${failure.message.orEmpty()}"
                updateProgress = null
            }
        }
    }

    fun dismissAppUpdate() { appUpdate = null }

    fun checkRemoteQueue() {
        val api = client ?: return
        if (offline || demo || System.currentTimeMillis() - lastRemoteCheck < 15_000) return
        lastRemoteCheck = System.currentTimeMillis()
        viewModelScope.launch {
            val remote = runCatching { api.playQueue() }.getOrNull() ?: return@launch
            if (client !== api || remote.changedAt <= 0 ||
                remote.changedAt < syncPrefs.getLong("server-queue-at:$queueOwner", 0) || remoteStamp(remote) == syncPrefs.getString("ack:$queueOwner", null)) return@launch
            if (remote.changedBy == api.queueWriter) { acknowledge(remote); return@launch }
            // Уже на том же месте — предлагать нечего.
            val localQueue = queue?.items?.withIndex()?.filterNot { isLocalId(it.value.song.id) || it.value.song.id.startsWith("radio:") || it.value.song.id.startsWith("radio-") }.orEmpty()
            if (localQueue.map { it.value.song.id } == remote.songs.map { it.id } &&
                localQueue.indexOfFirst { it.index == queue?.position } == remote.positionInQueue &&
                kotlin.math.abs(playback.position - remote.positionMillis) < 2000) return@launch
            syncJob?.cancel()
            remoteQueue = remote
        }
    }

    private fun remoteStamp(remote: RemoteQueue) = accountHash(buildString {
        append(remote.changedAt).append('|').append(remote.positionInQueue).append('|').append(remote.positionMillis).append('|')
        append(remote.changedBy.length).append(':').append(remote.changedBy)
        for (song in remote.songs) append(song.id.length).append(':').append(song.id)
    })
    private fun acknowledge(remote: RemoteQueue) {
        // Сравниваем только отметки, выставленные сервером. Часы телефона могут спешить.
        syncPrefs.edit().putLong("server-queue-at:$queueOwner", remote.changedAt)
            .putString("ack:$queueOwner", remoteStamp(remote)).apply()
    }

    fun acceptRemoteQueue() {
        val remote = remoteQueue ?: return
        remoteQueue = null
        acknowledge(remote)
        val entries = remote.songs.withIndex().filter { isPlayable(it.value) }
        val songs = entries.map { it.value }
        if (songs.isEmpty()) return
        val found = entries.indexOfFirst { it.index == remote.positionInQueue }
        val index = found.coerceAtLeast(0)
        val prepared = PlaybackQueue(songs, index, false)
        queue = prepared
        pushQueue(prepared, play = true, startAtMillis = if (found >= 0) remote.positionMillis else 0)
    }

    fun dismissRemoteQueue() {
        remoteQueue?.let(::acknowledge)
        remoteQueue = null
    }

    /** Очередь возвращается на паузе, с того же места: включать звук самовольно при запуске нельзя. */
    private fun restoreQueue() {
        if (restored || queue != null) return
        val player = controller ?: return
        val owner = queueOwner ?: return
        val snapshot = snapshots.load() ?: run { restored = true; return }
        if (snapshot.account != owner) { restored = true; return }
        val index = snapshot.natural.indexOfFirst { it.id == snapshot.currentId }.coerceAtLeast(0)
        val prepared = runCatching { snapshot.queueState?.let(PlaybackQueue::restore) ?: PlaybackQueue(snapshot.natural, index, snapshot.shuffle) }.getOrNull() ?: return
        prepared.repeatMode = snapshot.repeat
        // При старте сначала доступен только кэш. Поток и каталог подключаются позднее.
        if (prepared.current?.song?.let(::isPlayable) != true) return
        restored = true
        queue = prepared
        listening = snapshot.listening ?: prepared.current?.song?.let { ListeningSession(owner, it.id, startedAt = snapshot.startedAt, submitted = snapshot.scrobbled) }
        listening?.recover(scrobbles.all(owner))
        startedAt = listening?.startedAt ?: snapshot.startedAt
        scrobbled = listening?.submitted ?: snapshot.scrobbled
        restoringSession = listening?.copy()
        restoringQueue = true
        pushQueue(prepared, play = false, startAtMillis = snapshot.positionMillis.coerceAtLeast(0))
        restoringQueue = false
        updatePlayback()
    }

    private fun onTrackChanged() {
        if (restoringQueue) return
        val player = controller ?: return
        restoringSession?.let { session ->
            restoringSession = null
            if (session.songId == player.currentMediaItem?.mediaId) {
                listening = session; startedAt = session.startedAt; scrobbled = session.submitted
                return
            }
        }
        queue?.let { prepared ->
            if (player.currentMediaItemIndex != prepared.position) prepared.jump(player.currentMediaItemIndex)
        }
        extendWithSimilar()
        startedAt = System.currentTimeMillis()
        scrobbled = false
        listening = queue?.current?.song?.let { ListeningSession(queueOwner ?: "on-device", it.id, startedAt = startedAt) }
        if (lyricsSongId != player.currentMediaItem?.mediaId) {
            lyricsJob?.cancel()
            lyricsSongId = null
            lyrics = null
        }
        // Таймер «в конце трека»: дослушали — и тишина, следующий трек уже не играем.
        if (sleepAtTrackEnd) {
            sleepAtTrackEnd = false
            player.pause()
            notice = tr("Таймер сна: музыка остановлена")
        }
        saveQueue(soon = true)
        prepareOffline()
    }

    private fun updatePlayback() {
        val player = controller ?: return
        val prepared = queue
        val songs = prepared?.items?.map { it.song } ?: (0 until player.mediaItemCount).map { index ->
            val item = player.getMediaItemAt(index)
            val meta = item.mediaMetadata
            Song(
                item.mediaId, meta.title?.toString().orEmpty(), meta.artist?.toString().orEmpty(),
                meta.albumTitle?.toString().orEmpty(), meta.extras?.getString("coverId"),
                meta.extras?.getLong("durationMillis")?.takeIf { it > 0 }?.div(1000.0),
            )
        }
        val index = player.currentMediaItemIndex
        val current = songs.getOrNull(index)
        current?.let { song ->
            if (webEntries[song.id]?.let { it.duration == null } == true && player.duration > 0)
                webTracks.recordDuration(song.id, player.duration)
        }
        playback = Playback(
            current = songs.getOrNull(index),
            playing = player.isPlaying,
            buffering = player.playbackState == Player.STATE_BUFFERING,
            position = player.currentPosition.coerceAtLeast(0),
            duration = player.duration.takeIf { it != C.TIME_UNSET && it > 0 }
                ?: ((songs.getOrNull(index)?.duration ?: 0.0) * 1000).toLong(),
            shuffle = prepared?.shuffle ?: false,
            repeat = prepared?.repeatMode ?: PlaybackQueue.Repeat.off,
            queue = songs,
            index = index,
            source = prepared?.items?.getOrNull(index)?.source,
        )
    }

    // MARK: - Отметки о прослушивании

    private fun checkScrobble() {
        if (scrobbled || demo || onDeviceOnly) return
        val song = playback.current ?: return
        val owner = queueOwner ?: return
        if (isLocalId(song.id)) return
        if (listening?.songId != song.id || listening?.account != owner) listening = ListeningSession(owner, song.id, startedAt = startedAt)
        RecapRecorder.startOf(accountHash(owner), song.id)?.let { time ->
            listening?.takeIf { !it.submitted && it.startedAt != time }?.let { listening = it.copy(startedAt = time); startedAt = time }
        }
        val mark = listening?.claim(owner, playback.duration / 1000.0, playback.position / 1000.0) ?: return
        if (!scrobbles.keep(mark)) { listening?.submitted = false; return }
        scrobbled = true
        saveQueue()
        viewModelScope.launch { flushScrobbles() }
    }

    private suspend fun flushScrobbles() {
        val api = client ?: return
        if (offline || flushingScrobbles) return
        flushingScrobbles = true
        try {
            for (play in scrobbles.all(api.credentials.account)) {
                if (client !== api) break
                try { api.scrobble(play.id, play.time) } catch (_: Exception) { break }
                scrobbles.remove(listOf(play))
            }
        } finally {
            flushingScrobbles = false
            if (client !== api) viewModelScope.launch { flushScrobbles() }
        }
    }

    private fun report(error: Exception) {
        if (error !is CancellationException) {
            // Сообщение ядра приходит по-русски и с подстановками: и то и другое разрешается здесь, на показе.
            this.error = if (error is MusicException) tr(error.message.orEmpty(), *error.values.toList().toTypedArray())
            else tr("Не удалось выполнить действие. Проверь подключение.")
        }
    }

    override fun onCleared() { durations.unregisterOnSharedPreferenceChangeListener(durationWatcher); MediaController.releaseFuture(controllerFuture); super.onCleared() }

    private data class LibraryResult(
        val albums: List<Album>,
        val favorites: List<Album>,
        val artists: List<Artist>,
        val playlists: List<Playlist>,
        val starred: List<Song>,
        val recentlyPlayed: Album?,
        val complete: Boolean,
    )
}
