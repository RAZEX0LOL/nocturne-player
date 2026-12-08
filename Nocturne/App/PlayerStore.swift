import AVFoundation
import MediaPlayer
import SwiftUI
import WidgetKit

@MainActor @Observable
final class PlayerStore {
    typealias RepeatMode = PlaybackQueue.Repeat
    static let shared = PlayerStore()

    private(set) var queue = PlaybackQueue()
    private(set) var deviceAlbumID: String?
    /// What the user asked for; stays true while the stream buffers or waits for the network.
    private(set) var isPlaying = false
    private(set) var isBuffering = false
    private(set) var elapsed: Double = 0
    private(set) var duration: Double = 0
    #if targetEnvironment(macCatalyst)
    // На Mac меняем громкость только приложения, не системную громкость macOS.
    var outputVolume: Double = 1 {
        didSet { applyReplayGain() }
    }
    var usesExternalPlayback: Bool { player.isExternalPlaybackActive }
    #endif
    private struct SoundEvent { let time: TimeInterval; let message: String }
    @ObservationIgnored private var nextSoundSample: TimeInterval = 0
    @ObservationIgnored private var recentSoundEvents: [SoundEvent] = []
    private(set) var soundReport: String? = UserDefaults.standard.string(forKey: "player.lastSoundReport")

    private final class StreamMeasurement: NSObject {
        let song: Song
        let account: String
        init(song: Song, account: String) { self.song = song; self.account = account }
    }
    @ObservationIgnored private let measurements = NSMapTable<AVPlayerItem, StreamMeasurement>.weakToStrongObjects()

    var error: String?
    /// Short confirmation shown as a toast ("Добавлено в очередь").
    var notice: String?
    /// Pause at this moment, or when the current track ends (`sleepAtTrackEnd`).
    private(set) var sleepDeadline: Date?
    private(set) var sleepAtTrackEnd = false
    /// A newer queue saved by another device (a computer, another phone): offered, never swapped in silently.
    private(set) var remoteQueue: PlayQueue?
    /// Текущая скорость — для подписи на кнопке.
    private(set) var speedValue: Float = PlaybackSettings.speed
    let network = NetworkMonitor.shared

    var current: Song? { queue.current?.song }
    var playbackVolume: Float { player.volume }

    func sourcePlaylist(in library: LibraryStore) -> MusicPlaylist? {
        guard let track = queue.current?.playlistTrack else { return nil }
        if let songs = library.songs(in: track.playlistID), track.row(in: songs) == nil { return nil }
        return library.visiblePlaylists.first { $0.id == track.playlistID }
    }
    /// Internet radio: a live stream without duration, seeking or scrobbling.
    var isLive: Bool { current.map { directStreams[$0.id] != nil } ?? false }
    var shuffle: Bool {
        get { queue.shuffle }
        set { queue.setShuffle(newValue); queueDidChange() }
    }
    var repeatMode: RepeatMode {
        get { queue.repeatMode }
        set { queue.repeatMode = newValue; queueDidChange() }
    }

