import CryptoKit
import SwiftUI
import Security

@MainActor @Observable
final class LibraryStore {
    static let shared = LibraryStore()
    var client: NavidromeClient?
    var albums: [Album] = []
    var favorites: [Album] = []
    var artists: [Artist] = []
    var playlists: [MusicPlaylist] = []
    var starredSongs: [Song] = []
    var recentlyPlayed: [Album] = []
    private(set) var newestSongs: [Song] = []
    private(set) var newTracksUpdated: Date?
    private(set) var newTracksFailed = false
    @ObservationIgnored private var newTracksTask: Task<Void, Never>?
    var frequent: [Album] = []
    var discover: [Album] = []
    enum StartMode: String { case welcome, device, server, demo }
    private static let startModeKey = "library.startMode"
    private(set) var startMode = StartMode.welcome
    var isDemo: Bool { startMode == .demo }
    var isLoading = false
    var error: String?
    private(set) var lastLibraryRefresh: Date?
    private(set) var lastRefreshFailed = false
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    private var generation = UUID()
    var isConnected: Bool { client != nil }
    /// Server can't be reached although credentials exist (no network, server down).
    private(set) var serverUnreachable = false
    var isOffline: Bool { client != nil && (!NetworkMonitor.shared.isOnline || serverUnreachable) }
    var onDeviceOnly: Bool { startMode == .device }
    /// Track lists of albums opened before, so they can be browsed offline.
    private(set) var albumSongs: [String: [Song]] = [:]
    private(set) var albumChecked: [String: Date] = [:]
    private(set) var playlistSongs: [String: [Song]] = [:]
    private(set) var pinnedPlaylists: Set<String> = []
    private var playlistRequests: [String: UUID] = [:]
    /// All saved servers (`user@server`), for the switcher in settings.
    private(set) var accounts: [String] = []

    init() {
        CredentialVault.migrate()
        accounts = CredentialVault.accounts
        let defaults = UserDefaults.standard
        let savedMode = defaults.string(forKey: Self.startModeKey).flatMap(StartMode.init(rawValue:))
        if savedMode == .demo { useDemo(remember: false) }
        else if let savedMode, savedMode != .server { startMode = savedMode }
        else if let credentials = CredentialVault.load() {
            client = NavidromeClient(credentials: credentials)
            remember(.server)
            loadCache()
        } else if savedMode == .server || !accounts.isEmpty {
            // Связка ключей может быть временно недоступна до разблокировки.
            startMode = .device
        } else if defaults.object(forKey: "library.onDeviceOnly") != nil {
            // Старая версия сохраняла false при открытии демо и при подключении сервера.
            if !defaults.bool(forKey: "library.onDeviceOnly") && defaults.object(forKey: "servers.accounts") == nil { useDemo() }
            else { remember(.device) }
        } else if !LocalLibrary.shared.tracks.isEmpty {
            remember(.device)
        }
        NetworkMonitor.shared.onChange.append { [weak self] in
            guard let self, NetworkMonitor.shared.isOnline, self.serverUnreachable else { return }
            Task { await self.refresh() }
        }
        if ProcessInfo.processInfo.arguments.contains("--demo") { useDemo(remember: false) }
        #if DEBUG
        // Test hook: `--connect <server> <user> <password>` (simulator keyboards may not type URLs reliably).
        let arguments = ProcessInfo.processInfo.arguments
        if let flag = arguments.firstIndex(of: "--connect"), arguments.count > flag + 3,
           let credentials = try? Credentials(server: arguments[flag + 1], username: arguments[flag + 2], password: arguments[flag + 3]) {
            clearSections(); startMode = .server
            client = NavidromeClient(credentials: credentials)
            if !accounts.contains(credentials.account) { accounts.append(credentials.account) }
            loadCache()
        }
        #endif
    }