    @ObservationIgnored private var player = AVQueuePlayer()
    @ObservationIgnored private var client: NavidromeClient?
    @ObservationIgnored private var currentItem: AVPlayerItem?
    @ObservationIgnored private var preparingItem: AVPlayerItem?
    @ObservationIgnored private var preparationTask: Task<Void, Never>?
    @ObservationIgnored private var nextPreparationTask: Task<Void, Never>?
    @ObservationIgnored private var playbackGeneration = UUID()
    /// Preloaded item for the next queue position, so tracks change without a gap.
    @ObservationIgnored private var nextItem: (item: AVPlayerItem, position: Int)?
    @ObservationIgnored private var retryCount = 0
    /// The same failure arrives via KVO, a notification and the queue change; handle it once.
    @ObservationIgnored private weak var handledFailure: AVPlayerItem?
    @ObservationIgnored private var waitingForNetwork = false
    @ObservationIgnored private var resumeAfterInterruption = false
    @ObservationIgnored private var lastSaved = Date.distantPast
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var itemObservations: [ObjectIdentifier: NSKeyValueObservation] = [:]
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var notifications: [NSObjectProtocol] = []
    @ObservationIgnored private var remoteTargets: [(MPRemoteCommand, Any)] = []
    @ObservationIgnored private var artworkTask: Task<Void, Never>?
    @ObservationIgnored private var artwork: MPMediaItemArtwork?
    @ObservationIgnored private var colorArtworkKey: String?
    /// Offline copy lookup, provided by `DownloadStore`; local files are preferred over streaming.
    @ObservationIgnored var localFile: ((String) -> URL?)?
    /// Songs that stream from an external URL (radio stations), keyed by song id.
    @ObservationIgnored private var directStreams: [String: URL] = [:]
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var serverSyncTask: Task<Void, Never>?
    @ObservationIgnored private var lastServerSync = Date.distantPast
    @ObservationIgnored private var lastRemoteCheck = Date.distantPast
    @ObservationIgnored private var remoteClient: NavidromeClient?
    @ObservationIgnored private var serverQueueTouched = false
    // Сравниваем только серверные отметки времени. Часы телефона могут опережать сервер.
    @ObservationIgnored private var acknowledgedQueue: String {
        get { UserDefaults.standard.string(forKey: "queue.acknowledgement.\(client?.credentials.account ?? Self.onDeviceAccount)") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "queue.acknowledgement.\(client?.credentials.account ?? Self.onDeviceAccount)") }
    }
    /// Queue entry already submitted as a play, so a track is scrobbled at most once per play.
    @ObservationIgnored private var listening: ListeningSession?
    @ObservationIgnored private var listeningEntry: PlaybackQueue.Entry.ID?
    @ObservationIgnored private var flushingScrobbles = false

    private static let snapshotURL = URL.applicationSupportDirectory.appendingPathComponent("queue.json")

    init() {
        configurePlayer()
        let center = NotificationCenter.default
        #if !targetEnvironment(macCatalyst)
        // macOS has no AVAudioSession: routing, interruptions and activation are handled by the system.
        notifications.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            MainActor.assumeIsolated { self?.interruption(began: type == AVAudioSession.InterruptionType.began.rawValue, options: options) }
        })
        notifications.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated {
                self?.recordSound("route reason=\(reason ?? 0)")
                if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { self?.pause() }
            }
        })
        notifications.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.mediaServicesReset() }
        })
        #endif
        notifications.append(center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            guard let item = note.object as? AVPlayerItem else { return }
            let id = ObjectIdentifier(item)
            MainActor.assumeIsolated { self?.itemFailed(id) }
        })
        notifications.append(center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            guard let item = note.object as? AVPlayerItem else { return }
            MainActor.assumeIsolated { self?.confirmedEnd(of: item) }
        })
        network.onReconnect = { [weak self] in self?.networkRestored() }
        bindRemoteCommands()
    }

    // MARK: - Public API

    /// Without a server (offline or on-device mode) only local and downloaded tracks can play.
    private var offlineOnly: Bool { client == nil || LibraryStore.shared.isOffline }
    func isPlayable(_ song: Song) -> Bool {
        if LocalLibrary.shared.tracks[song.id]?.web != nil { return network.isOnline || localFile?(song.id) != nil }
        if LibraryStore.shared.isDemo, DemoLibrary.audioAsset(for: song.id) != nil { return true }
        return !offlineOnly || localFile?(song.id) != nil || directStreams[song.id] != nil
    }

    func play(_ songs: [Song], at index: Int = 0, shuffle: Bool? = nil, client: NavidromeClient?, playlistID: String? = nil, deviceAlbumID: String? = nil) {
        guard songs.indices.contains(index) else { return }
        self.client = LibraryStore.shared.isDemo ? nil : (client ?? self.client)
        var list = songs, start = index
        if offlineOnly {
            // Keep only what is on the phone; the tapped track must be one of them.
            let playable = songs.enumerated().filter { isPlayable($0.element) }
            guard let selected = playable.firstIndex(where: { $0.offset == index }) else {
                if client == nil && LibraryStore.shared.isDemo { error = MusicError.demo.localizedDescription }
                else { show(String(localized: "Трек не скачан — недоступен без сети")) }
                return
            }
            list = playable.map(\.element); start = selected
        }
        let repeatMode = queue.repeatMode
        self.deviceAlbumID = deviceAlbumID
        queue = PlaybackQueue(songs: list, startAt: start, shuffle: shuffle ?? queue.shuffle, playlistID: playlistID)
        queue.repeatMode = repeatMode
        startCurrent(at: 0, autoplay: true)
    }

    func playRadio(_ station: RadioStation, client: NavidromeClient?) {
        guard let url = URL(string: station.streamUrl), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            error = String(localized: "У станции некорректный адрес потока."); return
        }
        let song = Song(id: "radio-\(station.id)", title: station.name, artist: String(localized: "Интернет-радио"))
        directStreams[song.id] = url
        play([song], shuffle: false, client: client)
    }

    func playNext(_ songs: [Song], client: NavidromeClient?) {
        guard current != nil else { play(songs, client: client); return }
        queue.insertNext(songs)
        queueDidChange()
        show(songs.count == 1 ? String(localized: "Сыграет следующим") : String(localized: "Сыграют следующими: \(songs.count)"))
    }

    func addToQueue(_ songs: [Song], client: NavidromeClient?, playWhenEmpty: Bool = true) {
        guard !songs.isEmpty else { return }
        if current == nil {
            if playWhenEmpty { play(songs, client: client); return }
            self.client = client
            elapsed = 0
            duration = songs[0].duration ?? 0
        }
        queue.append(songs)
        queueDidChange()
        show(songs.count == 1 ? String(localized: "Добавлено в очередь") : String(localized: "Добавлено в очередь: \(songs.count)"))
    }

    func show(_ message: String) {
        notice = message
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { notice = nil }
        }
    }

    /// `minutes == nil` cancels; `0` means "at the end of this track".
    func setSleepTimer(minutes: Int?) {
        sleepTask?.cancel()
        sleepDeadline = nil
        sleepAtTrackEnd = minutes == 0
        guard let minutes, minutes > 0 else { return }
        let deadline = Date().addingTimeInterval(Double(minutes) * 60)
        sleepDeadline = deadline
        // Последние полминуты музыка плавно затихает — тишина не будит резким обрывом.
        let fade = min(30, Double(minutes) * 60)
        sleepTask = Task {
            try? await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow - fade)))
            guard !Task.isCancelled else { return }
            let start = player.volume
            let steps = Int(fade * 10)
            for step in 1...max(steps, 1) {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { player.volume = start; return }
                // Кривая равной мощности: громкость падает плавно, без ступеньки в конце.
                player.volume = start * Float(cos(Double(step) / Double(max(steps, 1)) * .pi / 2))
            }
            sleepDeadline = nil
            pause()
            player.volume = start
            applyReplayGain()
        }
    }

    func remove(_ id: PlaybackQueue.Entry.ID) { queue.remove(id: id); queueDidChange() }

    func undoRemoval(previous: PlaybackQueue, expected: PlaybackQueue) {
        guard queue == expected else { return }
        queue = previous
        queueDidChange()
    }

    func moveUpcoming(from source: IndexSet, to destination: Int) {
        queue.moveUpcoming(fromOffsets: source, toOffset: destination)
        queueDidChange()
    }

    func select(_ id: PlaybackQueue.Entry.ID) {
        guard let position = queue.items.firstIndex(where: { $0.id == id }) else { return }
        queue.jump(to: position)
        startCurrent(at: 0, autoplay: true)
    }

    func updateSong(id: String, _ change: (inout Song) -> Void) {
        queue.updateSong(id: id, change)
        save(force: true)
    }

    func toggle() { isPlaying ? pause() : resume() }

    func pause() {
        recordSound("pause")
        let capturePosition = isPlaying && player.timeControlStatus == .playing && currentItem != nil && player.currentItem === currentItem && !isLive
        if isPlaying { serverQueueTouched = true }
        StatsStore.shared.observe(nil, session: nil)
        isPlaying = false; isBuffering = false
        resumeAfterInterruption = false
        player.pause()
        if capturePosition { elapsed = playbackPosition }
        updateNowPlaying()
        publishWidget()
        save(force: true)
    }

    func resume() {
        guard current != nil else { return }
        recordSound("resume")
        serverQueueTouched = true
        let finished = duration > 0 && elapsed >= duration - 0.5
        guard player.status != .failed, let currentItem, currentItem.status != .failed, player.currentItem === currentItem else {
            startCurrent(at: finished ? 0 : elapsed, autoplay: true, reason: finished ? .selection : .resume)
            return
        }
        if finished { listening = nil; listeningEntry = nil; ensureListening(); seek(0) }
        isPlaying = true
        activateAndPlay()
        updateNowPlaying()
        publishWidget()
    }

    func seek(_ seconds: Double) {
        guard seconds.isFinite else { return }
        serverQueueTouched = true
        if let item = currentItem ?? preparingItem { measurements.removeObject(forKey: item) }
        let value = min(max(0, seconds), max(duration, 0))
        elapsed = value
        if currentItem != nil { player.seek(to: CMTime(seconds: value, preferredTimescale: 600)) }
        updateNowPlaying()
        save(force: true)
    }

    func advance() {
        guard let position = queue.nextPosition(automatic: false) else { pause(); seek(duration); return }
        if player.status != .failed, let next = nextItem, next.position == position, player.items().contains(next.item) {
            isPlaying = true
            player.advanceToNextItem()
            activateAndPlay()
            syncCurrentItem()
        } else {
            queue.jump(to: position)
            startCurrent(at: 0, autoplay: true)
        }
    }

    func previous() {
        guard elapsed <= 3, let position = queue.previousPosition() else { seek(0); return }
        queue.jump(to: position)
        startCurrent(at: 0, autoplay: true)
    }

    #if DEBUG
    /// Fills the queue without a server, for layout checks (`--demo-player`).
    func preview(_ songs: [Song]) {
        queue = PlaybackQueue(songs: songs, startAt: 0, shuffle: false)
        duration = current?.duration ?? 0
    }
    #endif

    func cycleRepeat() { repeatMode = repeatMode == .off ? .all : repeatMode == .all ? .one : .off }

    func stop() {
        deviceAlbumID = nil
        serverSyncTask?.cancel()
        serverQueueTouched = false
        StatsStore.shared.observe(nil, session: nil)
        setSleepTimer(minutes: nil)
        isPlaying = false; isBuffering = false
        playbackGeneration = UUID()
        preparationTask?.cancel(); nextPreparationTask?.cancel(); preparingItem = nil
        player.pause(); player.removeAllItems()
        artworkTask?.cancel()
        currentItem = nil; nextItem = nil; itemObservations = [:]
        listening = nil; listeningEntry = nil
        queue = PlaybackQueue(); elapsed = 0; duration = 0; client = nil; artwork = nil
        colorArtworkKey = nil
        Appearance.shared.coverColor = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        publishWidget()
        #if !targetEnvironment(macCatalyst)
        Self.sessionQueue.async { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        #endif
        try? FileManager.default.removeItem(at: Self.snapshotURL)
    }

    /// The server the library is connected to. Without it every server track counted as "not
    /// downloaded" until something played — on a fresh install no track could be started from a list.
    func use(_ client: NavidromeClient?) {
        guard self.client?.credentials.account != client?.credentials.account else {
            self.client = client
            return
        }
        StatsStore.shared.observe(nil, session: nil)
        serverSyncTask?.cancel()
        serverQueueTouched = false
        remoteQueue = nil; remoteClient = nil; lastRemoteCheck = .distantPast
        listening = nil; listeningEntry = nil
        self.client = client
        flushPendingScrobbles()
    }

    /// Brings back the last queue (paused) if it belongs to the same account.
    func restore(client: NavidromeClient) {
        guard current == nil, let data = try? Data(contentsOf: Self.snapshotURL),
              let snapshot = try? JSONDecoder().decode(QueueSnapshot.self, from: data),
              snapshot.account == client.credentials.account || snapshot.account == Self.onDeviceAccount,
              !snapshot.queue.items.contains(where: { DemoLibrary.audioAsset(for: $0.song.id) != nil }),
              let restored = snapshot.queue.current,
              !restored.song.id.hasPrefix("radio-") else { return }
        self.client = client
        queue = snapshot.queue
        deviceAlbumID = snapshot.deviceAlbumID
        listening = snapshot.listening
        listening?.recover(pending: pendingScrobbles)
        listeningEntry = queue.current?.id
        if let listening, listening.submitted, let song = queue.current?.song {
            StatsStore.shared.count(song, session: listening)
        }
        duration = current?.duration ?? 0
        elapsed = snapshot.resumePosition
        persistSnapshot()
    }

    /// Snapshot owner when playing without a server.
    static let onDeviceAccount = "on-device"

    /// Restores the last queue in on-device mode (no server).
    func restoreOnDevice() {
        guard current == nil, let data = try? Data(contentsOf: Self.snapshotURL),
              let snapshot = try? JSONDecoder().decode(QueueSnapshot.self, from: data),
              snapshot.account == Self.onDeviceAccount,
              !snapshot.queue.items.contains(where: { DemoLibrary.audioAsset(for: $0.song.id) != nil }),
              snapshot.queue.current != nil else { return }
        queue = snapshot.queue
        deviceAlbumID = snapshot.deviceAlbumID
        listening = snapshot.listening
        listening?.recover(pending: pendingScrobbles)
        listeningEntry = queue.current?.id
        if let listening, listening.submitted, let song = queue.current?.song {
            StatsStore.shared.count(song, session: listening)
        }
        duration = current?.duration ?? 0
        elapsed = snapshot.resumePosition
        persistSnapshot()
    }

    func save(force: Bool = false) {
        if force { observeListeningTime(flush: true) }
        guard !LibraryStore.shared.isDemo, !queue.isEmpty, force || Date().timeIntervalSince(lastSaved) > 10 else { return }
        lastSaved = Date()
        syncToServer(soon: force)
        persistSnapshot()
    }

    private func persistSnapshot() {
        // Демо — временная витрина: она не должна заменять личную очередь или попасть на сервер.
        guard !LibraryStore.shared.isDemo else { return }
        let account = client?.credentials.account ?? Self.onDeviceAccount
        let snapshot = QueueSnapshot(account: account, queue: queue, elapsed: elapsed, listening: listening, deviceAlbumID: deviceAlbumID)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? FileManager.default.createDirectory(at: Self.snapshotURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.snapshotURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    // MARK: - Queue on the server

    /// Saves the queue on the server: shortly after a pause, seek or queue change, otherwise every 30 s while
    /// playing. Only server songs go there — files on this phone and radio mean nothing to other devices.
    private func syncToServer(soon: Bool) {
        guard serverQueueTouched, remoteQueue == nil, let client, network.isOnline, soon || Date().timeIntervalSince(lastServerSync) > 30 else { return }
        let entries = queue.items.filter { entry in
            let id = entry.song.id
            return !LocalLibrary.isLocal(id) && !id.hasPrefix("radio-") && !id.hasPrefix("radio:") && directStreams[id] == nil
        }
        let songs = entries.map(\.song)
        guard !songs.isEmpty else { return }
        guard let selected = entries.firstIndex(where: { $0.id == queue.current?.id }) else { return }
        let current = songs[selected].id
        let position = elapsed
        lastServerSync = Date()
        serverSyncTask?.cancel()
        serverSyncTask = Task {
            if soon { try? await Task.sleep(for: .seconds(1.5)) }
            guard !Task.isCancelled else { return }
            do {
                try await client.savePlayQueue(songIDs: songs.map(\.id), current: current, position: position, index: selected)
            } catch { Log.player.notice("Queue not saved on the server: \(error.localizedDescription, privacy: .public)") }
        }
    }

    /// Asks the server whether another device saved a newer queue; if so, `remoteQueue` offers it.
    /// The client comes from the library: on a fresh start the player has none until something plays.
    func checkRemoteQueue(client: NavidromeClient?) async {
        guard let client, Date().timeIntervalSince(lastRemoteCheck) > 15 else { return }
        lastRemoteCheck = Date()
        guard let remote = try? await client.playQueue(), self.client?.credentials.account == client.credentials.account, remote.changedBy != NavidromeClient.queueWriter,
              let changed = remote.changedAt else { return }
        let token = remote.acknowledgement
        let previousTime = acknowledgedQueue.components(separatedBy: "|").first.flatMap(Double.init) ?? 0
        guard changed.timeIntervalSince1970 >= previousTime, token != acknowledgedQueue else { return }
        // Already at the same spot — nothing to offer.
        if queue.items.map(\.song.id) == remote.entry?.map(\.id), queue.position == remote.selectedIndex,
           abs(elapsed - remote.positionSeconds) < 1 { return }
        serverSyncTask?.cancel()
        remoteClient = client
        remoteQueue = remote
    }

    func acceptRemoteQueue() {
        guard let remote = remoteQueue, let client = client ?? remoteClient else { return }
        remoteQueue = nil
        acknowledgedQueue = remote.acknowledgement
        let entries = (remote.entry ?? []).enumerated().filter { isPlayable($0.element) }
        guard let index = entries.firstIndex(where: { $0.offset == remote.selectedIndex }) else { return }
        let songs = entries.map(\.element)
        play(songs, at: index, shuffle: false, client: client)
        if remote.current != nil || remote.currentIndex != nil { seek(remote.positionSeconds) }
    }

    func dismissRemoteQueue() {
        if let remoteQueue { acknowledgedQueue = remoteQueue.acknowledgement }
        remoteQueue = nil
    }

    private(set) var repairingSongID: String?
    var informationSong: Song?

    func repair(_ song: Song) {
        guard repairingSongID == nil, let client = LibraryStore.shared.client, !LocalLibrary.isLocal(song.id) else { return }
        let account = client.credentials.account
        let generation = playbackGeneration
        repairingSongID = song.id
        Task {
            defer { repairingSongID = nil }
            do {
                try await DownloadStore.shared.repair(song)
                guard LibraryStore.shared.client?.credentials.account == account else { return }
                // Смена трека во время загрузки не должна возвращать человека назад.
                if current?.id == song.id, playbackGeneration == generation {
                    startCurrent(at: 0, autoplay: isPlaying)
                }
                show(String(localized: "Загрузка обновлена"))
            } catch is CancellationError {} catch {
                Log.player.error("Repair failed: \(Log.describe(error), privacy: .public)")
                self.error = String(localized: "Не удалось обновить загрузку. Старая копия сохранена.")
            }
        }
    }

    func playbackSource(for song: Song) -> String {
        if LocalLibrary.shared.tracks[song.id]?.web != nil {
            return localFile?(song.id) == nil ? String(localized: "По ссылке") : String(localized: "Скачанная копия")
        }
        if LocalLibrary.isLocal(song.id) { return String(localized: "Локальный файл") }
        if current?.id == song.id, let url = (currentItem?.asset as? AVURLAsset)?.url {
            return url.isFileURL ? String(localized: "Скачанная копия") : String(localized: "Сервер")
        }
        return DownloadStore.shared.isDownloaded(song) ? String(localized: "Скачанная копия") : String(localized: "Сервер")
    }

    var waveformFile: URL? {
        guard let song = current, !isLive else { return nil }
        if LibraryStore.shared.isDemo, let asset = DemoLibrary.audioAsset(for: song.id) {
            return Self.demoFile(asset)
        }
        guard let url = localFile?(song.id), url.isFileURL else { return nil }
        return url
    }

    // MARK: - Items

    private enum StartReason { case selection, resume, retry, reconfigure }

    private var playbackPosition: Double {
        guard !isLive else { return 0 }
        guard let time = currentItem?.currentTime().seconds, time.isFinite, time >= 0 else { return elapsed }
        return time
    }

    private func recordSound(_ event: String) {
        let now = ProcessInfo.processInfo.systemUptime
        recentSoundEvents.removeAll { now - $0.time > 30 }
        if recentSoundEvents.count >= 96 { recentSoundEvents.removeFirst() }
        let output = PlaybackOutputInfo(self)
        let effects = AudioEffects.shared
        let systemVolume = output.systemVolume.map { String($0) } ?? "unknown"
        let details = "queue=\(queue.position) pos=\(Int(elapsed)) playing=\(isPlaying) route=\(output.kinds) volume=\(output.playerVolume) systemVolume=\(systemVolume) eq=\(effects.settings.enabled) fade=\(effects.fadeSeconds)"
        recentSoundEvents.append(SoundEvent(time: now, message: event + " " + details))
    }

    func reportMissingSound() {
        recordSound("user-reported-silence")
        let now = ProcessInfo.processInfo.systemUptime
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let report = (["Nocturne Player Apple " + version] + recentSoundEvents.map {
            String(format: "%+.1fs ", $0.time - now) + $0.message
        }).joined(separator: "\n")
        soundReport = report
        UserDefaults.standard.set(report, forKey: "player.lastSoundReport")
        restoreAudioOutput()
        show(String(localized: "Отчёт сохранён. Его можно скопировать в меню плеера."))
    }

    func restoreAudioOutput() {
        syncCurrentItem()
        guard current != nil else { return }
        let position = playbackPosition
        let autoplay = isPlaying
        replacePlayer()
        #if !targetEnvironment(macCatalyst)
        if autoplay {
            // Старая сессия освобождается до повторной активации, не меняя выбранный выход.
            Self.sessionQueue.async { try? AVAudioSession.sharedInstance().setActive(false) }
        }
        #endif
        startCurrent(at: position, autoplay: autoplay, reason: .reconfigure)
    }

    func refreshAudioEffects() {
        recordSound("effects-changed")
        syncCurrentItem()
        guard preparingItem != nil || currentItem != nil else { return }
        if isLive { prepareNext(); return }
        startCurrent(at: playbackPosition, autoplay: isPlaying, reason: .reconfigure)
    }

    private func startCurrent(at time: Double, autoplay: Bool, reason: StartReason = .selection) {
        guard let song = current, let item = makeItem(for: song) else { return }
        recordSound("start-\(reason)")
        if time > 0 { measurements.removeObject(forKey: item) }
        StatsStore.shared.observe(nil, session: nil)
        if player.status == .failed { replacePlayer() }
        Log.player.notice("Start \(song.id, privacy: .public) at \(time, privacy: .public)s, retry \(reason == .retry, privacy: .public)")
        if reason != .retry { retryCount = 0 }
        waitingForNetwork = false
        playbackGeneration = UUID()
        preparationTask?.cancel(); nextPreparationTask?.cancel()
        currentItem = nil; nextItem = nil; preparingItem = item
        player.pause(); player.removeAllItems()
        itemObservations = [:]
        elapsed = time
        duration = song.duration ?? 0
        isPlaying = autoplay
        isBuffering = autoplay
        if autoplay || reason == .selection { serverQueueTouched = true }
        if reason == .selection {
            listening = nil; listeningEntry = nil
        }
        if reason == .selection || reason == .resume { artwork = nil; loadArtwork(for: song); reportNowPlaying() }
        let needsEffects = directStreams[song.id] == nil
        preparationTask = Task { [weak self] in
            if needsEffects { await AudioEffects.shared.attach(to: item) }
            guard !Task.isCancelled, let self, self.preparingItem === item else { return }
            self.preparingItem = nil
            self.currentItem = item
            self.observe(item)
            self.player.insert(item, after: nil)
            // Во время подготовки пользователь мог передвинуть ползунок или нажать паузу.
            if self.elapsed > 0 { item.seek(to: CMTime(seconds: self.elapsed, preferredTimescale: 600), completionHandler: nil) }
            if self.isPlaying { self.activateAndPlay() }
            self.prepareNext()
        }
        DownloadStore.shared.prepare(Array(queue.upcoming).map(\.song), currentID: current?.id)
        updateNowPlaying()
        save(force: true)
    }

    private func makeItem(for song: Song) -> AVPlayerItem? {
        if let direct = directStreams[song.id] { return AVPlayerItem(url: direct) }
        let item: AVPlayerItem
        if LibraryStore.shared.isDemo, let asset = DemoLibrary.audioAsset(for: song.id) {
            do { item = AVPlayerItem(url: try demoAudioURL(asset: asset)) }
            catch { self.error = error.localizedDescription; return nil }
        } else if let local = localFile?(song.id) { item = AVPlayerItem(url: local) } else {
            guard let url = streamURL(for: song) else { return nil }
            item = AVPlayerItem(url: url)
            if let client, !LocalLibrary.isLocal(song.id),
               URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains(URLQueryItem(name: "format", value: "raw")) == true {
                measurements.setObject(StreamMeasurement(song: song, account: client.credentials.account), forKey: item)
            }
        }
        // На скорости 1,5× голос не должен становиться «мультяшным».
        item.audioTimePitchAlgorithm = .timeDomain
        return item
    }

    private func confirmedEnd(of item: AVPlayerItem) {
        guard let measured = measurements.object(forKey: item), item.status == .readyToPlay, item.error == nil else { return }
        measurements.removeObject(forKey: item)
        // currentTime продолжает двигаться, пока главный поток доставляет уведомление;
        // на загруженном устройстве позиция в этот момент уже бывает длиннее самого файла.
        DownloadStore.shared.recordStreamEnd(item.duration.seconds, song: measured.song, account: measured.account)
    }

    /// Фонограммы входят в Assets.car: AVPlayer нужен файловый URL, поэтому распаковываем атомарно.
    /// Система может очистить кэш — следующий запуск трека заново извлечёт его без сети.
    private static func demoFile(_ asset: String) -> URL {
        URL.cachesDirectory.appendingPathComponent("demo-audio-v1", isDirectory: true)
            .appendingPathComponent(asset).appendingPathExtension("m4a")
    }

    private func demoAudioURL(asset: String) throws -> URL {
        let url = Self.demoFile(asset)
        if FileManager.default.fileExists(atPath: url.path) { return url }
        guard let data = NSDataAsset(name: asset)?.data else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return url
    }

    private func streamURL(for song: Song) -> URL? {
        if LocalLibrary.isLocal(song.id) { return LocalLibrary.shared.tracks[song.id]?.web?.url }
        guard let client else { return nil }
        let quality = PlaybackSettings.quality(expensive: network.isExpensive)
        let parameters = quality.streamParameters.merging(["id": song.id]) { $1 }
        return try? client.url("stream", parameters: parameters)
    }

    /// Keeps exactly one preloaded item after the current one, matching the queue's next position.
    private func prepareNext() {
        nextPreparationTask?.cancel()
        if let next = nextItem {
            player.remove(next.item)
            itemObservations[ObjectIdentifier(next.item)] = nil
            nextItem = nil
        }
        if queue.nextPosition(automatic: true) == nil { extendWithSimilar() }
        guard let currentItem, player.items().contains(currentItem),
              let position = queue.nextPosition(automatic: true) else { return }
        let entry = queue.items[position]
        guard let item = makeItem(for: entry.song) else { return }
        let needsEffects = directStreams[entry.song.id] == nil
        nextPreparationTask = Task { [weak self] in
            if needsEffects { await AudioEffects.shared.attach(to: item) }
            guard !Task.isCancelled, let self, self.currentItem === currentItem,
                  self.queue.nextPosition(automatic: true) == position,
                  self.queue.items.indices.contains(position), self.queue.items[position].id == entry.id,
                  self.player.items().contains(currentItem), self.player.canInsert(item, after: currentItem) else { return }
            self.observe(item)
            self.player.insert(item, after: currentItem)
            self.nextItem = (item, position)
        }
    }

    // MARK: - Бесконечное воспроизведение и скорость

    @ObservationIgnored private var extending = false

    /// Дописывает в очередь похожие на последний трек, которых в ней ещё не было (до 20).
    private func extendWithSimilar() {
        guard PlaybackSettings.endless, !extending, let client, network.isOnline, let seed = current,
              !seed.id.hasPrefix(LocalLibrary.idPrefix), directStreams[seed.id] == nil, repeatMode == .off else { return }
        extending = true
        Task { [weak self] in
            defer { self?.extending = false }
            guard let similar = try? await client.similarSongs(to: seed.id), let self else { return }
            let known = Set(self.queue.items.map(\.song.id))
            let fresh = Array(similar.filter { !known.contains($0.id) }.prefix(20))
            guard !fresh.isEmpty, self.current?.id == seed.id else { return }
            self.queue.append(fresh)
            self.prepareNext()
            self.save(force: true)
        }
    }

    /// Скорость для аудиокниг и длинных миксов: применяется сразу и ко всем следующим трекам.
    func setSpeed(_ speed: Float) {
        let value = min(max(speed, 0.5), 2)
        UserDefaults.standard.set(value, forKey: PlaybackSettings.speedKey)
        player.defaultRate = value
        if isPlaying { player.rate = value }
        speedValue = value
    }

    private func queueDidChange() {
        serverQueueTouched = true
        DownloadStore.shared.prepare(Array(queue.upcoming).map(\.song), currentID: current?.id)
        prepareNext()
        save(force: true)
    }

    /// Reconciles state with the item AVQueuePlayer is actually playing.
    private func syncCurrentItem() {
        let actual = player.currentItem
        if actual === currentItem { return }
        StatsStore.shared.observe(nil, session: nil)
        // AVQueuePlayer silently drops an item that failed to load; that's an error, not the end of the track.
        if let old = currentItem, old.status == .failed || old.error != nil {
            currentFailed()
            return
        }
        if let next = nextItem, actual === next.item {
            if let old = currentItem { itemObservations[ObjectIdentifier(old)] = nil }
            queue.jump(to: next.position)
            recordSound("next-item")
            currentItem = next.item
            nextItem = nil
            retryCount = 0
            elapsed = 0
            duration = current?.duration ?? 0
            if let song = current { artwork = nil; loadArtwork(for: song) }
            listening = nil; listeningEntry = nil
            reportNowPlaying()
            if sleepAtTrackEnd {
                sleepAtTrackEnd = false
                pause()
            }
            prepareNext()
            DownloadStore.shared.prepare(Array(queue.upcoming).map(\.song), currentID: current?.id)
            updateNowPlaying()
            save(force: true)
        } else if actual == nil, let previousItem = currentItem {
            let lastTime = previousItem.currentTime().seconds
            if lastTime.isFinite { elapsed = max(elapsed, lastTime) }
            let itemDuration = previousItem.duration.seconds
            if itemDuration.isFinite && itemDuration > 0 { duration = itemDuration }
            let reachedEnd = duration > 0 && elapsed >= duration - min(2, duration / 4)
            currentItem = nil
            // The preloaded item failed or was never created: move on without it.
            if isPlaying, let position = queue.nextPosition(automatic: true), nextItem == nil, reachedEnd || duration <= 0 {
                queue.jump(to: position)
                startCurrent(at: 0, autoplay: true)
            } else {
                sleepAtTrackEnd = false
                // Without an item AVQueuePlayer keeps rate 1 and reports "waiting"; stop it explicitly.
                player.pause()
                isPlaying = false
                isBuffering = false
                // Системный сброс тоже убирает item из очереди посреди трека.
                if reachedEnd { elapsed = duration }
                updateNowPlaying()
                save(force: true)
            }
        }
    }

    private func itemFailed(_ id: ObjectIdentifier) {
        if let next = nextItem, ObjectIdentifier(next.item) == id {
            player.remove(next.item)
            itemObservations[id] = nil
            nextItem = nil
            return
        }
        guard let currentItem, ObjectIdentifier(currentItem) == id else { return }
        currentFailed()
    }

    private func currentFailed() {
        guard let failedItem = currentItem, handledFailure !== failedItem else { return }
        handledFailure = failedItem
        recordSound("item-failed code=\((failedItem.error as NSError?)?.code ?? 0)")
        Log.player.error("Item failed: \(Log.describe(failedItem.error), privacy: .public), retry \(self.retryCount, privacy: .public), online \(self.network.isOnline, privacy: .public)")
        let position = elapsed
        // Don't let AVQueuePlayer run ahead to the preloaded track while we recover this one.
        player.pause()
        if !network.isOnline {
            waitingForNetwork = isPlaying
            isBuffering = isPlaying
            return
        }
        guard retryCount < 4 else {
            Log.player.error("Giving up after \(self.retryCount, privacy: .public) retries")
            pause()
            if let id = current?.id, LocalLibrary.shared.tracks[id]?.web != nil {
                error = String(localized: "Ссылка недоступна. Проверь сеть или открой исходную страницу.")
            } else {
                error = String(localized: "Не удалось воспроизвести трек. Проверь сеть, формат файла и транскодирование в Navidrome.")
            }
            return
        }
        retryCount += 1
        isBuffering = isPlaying
        let delay = Double(1 << (retryCount - 1))
        Task {
            try? await Task.sleep(for: .seconds(delay))
            guard self.currentItem === failedItem else { return }
            startCurrent(at: position, autoplay: isPlaying, reason: .retry)
        }
    }

    // Last.fm rules: a play counts after half the track or 4 minutes, and only for tracks longer than 30 s.
    private func submitScrobbleIfNeeded() {
        guard let entry = queue.current, !isLive else { return }
        let local = LocalLibrary.isLocal(entry.song.id)
        let account = client?.credentials.account ?? Self.onDeviceAccount
        ensureListening()
        var claimed = listening
        guard let play = claimed?.claim(account: account, duration: duration, position: elapsed) else { return }
        // Сначала надёжная очередь, затем снимок: авария между записями безопасна благодаря playId.
        if !local {
            guard client != nil, storePending(Scrobbles.keep(pendingScrobbles, play)) else { return }
        }
        listening = claimed
        if let claimed { StatsStore.shared.count(entry.song, session: claimed) }
        save(force: true)
        if !local { flushPendingScrobbles() }
    }

    private func ensureListening() {
        guard let entry = queue.current else { return }
        let account = client?.credentials.account ?? Self.onDeviceAccount
        if listening == nil || listeningEntry != entry.id || listening?.account != account {
            listening = ListeningSession(account: account, songId: entry.song.id)
            listeningEntry = entry.id
        }
    }

    private static let pendingURL = URL.applicationSupportDirectory.appendingPathComponent("pending-scrobbles.json")
    @ObservationIgnored private var pendingScrobbles: [ScrobblePlay] = PlayerStore.loadPending()

    @discardableResult private func storePending(_ plays: [ScrobblePlay]) -> Bool {
        do {
            try FileManager.default.createDirectory(at: Self.pendingURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(plays).write(to: Self.pendingURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            pendingScrobbles = plays
            return true
        } catch { return false }
    }

    /// Старый формат отметок (`songID` и дата) читается тоже: очередь, собранная прошлой версией,
    /// не должна пропадать вместе с обновлением.
    private struct LegacyScrobble: Decodable { var songID: String; var date: Date }

    private static func loadPending() -> [ScrobblePlay] {
        guard let data = try? Data(contentsOf: pendingURL) else { return [] }
        if let plays = try? JSONDecoder().decode([ScrobblePlay].self, from: data) { return plays }
        let legacy = (try? JSONDecoder().decode([LegacyScrobble].self, from: data)) ?? []
        return legacy.map { ScrobblePlay(id: $0.songID, time: $0.date.timeIntervalSince1970) }
    }

    /// Sends plays collected offline with their original time, oldest first; the rest keep waiting.
    func flushPendingScrobbles() {
        guard let client, !offlineOnly, !flushingScrobbles else { return }
        let batch = Scrobbles.ordered(pendingScrobbles.filter { $0.account == client.credentials.account })
        guard !batch.isEmpty else { return }
        flushingScrobbles = true
        Task {
            defer {
                flushingScrobbles = false
                if self.client?.credentials.account != client.credentials.account { flushPendingScrobbles() }
            }
            for play in batch {
                guard self.client?.credentials.account == client.credentials.account else { break }
                do {
                    try await client.scrobble(songID: play.id, submission: true, time: Date(timeIntervalSince1970: play.time / 1000))
                    guard storePending(Scrobbles.remaining(pendingScrobbles, sent: [play])) else { break }
                } catch { break }
            }
        }
    }

    private func reportNowPlaying() {
        ensureListening()
        applyReplayGain()
        publishWidget(resetCover: true)
        guard let client, let id = current?.id, !isLive, !LocalLibrary.isLocal(id), !offlineOnly else { return }
        ensureListening()
        Task { try? await client.scrobble(songID: id, submission: false) }
    }

    /// Per-track volume from ReplayGain tags; radio and untagged tracks play at full volume.
    func applyReplayGain() {
        let saved = UserDefaults.standard.string(forKey: PlaybackSettings.replayGainKey).flatMap(ReplayGainMode.init) ?? .off
        let mode = saved.resolved(songs: queue.items.map(\.song), index: queue.position, shuffled: queue.shuffle)
        let gain = current.map { mode.volume(for: $0) } ?? 1
        #if targetEnvironment(macCatalyst)
        // ReplayGain и ползунок должны перемножаться, иначе смена трека сбрасывает громкость.
        player.volume = gain * Float(min(1, max(0, outputVolume)))
        #else
        player.volume = gain
        #endif
    }

    /// Mirrors the current track into the App Group so the widget can show it.
    private func publishWidget(cover: UIImage? = nil, resetCover: Bool = false) {
        if let song = current {
            NowPlayingSnapshot(title: song.title, artist: song.artist ?? "", album: song.album ?? "", isPlaying: isPlaying).save()
            if let url = NowPlayingSnapshot.coverURL {
                if resetCover { try? FileManager.default.removeItem(at: url) }
                if let data = cover?.jpegData(compressionQuality: 0.8) { try? data.write(to: url, options: .atomic) }
            }
        } else {
            NowPlayingSnapshot.clear()
        }
        WidgetCenter.shared.reloadTimelines(ofKind: NowPlayingSnapshot.widgetKind)
    }

    private func networkRestored() {
        flushPendingScrobbles()
        guard waitingForNetwork, current != nil else { return }
        Log.player.notice("Network restored, resuming at \(self.elapsed, privacy: .public)s")
        startCurrent(at: elapsed, autoplay: true, reason: .retry)
    }

    private func tick(_ seconds: Double) {
        guard currentItem != nil, player.currentItem === currentItem else { return }
        // Запоздалый тик не должен менять позицию, уже сохранённую при паузе или перемотке.
        if isPlaying, player.timeControlStatus == .playing, seconds.isFinite {
            elapsed = max(0, seconds)
        }
        let now = ProcessInfo.processInfo.systemUptime
        if isPlaying, now >= nextSoundSample {
            nextSoundSample = now + 5
            recordSound("playback")
        }
        if let itemDuration = currentItem?.duration.seconds, itemDuration.isFinite, itemDuration > 0 {
            duration = itemDuration
            if let url = (currentItem?.asset as? AVURLAsset)?.url, url.isFileURL, let song = current,
               !LocalLibrary.isLocal(song.id), !isLive {
                DownloadStore.shared.recordDuration(itemDuration, songID: song.id, url: url)
            }
        }
        submitScrobbleIfNeeded()
        observeListeningTime()
        save()
    }

    private func observeListeningTime(flush: Bool = false) {
        let playing = !LibraryStore.shared.isDemo && !isLive && isPlaying && player.timeControlStatus == .playing
            && currentItem != nil && currentItem === player.currentItem && listeningEntry == queue.current?.id
        StatsStore.shared.observe(playing ? current : nil, session: playing ? listening : nil, flush: flush)
    }

    private func statusChanged(_ status: AVPlayer.TimeControlStatus) {
        observeListeningTime()
        let buffering = (preparingItem != nil && isPlaying) || (status == .waitingToPlayAtSpecifiedRate && player.currentItem != nil) || waitingForNetwork
        guard buffering != isBuffering else { return }
        isBuffering = buffering
        recordSound(buffering ? "buffering" : "buffer-ready")
        updateNowPlaying()
    }

    private func interruption(began: Bool, options: UInt) {
        recordSound(began ? "interruption-began" : "interruption-ended")
        if began {
            let wasPlaying = isPlaying
            pause()
            resumeAfterInterruption = wasPlaying
            return
        }
        #if !targetEnvironment(macCatalyst)
        if resumeAfterInterruption, AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) { resume() }
        #endif
    }

    /// Audio session calls can block for hundreds of milliseconds (calls, Bluetooth, AirPlay routing),
    /// so they run on a private serial queue; playback starts on the main actor once the session is active.
    private static let sessionQueue = DispatchQueue(label: "app.nocturne.audio-session", qos: .userInitiated)

    private func activateAndPlay() {
        #if targetEnvironment(macCatalyst)
        if isPlaying { player.play() }
        #else
        let generation = playbackGeneration
        let item = player.currentItem.map(ObjectIdentifier.init)
        Self.sessionQueue.async { [weak self] in
            var failure: String?
            do {
                let session = AVAudioSession.sharedInstance()
                if session.category != .playback || session.mode != .default || session.routeSharingPolicy != .longFormAudio {
                    try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
                }
                try session.setActive(true)
            } catch { failure = Log.describe(error) }
            let result = failure
            Task { @MainActor in
                guard let self, self.playbackGeneration == generation,
                      self.player.currentItem.map(ObjectIdentifier.init) == item else { return }
                self.sessionActivated(failure: result)
            }
        }
        #endif
    }

    private func sessionActivated(failure: String?) {
        guard isPlaying else { return }
        guard let failure else {
            player.play()
            return
        }
        Log.player.error("Audio session: \(failure, privacy: .public)")
        pause()
        error = String(localized: "Не удалось запустить аудио. Попробуй ещё раз.")
    }

    // MARK: - Observation (callbacks arrive on arbitrary queues, so closures are built outside the actor)

    private func configurePlayer() {
        player.defaultRate = PlaybackSettings.speed
        let owner = ObjectIdentifier(player)
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, ObjectIdentifier(self.player) == owner else { return }
                self.tick(time.seconds)
            }
        }
        observations = Self.observePlayer(player, store: self)
    }

    private func replacePlayer() {
        playbackGeneration = UUID()
        preparationTask?.cancel()
        nextPreparationTask?.cancel()
        observations.removeAll()
        itemObservations.removeAll()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        player.pause()
        player.removeAllItems()
        currentItem = nil; preparingItem = nil; nextItem = nil
        player = AVQueuePlayer()
        configurePlayer()
        applyReplayGain()
    }

    private func mediaServicesReset() {
        recordSound("media-services-reset")
        Log.player.notice("Media services reset; rebuilding player")
        waitingForNetwork = false
        replacePlayer()
        // После сброса системного звука возвращаем позицию, а возобновление оставляем пользователю.
        pause()
    }

    private func observe(_ item: AVPlayerItem) {
        itemObservations[ObjectIdentifier(item)] = Self.observeStatus(of: item, store: self)
    }

    private nonisolated static func observeStatus(of item: AVPlayerItem, store: PlayerStore) -> NSKeyValueObservation {
        item.observe(\.status, options: [.new]) { [weak store] item, _ in
            guard item.status == .failed else { return }
            let id = ObjectIdentifier(item)
            Task { @MainActor in store?.itemFailed(id) }
        }
    }

    private nonisolated static func observePlayer(_ player: AVQueuePlayer, store: PlayerStore) -> [NSKeyValueObservation] {
        let owner = ObjectIdentifier(player)
        return [
            player.observe(\.timeControlStatus, options: [.new]) { [weak store] player, _ in
                let status = player.timeControlStatus
                Task { @MainActor in
                    guard let store, ObjectIdentifier(store.player) == owner else { return }
                    store.statusChanged(status)
                }
            },
            player.observe(\.currentItem, options: [.new]) { [weak store] _, _ in
                Task { @MainActor in store?.syncCurrentItem() }
            }
        ]
    }

    // MARK: - System integration

    private func bindRemoteCommands() {
        let commands = MPRemoteCommandCenter.shared()
        bind(commands.playCommand) { $0.resume() }
        bind(commands.pauseCommand) { $0.pause() }
        bind(commands.togglePlayPauseCommand) { $0.toggle() }
        bind(commands.nextTrackCommand) { $0.advance() }
        bind(commands.previousTrackCommand) { $0.previous() }
        let target = commands.changePlaybackPositionCommand.addTarget { @Sendable [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            Task { @MainActor in self?.seek(position) }
            return .success
        }
        remoteTargets.append((commands.changePlaybackPositionCommand, target))
    }

    private func bind(_ command: MPRemoteCommand, action: @escaping @MainActor (PlayerStore) -> Void) {
        let target = command.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in if let self { action(self) } }
            return .success
        }
        remoteTargets.append((command, target))
    }

    private func updateNowPlaying() {
        guard let current else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: current.title, MPMediaItemPropertyArtist: current.artist ?? "",
            MPMediaItemPropertyAlbumTitle: current.album ?? "", MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying && !isBuffering ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func loadArtwork(for song: Song) {
        artworkTask?.cancel()
        let albumArt = song.coverArt
        let demoAsset = LibraryStore.shared.isDemo ? DemoLibrary.coverAsset(albumArt) : nil
        let account = demoAsset != nil ? "demo" : (client?.credentials.account ?? "local")
        let key = albumArt.map { ArtworkCache.key(account: LocalLibrary.isLocal($0) ? "local" : account, id: $0, bucket: 640) }
        // Между треками одного альбома оттенок остаётся, при смене обложки старый цвет сразу уходит.
        if key != colorArtworkKey {
            colorArtworkKey = key
            Appearance.shared.coverColor = nil
        }
        guard let id = albumArt else { return }
        let client = client
        artworkTask = Task {
            let image: UIImage?
            if let demoAsset { image = UIImage(named: demoAsset) }
            else if LocalLibrary.isLocal(id) { image = await ArtworkCache.shared.localImage(id: id, bucket: 640) }
            else if let client { image = await ArtworkCache.shared.image(id: id, bucket: 640, client: client) }
            else { image = nil }
            guard !Task.isCancelled, self.current?.id == song.id else { return }
            guard let image else { Appearance.shared.coverColor = nil; return }
            artwork = Self.makeArtwork(image)
            Appearance.shared.coverColor = CoverPalette.vibrantColor(of: image)
            updateNowPlaying()
            publishWidget(cover: image)
        }
    }

    // MediaPlayer calls the handler on its own queue; the closure must not inherit @MainActor.
    private nonisolated static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}