    private func remember(_ mode: StartMode) {
        startMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: Self.startModeKey)
    }

    func connect(server: String, username: String, password: String) async throws {
        let credentials = try Credentials(server: server, username: username, password: password)
        let candidate = NavidromeClient(credentials: credentials)
        _ = try await candidate.request("ping")
        try CredentialVault.save(credentials)
        accounts = CredentialVault.accounts
        if client?.credentials.account != credentials.account { PlayerStore.shared.stop() }
        generation = UUID()
        client = candidate
        PlayerStore.shared.use(candidate)
        DownloadStore.shared.use(candidate)
        remember(.server)
        clearSections()
        loadCache()
        await refresh()
    }

    /// Library of files stored on the iPhone only; no server needed.
    func useOnDevice() {
        generation = UUID()
        client = nil
        remember(.device)
        clearSections(); error = nil; isLoading = false
    }

    func useDemo(remember selection: Bool = true) {
        generation = UUID()
        client = nil
        if selection { remember(.demo) } else { startMode = .demo }
        clearSections()
        albums = DemoLibrary.albums
        favorites = Array(DemoLibrary.albums.suffix(2))
        recentlyPlayed = Array(DemoLibrary.albums.prefix(3)); frequent = []; discover = DemoLibrary.albums.shuffled()
        starredSongs = DemoLibrary.songs(for: DemoLibrary.albums[0]).prefix(2).map { var song = $0; song.starred = "demo"; return song }
        artists = DemoLibrary.albums.map { Artist(id: $0.id, name: $0.artist ?? "", albumCount: 1, coverArt: $0.coverArt) }
        playlists = []
        isLoading = false
        error = nil
    }

    /// Forgets the current server; switches to another saved one if there is any.
    func disconnect() throws {
        guard let account = client?.credentials.account else { return }
        let next = CredentialVault.delete(account)
        accounts = CredentialVault.accounts
        if let next, let credentials = CredentialVault.load(next) { activate(credentials) }
        else { useOnDevice() }
    }

    func switchTo(_ account: String) async {
        guard account != client?.credentials.account, let credentials = CredentialVault.load(account) else { return }
        PlayerStore.shared.stop()
        CredentialVault.setActive(account)
        activate(credentials)
        await refresh()
    }

    private func activate(_ credentials: Credentials) {
        generation = UUID()
        client = NavidromeClient(credentials: credentials)
        remember(.server)
        clearSections()
        isLoading = false; error = nil
        loadCache()
    }

    func refresh(forceNewTracks: Bool = false) async {
        guard let client, !isDemo else { return }
        let requestGeneration = generation
        if let refreshTask {
            await refreshTask.value
            guard generation == requestGeneration, forceNewTracks else { return }
            // Запрос мог начаться до возвращения сервера в сеть, пока пользователь нажимал «Обновить».
            if lastRefreshFailed { await refresh(forceNewTracks: true) }
            else { refreshNewTracks(force: true) }
            return
        }
        isLoading = true
        error = nil
        let task = Task {
            await refresh(client: client, generation: requestGeneration)
            guard generation == requestGeneration else { return }
            refreshTask = nil
            isLoading = false
            refreshNewTracks(force: forceNewTracks)
        }
        refreshTask = task
        await task.value
    }

    private func refresh(client: NavidromeClient, generation requestGeneration: UUID) async {
        do {
            async let newest = client.albums()
            async let starred = try? client.starred()
            async let people = try? client.request("getArtists")
            async let lists = try? client.request("getPlaylists")
            // Personal sections are optional: an older server without play stats shouldn't break the home screen.
            async let played = try? client.albums(type: "recent", size: 12)
            async let often = try? client.albums(type: "frequent", size: 12)
            async let random = try? client.albums(type: "random", size: 12)
            let result = try await (newest, starred, people, lists)
            let personal = await (played, often, random)
            guard generation == requestGeneration else { return }
            let showsNewestSongs = result.0.count == 1 && Appearance.shared.visibleHome.contains(.recentlyAdded)
            var nextSongs = newestSongs
            var tracksUpdated = true
            if showsNewestSongs, let album = result.0.first {
                do {
                    let songs = try await client.songs(albumID: album.id)
                    nextSongs = Array(songs.filter { $0.created != nil }
                        .sorted { ($0.created ?? "") > ($1.created ?? "") }.prefix(50))
                } catch {
                    // Список альбомов мог прийти, хотя новые треки сервер не отдал.
                    tracksUpdated = false
                }
            }
            guard generation == requestGeneration, !Task.isCancelled else { return }
            albums = result.0
            if showsNewestSongs {
                newestSongs = nextSongs
                newTracksFailed = !tracksUpdated
                if tracksUpdated { newTracksUpdated = .now }
            }
            if tracksUpdated { lastLibraryRefresh = .now }
            lastRefreshFailed = !tracksUpdated
            if let starred = result.1 { favorites = starred.album ?? []; starredSongs = starred.song ?? [] }
            if let people = result.2 { artists = people.artists?.index?.flatMap { $0.artist ?? [] } ?? [] }
            if let lists = result.3?.playlists { updatePlaylists(lists.playlist ?? []) }
            recentlyPlayed = personal.0 ?? recentlyPlayed; frequent = personal.1 ?? frequent; discover = personal.2 ?? discover
            serverResponded()
            saveCache()
            await refreshPinnedPlaylists()
        } catch {
            guard generation == requestGeneration, !Task.isCancelled else { return }
            lastRefreshFailed = true
            Log.library.error("Refresh failed: \(Log.describe(error), privacy: .public)")
            // Network trouble: fall back to the cached library and downloads instead of an error screen.
            if error is URLError { serverUnreachable = true; return }
            if case MusicError.http(let status) = error, (500..<600).contains(status) { serverUnreachable = true; return }
            self.error = Self.message(error)
        }
    }

    private func refreshNewTracks(force: Bool) {
        guard let client, !isOffline, albums.count != 1, newTracksTask == nil,
              Appearance.shared.visibleHome.contains(.recentlyAdded),
              force || newTracksUpdated.map({ Date().timeIntervalSince($0) > 900 }) != false else { return }
        let owner = generation
        newTracksTask = Task {
            defer { if generation == owner { newTracksTask = nil } }
            do {
                let latest = try await client.newestTracks()
                guard generation == owner, !Task.isCancelled, albums.count != 1 else { return }
                newestSongs = latest
                newTracksUpdated = Date()
                newTracksFailed = false
                saveCache()
            } catch {
                if generation == owner, !Task.isCancelled { newTracksFailed = true }
            }
        }
    }

    private func serverResponded() {
        guard serverUnreachable else { return }
        serverUnreachable = false
        PlayerStore.shared.flushPendingScrobbles()
    }

    // MARK: - Offline cache

    private struct Cache: Codable {
        var albums, favorites, recentlyPlayed, frequent, discover: [Album]
        var artists: [Artist]
        var playlists: [MusicPlaylist]
        var starredSongs: [Song]
        var albumSongs: [String: [Song]]
        var albumChecked: [String: Date]?
        var playlistSongs: [String: [Song]]?
        var pinnedPlaylists: Set<String>?
        var lastLibraryRefresh: Date?
        var newTracksUpdated: Date?
        var newestSongs: [Song]?
    }

    private var cacheURL: URL? {
        guard let account = client?.credentials.account else { return nil }
        let name = SHA256.hash(data: Data(account.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return URL.applicationSupportDirectory.appendingPathComponent("library-cache-\(name).json")
    }

    private func loadCache() {
        guard let cacheURL, let data = try? Data(contentsOf: cacheURL), let cache = try? JSONDecoder().decode(Cache.self, from: data) else { return }
        albums = cache.albums; favorites = cache.favorites; recentlyPlayed = cache.recentlyPlayed
        frequent = cache.frequent; discover = cache.discover; artists = cache.artists
        playlists = cache.playlists; starredSongs = cache.starredSongs; albumSongs = cache.albumSongs
        albumChecked = cache.albumChecked ?? [:]
        playlistSongs = cache.playlistSongs ?? [:]
        pinnedPlaylists = cache.pinnedPlaylists ?? []
        lastLibraryRefresh = cache.lastLibraryRefresh
        newestSongs = cache.newestSongs ?? []
        newTracksUpdated = cache.newTracksUpdated
    }

    private func saveCache() {
        guard let cacheURL else { return }
        let cache = Cache(albums: albums, favorites: favorites, recentlyPlayed: recentlyPlayed, frequent: frequent, discover: discover,
                          artists: artists, playlists: playlists, starredSongs: starredSongs, albumSongs: albumSongs,
                          albumChecked: albumChecked, playlistSongs: playlistSongs, pinnedPlaylists: pinnedPlaylists,
                          lastLibraryRefresh: lastLibraryRefresh, newTracksUpdated: newTracksUpdated, newestSongs: newestSongs)
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(cache).write(to: cacheURL, options: .atomic)
    }

    /// Remembers an album's tracks for offline browsing (bounded to the most recent 300 albums).
    func cacheSongs(_ songs: [Song], albumID: String) {
        serverResponded()
        albumSongs[albumID] = songs
        albumChecked[albumID] = Date()
        if albumSongs.count > 300, let drop = albumSongs.keys.filter({ $0 != albumID }).min(by: { (albumChecked[$0] ?? .distantPast) < (albumChecked[$1] ?? .distantPast) }) {
            albumSongs[drop] = nil; albumChecked[drop] = nil
        }
        saveCache()
    }

    var pinnedSongIDs: Set<String> {
        Set(pinnedPlaylists.flatMap { (playlistSongs[$0] ?? []).map(\.id) })
    }

    func clearPlaylistPins() {
        pinnedPlaylists.removeAll()
        saveCache()
    }

    private func cancelUnneededTransfers() {
        guard let client else { return }
        DownloadStore.shared.use(client)
        DownloadStore.shared.cancelOrphanedPlaylistTransfers(keeping: pinnedSongIDs, account: client.credentials.account)
    }

    func setPlaylistPinned(_ id: String, pinned: Bool) {
        guard let client, let songs = playlistSongs[id] else { return }
        if pinned {
            pinnedPlaylists.insert(id)
            DownloadStore.shared.use(client)
            DownloadStore.shared.download(songs, forPlaylist: true)
        } else {
            // Ручные загрузки и файлы из других подборок остаются в «Загрузках».
            pinnedPlaylists.remove(id)
            cancelUnneededTransfers()
        }
        saveCache()
    }

    func fetchPlaylist(_ id: String) async throws {
        guard let client else { throw MusicError.offline }
        let generation = self.generation, request = UUID()
        playlistRequests[id] = request
        defer { if playlistRequests[id] == request { playlistRequests[id] = nil } }
        guard let detail = try await client.request("getPlaylist", parameters: ["id": id]).playlist else { throw MusicError.invalidResponse }
        guard self.generation == generation, playlistRequests[id] == request else { throw CancellationError() }
        serverResponded()
        let songs = detail.entry ?? []
        playlistSongs[id] = songs
        if playlistSongs.count > pinnedPlaylists.count + 100,
           let drop = playlistSongs.keys.first(where: { $0 != id && !pinnedPlaylists.contains($0) }) { playlistSongs[drop] = nil }
        saveCache()
        if pinnedPlaylists.contains(id) {
            DownloadStore.shared.use(client)
            let downloads = DownloadStore.shared
            let missing = songs.filter { song in
                guard let item = downloads.items[song.id] else { return true }
                return item.automatic == true
            }
            cancelUnneededTransfers()
            if !missing.isEmpty { downloads.download(missing, forPlaylist: true) }
        }
    }

    func refreshPinnedPlaylists() async {
        let generation = self.generation
        for id in pinnedPlaylists.sorted() {
            guard self.generation == generation, !Task.isCancelled else { return }
            if playlistRequests[id] == nil { try? await fetchPlaylist(id) }
        }
    }

    private func clearSections() {
        refreshTask?.cancel(); refreshTask = nil
        newTracksTask?.cancel(); newTracksTask = nil; newTracksUpdated = nil; newTracksFailed = false
        lastLibraryRefresh = nil; lastRefreshFailed = false; serverUnreachable = false
        albums = []; favorites = []; artists = []; playlists = []
        starredSongs = []; newestSongs = []; recentlyPlayed = []; frequent = []; discover = []; albumSongs = [:]
        albumChecked = [:]; playlistSongs = [:]; pinnedPlaylists = []; playlistRequests = [:]
    }

    /// Stars or unstars a song and keeps the favourites list in sync.
    func setStarred(_ song: Song, _ starred: Bool) async throws {
        if LocalLibrary.isLocal(song.id) { try LocalLibrary.shared.setFavorite(song.id, enabled: starred); return }
        if !(isDemo && song.id.hasPrefix("demo-")) {
            guard let client else { throw MusicError.demo }
            let owner = generation
            _ = try await client.request(starred ? "star" : "unstar", parameters: ["id": song.id])
            guard generation == owner else { throw CancellationError() }
        }
        starredSongs.removeAll { $0.id == song.id }
        if starred { var copy = song; copy.starred = "local"; starredSongs.insert(copy, at: 0) }
        if !isDemo { saveCache() }
    }

    var visiblePlaylists: [MusicPlaylist] { isDemo ? playlists : LocalLibrary.shared.playlists + playlists }
    var visibleStars: [Song] { isDemo ? starredSongs : LocalLibrary.shared.favorites + starredSongs }
    func songs(in playlistID: String) -> [Song]? { LocalLibrary.shared.playlistSongs(playlistID) ?? playlistSongs[playlistID] }

    func canStar(_ song: Song) -> Bool {
        if LocalLibrary.isLocal(song.id) { return !isDemo && LocalLibrary.shared.tracks[song.id] != nil }
        if isDemo { return song.id.hasPrefix("demo-") }
        return isConnected && !isOffline && !LocalLibrary.isLocal(song.id) && !song.id.hasPrefix("radio-") && !song.id.hasPrefix("radio:")
    }

    func isStarred(_ song: Song) -> Bool { visibleStars.contains { $0.id == song.id } }

    func reloadPlaylists() async {
        guard let client else { return }
        let generation = self.generation
        if let response = try? await client.request("getPlaylists"), self.generation == generation, let lists = response.playlists {
            updatePlaylists(lists.playlist ?? [])
            saveCache()
        }
    }

    private func updatePlaylists(_ lists: [MusicPlaylist]) {
        playlists = lists
        let ids = Set(lists.map(\.id))
        let hasDeletedPins = !pinnedPlaylists.isSubset(of: ids)
        pinnedPlaylists.formIntersection(ids)
        if hasDeletedPins { cancelUnneededTransfers() }
        playlistSongs = playlistSongs.filter { ids.contains($0.key) }
        playlistRequests = playlistRequests.filter { ids.contains($0.key) }
    }

    func createPlaylist(name: String, songs: [Song]) async throws {
        if !isDemo && (songs.isEmpty ? (client == nil || isOffline) : songs.allSatisfy({ LocalLibrary.isLocal($0.id) })) {
            try LocalLibrary.shared.createPlaylist(name, songs: songs)
            return
        }
        guard let client else { throw MusicError.demo }
        try await client.createPlaylist(name: name, songIDs: songs.map(\.id))
        await reloadPlaylists()
    }

    func add(_ songs: [Song], to playlist: MusicPlaylist) async throws {
        if LocalLibrary.shared.isPlaylist(playlist.id) { try LocalLibrary.shared.append(songs, to: playlist.id); return }
        guard !songs.contains(where: { LocalLibrary.isLocal($0.id) }) else { throw MusicError.offline }
        guard let client else { throw MusicError.demo }
        let generation = self.generation
        let prior = playlistSongs[playlist.id]
        try await client.addToPlaylist(id: playlist.id, songIDs: songs.map(\.id))
        guard self.generation == generation else { return }
        if pinnedPlaylists.contains(playlist.id) {
            // updatePlaylist уже подтвердил добавление. Показываем его и ставим файлы в очередь,
            // даже если соединение оборвётся до следующего полного чтения списка.
            if let prior, playlistSongs[playlist.id] == prior {
                playlistRequests[playlist.id] = nil
                playlistSongs[playlist.id] = prior + songs
                saveCache()
            }
            DownloadStore.shared.use(client)
            DownloadStore.shared.download(songs, forPlaylist: true)
            try? await fetchPlaylist(playlist.id)
        }
        if self.generation == generation { await reloadPlaylists() }
    }

    static func message(_ error: Error) -> String {
        if let known = error as? MusicError { return known.localizedDescription }
        if (error as? URLError)?.code == .notConnectedToInternet { return MusicError.offline.localizedDescription }
        if error is CancellationError { return String(localized: "Загрузка отменена.") }
        // Системные ошибки могут содержать URL с токеном — не показываем их пользователю.
        return String(localized: "Не удалось связаться с сервером. Проверь подключение и адрес Navidrome.")
    }
}

/// Keychain storage for several servers: one item per account key (`user@server`).
/// The list of accounts and the active one live in UserDefaults — no secrets there.
@MainActor enum CredentialVault {
    private static let service = "app.nocturne.navidrome"
    private static let accountsKey = "servers.accounts"
    private static let activeKey = "servers.active"

    static var accounts: [String] { UserDefaults.standard.stringArray(forKey: accountsKey) ?? [] }
    static var active: String? { UserDefaults.standard.string(forKey: activeKey) }

    /// Moves the single pre-multi-server item ("primary") into the new layout once.
    static func migrate() {
        guard accounts.isEmpty, let legacy = read("primary") else { return }
        try? save(legacy)
        remove("primary")
    }

    static func load(_ account: String? = nil) -> Credentials? {
        guard let account = account ?? active else { return nil }
        return read(account)
    }

    /// Stores the credentials and makes them active.
    static func save(_ credentials: Credentials) throws {
        let data = try JSONEncoder().encode(credentials)
        let query = itemQuery(credentials.account)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            guard SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil) == errSecSuccess else { throw MusicError.keychain }
        } else if status != errSecSuccess { throw MusicError.keychain }
        var list = accounts
        if !list.contains(credentials.account) { list.append(credentials.account) }
        UserDefaults.standard.set(list, forKey: accountsKey)
        setActive(credentials.account)
    }

    static func setActive(_ account: String?) { UserDefaults.standard.set(account, forKey: activeKey) }

    /// Removes one server; returns the account that should become active, if any.
    @discardableResult static func delete(_ account: String) -> String? {
        remove(account)
        let list = accounts.filter { $0 != account }
        UserDefaults.standard.set(list, forKey: accountsKey)
        if active == account { setActive(list.first) }
        return active
    }

    private static func itemQuery(_ account: String) -> [String: Any] {
        // kSecUseDataProtectionKeychain: on Mac Catalyst the default is the old file-based keychain,
        // which a sandboxed app cannot write to; this asks for the same keychain the app uses on iOS.
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
         kSecUseDataProtectionKeychain as String: true]
    }

    private static func read(_ account: String) -> Credentials? {
        var request = itemQuery(account)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Credentials.self, from: data)
    }

    private static func remove(_ account: String) { SecItemDelete(itemQuery(account) as CFDictionary) }
}
