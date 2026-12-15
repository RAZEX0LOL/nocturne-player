import AVFoundation
import CryptoKit
import UIKit

/// The device the app runs on, for texts like "На iPhone" / "На Mac" — the same build ships to phone, iPad and Mac.
@MainActor enum Device {   // UIDevice is main-actor isolated
    static var name: String {
        #if targetEnvironment(macCatalyst)
        "Mac"
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
    }
    static var icon: String {
        #if targetEnvironment(macCatalyst)
        "laptopcomputer"
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        #endif
    }
}

/// Music stored on the device itself. Files live in Documents/Music, so they are visible in the Files app
/// and in Finder; the index (tags, artwork) lives in Application Support. Song ids are "local:<hash of path>".
@MainActor @Observable
final class LocalLibrary {
    static let shared = LocalLibrary()
    nonisolated static let idPrefix = "local:"
    nonisolated static let audioExtensions: Set<String> = ["mp3", "m4a", "m4b", "aac", "alac", "flac", "wav", "aif", "aiff", "caf"]

    struct Track: Codable, Sendable {
        var path: String
        var song: Song
        var added: Date
        var size: Int
        var modified: Date?
        var web: WebSource?
        var albumTagChecked: Bool?

        var importFolder: String? {
            guard web == nil, path.contains("/") else { return nil }
            return ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
        }
    }

    struct WebSource: Codable, Sendable {
        enum Transfer: String, Codable { case downloading, failed, saved }
        var url: URL
        var original: String?
        var page: URL?
        var confirmed = false
        var transfer: Transfer?
        var attemptedAt: Date?
        var address: WebAudioAddress? { WebAudioAddress(original ?? url.absoluteString) }
    }
    private static let webFolder = URL.documentsDirectory.appendingPathComponent("Web Music", isDirectory: true)
    var webHistory: [Track] {
        tracks.values.filter { $0.web?.transfer != nil }
            .sorted { ($0.web?.attemptedAt ?? $0.added) > ($1.web?.attemptedAt ?? $1.added) }
    }

    private(set) var tracks: [String: Track] = [:]
    private(set) var isImporting = false

    /// Album order, then track number, then title.
    var songs: [Song] {
        // Папка сохраняет привычный порядок импорта, но не становится альбомом трека.
        let entries = tracks.values.filter { $0.web?.confirmed != false }
            .map { (song: $0.song, sortAlbum: $0.song.album ?? $0.importFolder ?? "") }
        return entries.sorted {
            let album = $0.sortAlbum.localizedStandardCompare($1.sortAlbum)
            if album != .orderedSame { return album == .orderedAscending }
            let lhs = $0.song.track ?? 0, rhs = $1.song.track ?? 0
            if lhs != rhs { return lhs < rhs }
            let title = $0.song.title.localizedStandardCompare($1.song.title)
            if title != .orderedSame { return title == .orderedAscending }
            // Две копии с одинаковыми тегами должны сохранять порядок и после перезапуска.
            return $0.song.id < $1.song.id
        }.map(\.song)
    }
    var recentlyAdded: [Song] { tracks.values.filter { $0.web?.confirmed != false }.sorted { $0.added > $1.added }.map(\.song) }
    var totalSize: Int { tracks.values.reduce(0) { $0 + $1.size } }

    nonisolated static let musicFolder = URL.documentsDirectory.appendingPathComponent("Music", isDirectory: true)
    nonisolated static let artworkFolder = URL.applicationSupportDirectory.appendingPathComponent("LocalArtwork", isDirectory: true)
    private static let indexURL = URL.applicationSupportDirectory.appendingPathComponent("local-library.json")

    private struct Collections: Codable {
        var favoriteIDs: [String] = []
        var playlists: [DevicePlaylist] = []
        // В индексах, сохранённых до появления пользовательских альбомов, этого поля нет.
        var albums: [DeviceAlbum]?
    }
    private var collections = Collections()
    private static let collectionsURL = URL.applicationSupportDirectory.appendingPathComponent("device-collections.json")
    var favorites: [Song] { collections.favoriteIDs.compactMap { tracks[$0]?.song } }
    private var activeAccount: String? { LibraryStore.shared.client?.credentials.account }
    private func playlistIndex(_ id: String) -> Int? { collections.playlists.accessibleIndex(id, account: activeAccount) }

    var playlists: [MusicPlaylist] {
        collections.playlists.filter { $0.belongs(to: activeAccount) }.map { item in
            let songs = item.songIDs.compactMap { resolve($0, in: item) }
            return MusicPlaylist(id: item.id, name: item.name, songCount: songs.count, coverArt: songs.first?.coverArt)
        }
    }
    func playlistSongs(_ id: String) -> [Song]? {
        playlistIndex(id).map { index in
            let item = collections.playlists[index]
            return item.songIDs.compactMap { resolve($0, in: item) }
        }
    }
    func isPlaylist(_ id: String) -> Bool { playlistIndex(id) != nil }
    func acceptsServerSongs(_ id: String) -> Bool {
        guard let account = LibraryStore.shared.client?.credentials.account else { return false }
        return collections.playlists.contains { $0.id == id && $0.serverAccount == account }
    }
    func canExportPlaylist(_ id: String) -> Bool {
        playlistIndex(id).map { collections.playlists[$0].songIDs.allSatisfy(Self.isLocal) } == true
    }

    private func resolve(_ id: String, in item: DevicePlaylist) -> Song? {
        if Self.isLocal(id) { return tracks[id]?.song }
        guard let owner = item.serverAccount, owner == LibraryStore.shared.client?.credentials.account else { return nil }
        return item.serverTracks?[id]
    }

    /// Серверный ID уникален только внутри аккаунта. Сами файлы остаются у исходного сервера.
    func saveYearPlaylist(year: Int, name: String, songs: [Song], account: String?) throws {
        let local = songs.filter { Self.isLocal($0.id) }
        let remote = songs.filter { !Self.isLocal($0.id) }
        guard account == activeAccount, !songs.isEmpty, local.allSatisfy({ tracks[$0.id] != nil }),
              remote.isEmpty || account != nil else { throw MusicError.offline }
        let ids = songs.map(\.id)
        let owner = account
        let source = owner.map { SHA256.hash(data: Data($0.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined() } ?? "device"
        let id = "device-playlist-year-\(year)-\(source)"
        let snapshots = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var changed = collections
        let item = DevicePlaylist(id: id, name: name, songIDs: ids, serverAccount: owner,
                                  serverTracks: snapshots.isEmpty ? nil : snapshots)
        if let index = playlistIndex(id) { changed.playlists[index] = item }
        else { changed.playlists.append(item) }
        try persist(changed)
    }

    var albums: [DeviceAlbum] { collections.albums ?? [] }

    func album(containing songID: String, preferredID: String?) -> DeviceAlbum? {
        if let preferredID, let album = albums.first(where: { $0.id == preferredID && $0.songIDs.contains(songID) }) { return album }
        return albums.first { $0.songIDs.contains(songID) }
    }

    func createAlbum(_ title: String, songIDs: [String]) throws {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !songIDs.isEmpty, Set(songIDs).count == songIDs.count,
              songIDs.allSatisfy({ id in tracks[id].map { $0.web?.confirmed != false } == true }) else {
            throw DeviceAlbum.InvalidSelection()
        }
        var changed = collections
        changed.albums = albums + [DeviceAlbum(id: UUID().uuidString, title: name, songIDs: songIDs)]
        try persist(changed)
    }

    func deleteAlbum(_ id: String) throws {
        var changed = collections
        changed.albums = albums.filter { $0.id != id }
        try persist(changed)
    }

    private func persist(_ changed: Collections) throws {
        try FileManager.default.createDirectory(at: Self.collectionsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(changed).write(to: Self.collectionsURL, options: .atomic)
        collections = changed
    }

    func setFavorite(_ id: String, enabled: Bool) throws {
        guard tracks[id] != nil else { throw MusicError.offline }
        var changed = collections
        changed.favoriteIDs.removeAll { $0 == id }
        if enabled { changed.favoriteIDs.insert(id, at: 0) }
        try persist(changed)
    }
    func createPlaylist(_ name: String, songs: [Song]) throws {
        guard songs.allSatisfy({ tracks[$0.id] != nil }) else { throw MusicError.offline }
        var changed = collections
        changed.playlists.append(DevicePlaylist(id: "device-playlist-" + UUID().uuidString, name: name, songIDs: songs.map(\.id)))
        try persist(changed)
    }
    func append(_ songs: [Song], to id: String) throws {
        guard let index = playlistIndex(id) else { throw MusicError.offline }
        let remote = songs.filter { !Self.isLocal($0.id) }
        guard songs.filter({ Self.isLocal($0.id) }).allSatisfy({ tracks[$0.id] != nil }),
              remote.isEmpty || acceptsServerSongs(id) else { throw MusicError.offline }
        var changed = collections
        changed.playlists[index].songIDs.append(contentsOf: songs.map(\.id))
        if !remote.isEmpty {
            var snapshots = changed.playlists[index].serverTracks ?? [:]
            for song in remote { snapshots[song.id] = song }
            changed.playlists[index].serverTracks = snapshots
        }
        try persist(changed)
    }
    func removeEntries(_ offsets: IndexSet, in id: String) throws {
        guard let index = playlistIndex(id) else { throw MusicError.offline }
        var changed = collections
        // Индексы в списке относятся только к файлам, которые сейчас имеются на устройстве.
        let item = changed.playlists[index]
        let visible = item.songIDs.indices.filter { resolve(item.songIDs[$0], in: item) != nil }
        for row in offsets.reversed() where visible.indices.contains(row) { changed.playlists[index].songIDs.remove(at: visible[row]) }
        try persist(changed)
    }
    func deletePlaylist(_ id: String) throws {
        guard let index = playlistIndex(id) else { throw MusicError.offline }
        var changed = collections
        changed.playlists.remove(at: index)
        try persist(changed)
    }

    private init() {
        if let data = try? Data(contentsOf: Self.collectionsURL), let saved = try? JSONDecoder().decode(Collections.self, from: data) { collections = saved }
        try? FileManager.default.createDirectory(at: Self.musicFolder, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: Self.artworkFolder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: Self.indexURL),
           let saved = try? JSONDecoder().decode([String: Track].self, from: data) { tracks = saved }
        for id in Array(tracks.keys) where tracks[id]?.web?.transfer == .downloading {
            tracks[id]?.web?.transfer = .failed
        }
    }

    nonisolated static func isLocal(_ id: String?) -> Bool { id?.hasPrefix(idPrefix) ?? false }

    func url(for songID: String) -> URL? {
        guard let track = tracks[songID], !track.path.isEmpty else { return nil }
        let file = (track.web == nil ? Self.musicFolder : Self.webFolder).appendingPathComponent(track.path)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    func webTrack(_ address: WebAudioAddress, title: String?, page: URL?) -> Track {
        if var track = tracks[address.id] {
            if let page { track.web?.page = page }
            return track
        }
        let song = Song(id: address.id, title: title?.nilIfBlank ?? address.url.deletingPathExtension().lastPathComponent.nilIfBlank ?? address.url.host ?? "Audio")
        return Track(path: "", song: song, added: Date(), size: 0, web: WebSource(url: address.url, original: address.original == address.url.absoluteString ? nil : address.original, page: page))
    }

    func writeWebTrack(_ track: Track) throws {
        var changed = tracks
        changed[track.song.id] = track
        try JSONEncoder().encode(changed).write(to: Self.indexURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        tracks = changed
    }

    func installWebCopy(_ file: URL, for id: String, metadata: Song) throws {
        guard var track = tracks[id], track.web?.transfer == .downloading else { throw CancellationError() }
        let name = String(id.dropFirst("local:web:".count)) + "/" + file.lastPathComponent
        let target = Self.webFolder.appendingPathComponent(name)
        let fm = FileManager.default
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: target.path) { _ = try fm.replaceItemAt(target, withItemAt: file) }
        else { try fm.moveItem(at: file, to: target) }
        track.path = name
        track.song = metadata
        track.size = (try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        track.song.size = Int64(track.size)
        track.web?.confirmed = true
        track.web?.transfer = .saved
        do { try writeWebTrack(track) }
        catch { try? fm.removeItem(at: target); throw error }
    }

    func removeWebCopy(_ id: String) throws {
        guard var track = tracks[id], track.web != nil, let file = url(for: id) else { return }
        try FileManager.default.removeItem(at: file)
        track.path = ""
        track.size = 0
        track.web?.transfer = nil
        try writeWebTrack(track)
    }

    nonisolated static func artworkURL(for id: String) -> URL {
        artworkFolder.appendingPathComponent(id.replacingOccurrences(of: idPrefix, with: "") + ".img")
    }

    struct ImportResult: Sendable {
        var added = 0
        var skipped = 0
        var failed = 0
        @MainActor var message: String {
            if skipped == 0 && failed == 0 {
                return added == 0 ? String(localized: "Новых треков не найдено") : String(localized: "Добавлено на \(Device.name): \(added)")
            }
            return String(localized: "Добавлено: \(added) · Уже есть: \(skipped) · Ошибки: \(failed)")
        }
    }

    private actor ImportWorker {
        func copy(_ urls: [URL]) -> ImportResult { LocalLibrary.copyIntoLibrary(urls) }

        func installPlaylist(_ url: URL) throws -> InstalledPlaylist {
            try LocalLibrary.installPlaylist(url)
        }
    }
    private let worker = ImportWorker()
    @ObservationIgnored private var importCount = 0
    @ObservationIgnored private var scanGeneration = 0

    @discardableResult
    func importItems(_ urls: [URL]) async -> ImportResult {
        importCount += 1
        isImporting = true
        defer { importCount -= 1; isImporting = importCount > 0 }
        let result = await worker.copy(urls)
        await scan()
        return result
    }

    func scan() async {
        scanGeneration += 1
        let generation = scanGeneration
        let files = await Task.detached(priority: .utility) { Self.audioFiles() }.value
        guard generation == scanGeneration, let files else { return }
        let local = tracks.filter { $0.value.web == nil }
        let previous = Dictionary(uniqueKeysWithValues: local.values.map { ($0.path, $0) })
        var updated = local.filter { files[$0.value.path] != nil }
        var changed = updated.count != local.count
        for (path, stamp) in files {
            let old = previous[path]
            if let old, old.size == stamp.size, old.modified == stamp.modified {
                // Старый индекс мог подставить имя папки. Только в этом случае один раз перечитываем тег.
                if old.albumTagChecked == true || old.song.album == nil || old.song.album != old.importFolder { continue }
            }
            var track = await Task.detached(priority: .utility) { await Self.readTrack(path: path) }.value
            guard generation == scanGeneration else { return }
            track.added = old?.added ?? track.added
            track.modified = stamp.modified
            updated[track.song.id] = track
            changed = true
        }
        if changed {
            for id in local.keys where updated[id] == nil { try? FileManager.default.removeItem(at: Self.artworkURL(for: id)) }
            tracks = updated.merging(tracks.filter { $0.value.web != nil }) { _, web in web }
            save()
        }
    }

    func remove(_ songs: [Song]) {
        scanGeneration += 1
        for song in songs {
            let file = url(for: song.id)
            guard let track = tracks.removeValue(forKey: song.id) else { continue }
            if let file {
                try? FileManager.default.removeItem(at: track.web == nil ? file : file.deletingLastPathComponent())
            }
            try? FileManager.default.removeItem(at: Self.artworkURL(for: song.id))
        }
        save()
    }

    private struct InstalledPlaylist: Sendable {
        let manifest: PlaylistArchive.Manifest
        let paths: [String]
        let createdFolder: URL?
    }

    private var importingPlaylist = false

    func importPlaylist(_ url: URL) async throws -> String {
        guard !importingPlaylist else { throw CocoaError(.fileLocking) }
        importingPlaylist = true
        importCount += 1
        isImporting = true
        defer { importingPlaylist = false; importCount -= 1; isImporting = importCount > 0 }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let installed = try await worker.installPlaylist(url)
        do {
            // Перечитываем только нужные файлы: обновление всей библиотеки может идти параллельно при открытии приложения.
            var entries: [Track] = []
            for path in installed.paths {
                if let existing = tracks[Self.songID(path)], existing.path == path { entries.append(existing) }
                else { entries.append(await Task.detached(priority: .utility) { await Self.readTrack(path: path) }.value) }
            }
            guard installed.paths.allSatisfy({ FileManager.default.fileExists(atPath: Self.musicFolder.appendingPathComponent($0).path) })
            else { throw PlaylistArchive.Failure.missing }
            let ids = installed.manifest.order.map { entries[$0].song.id }
            let name = installed.manifest.name
            var next = collections
            if !next.playlists.contains(where: { $0.serverAccount == nil && $0.name == name && $0.songIDs == ids }) {
                next.playlists.append(DevicePlaylist(id: "device-playlist-" + UUID().uuidString, name: name, songIDs: ids))
                try persist(next)
            }
            scanGeneration += 1
            for entry in entries { tracks[entry.song.id] = entry }
            save()
            // Если обычный импорт уже сканировал диск, его устаревший результат будет заменён полным индексом.
            Task { await scan() }
            return name
        } catch {
            if let folder = installed.createdFolder { try? FileManager.default.removeItem(at: folder) }
            await scan()
            throw error
        }
    }

    func exportPlaylist(_ id: String) async throws -> URL {
        guard let index = playlistIndex(id), canExportPlaylist(id) else { throw PlaylistArchive.Failure.missing }
        let playlist = collections.playlists[index]
        let root = Self.musicFolder.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        // Удалённые из медиатеки позиции уже скрыты в открытом плейлисте; сохраняем тот же видимый порядок.
        let visible = playlist.songIDs.compactMap { tracks[$0] }
        let urls = try visible.map { track in
            guard track.web == nil, let file = url(for: track.song.id),
                  file.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(root) else { throw PlaylistArchive.Failure.missing }
            return file
        }
        let name = playlist.name
        let job = Task.detached(priority: .userInitiated) {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let url = folder.appendingPathComponent(Self.exportName(name)).appendingPathExtension(PlaylistArchive.fileExtension)
            do { try PlaylistArchive.write(name: name, songs: urls, to: url); return url }
            catch { try? FileManager.default.removeItem(at: folder); throw error }
        }
        return try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
    }

    private nonisolated static func exportName(_ name: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:<>|?*\".").union(.controlCharacters)
        let clean = name.components(separatedBy: forbidden).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        var basename = ""
        for character in clean {
            if basename.utf8.count + String(character).utf8.count > 160 { break }
            basename.append(character)
        }
        return basename.isEmpty ? "Nocturne" : basename
    }

    private nonisolated static func installPlaylist(_ archive: URL) throws -> InstalledPlaylist {
        let fm = FileManager.default
        let stage = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let (manifest, unpacked) = try PlaylistArchive.unpack(archive, into: stage)
        defer { try? fm.removeItem(at: stage) }
        guard let catalog = audioFiles() else { throw CocoaError(.fileReadUnknown) }
        var matched: [String: String] = [:]
        let sizes = Set(manifest.files.map(\.size)), hashes = Set(manifest.files.map(\.sha256))
        for (path, stamp) in catalog.sorted(by: { $0.key < $1.key }) where sizes.contains(Int64(stamp.size)) {
            if let hash = try? PlaylistArchive.fingerprint(musicFolder.appendingPathComponent(path)).sha256,
               hashes.contains(hash), matched[hash] == nil { matched[hash] = path }
        }
        let scratch = musicFolder.appendingPathComponent(".playlist-" + UUID().uuidString)
        defer { try? fm.removeItem(at: scratch) }
        var directory = exportName(manifest.name), suffix = 1
        while fm.fileExists(atPath: musicFolder.appendingPathComponent(directory).path) {
            suffix += 1
            directory = exportName(manifest.name) + " " + String(suffix)
        }
        let final = musicFolder.appendingPathComponent(directory)
        var created = false
        var paths: [String] = []
        for (index, entry) in manifest.files.enumerated() {
            if let path = matched[entry.sha256] { paths.append(path); continue }
            if !created { try fm.createDirectory(at: scratch, withIntermediateDirectories: false); created = true }
            var destination = scratch.appendingPathComponent(entry.name), number = 1
            while fm.fileExists(atPath: destination.path) {
                number += 1
                let base = exportName((entry.name as NSString).deletingPathExtension)
                destination = scratch.appendingPathComponent(base + " " + String(number)).appendingPathExtension((entry.name as NSString).pathExtension)
            }
            try fm.moveItem(at: unpacked[index], to: destination)
            paths.append(directory + "/" + destination.lastPathComponent)
        }
        if created { try fm.moveItem(at: scratch, to: final) }
        return InstalledPlaylist(manifest: manifest, paths: paths, createdFolder: created ? final : nil)
    }

    private nonisolated static func songID(_ path: String) -> String {
        idPrefix + SHA256.hash(data: Data(path.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(tracks) else { return }
        try? data.write(to: Self.indexURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    // MARK: - File work (off the main actor)

    private nonisolated static func copyIntoLibrary(_ urls: [URL]) -> ImportResult {
        let fm = FileManager.default
        var result = ImportResult()
        var bySize: [Int: [URL]] = [:]
        for (path, stamp) in audioFiles() ?? [:] {
            bySize[stamp.size, default: []].append(musicFolder.appendingPathComponent(path))
        }
        var importer = AudioFileImport(filesBySize: bySize)
        let root = musicFolder.resolvingSymlinksInPath().standardizedFileURL.path
        func copy(_ file: URL, to destination: URL) {
            guard audioExtensions.contains(file.pathExtension.lowercased()) else { return }
            do {
                if try importer.copy(file, to: destination, within: musicFolder) { result.added += 1 }
                else { result.skipped += 1 }
            } catch { result.failed += 1 }
        }
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            var directory: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &directory) else { result.failed += 1; continue }
            let path = url.resolvingSymlinksInPath().standardizedFileURL.path
            if path == root || path.hasPrefix(root + "/") { result.skipped += 1; continue }
            if directory.boolValue {
                let target = musicFolder.appendingPathComponent(url.lastPathComponent)
                let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
                guard let walk = fm.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles],
                                               errorHandler: { _, _ in result.failed += 1; return true }) else {
                    result.failed += 1; continue
                }
                let prefix = url.standardizedFileURL.path + "/"
                for case let file as URL in walk {
                    if file.resolvingSymlinksInPath().standardizedFileURL.path == root { walk.skipDescendants(); continue }
                    let values = try? file.resourceValues(forKeys: keys)
                    guard values?.isRegularFile == true, values?.isSymbolicLink != true else { continue }
                    let relative = file.standardizedFileURL.path
                    guard relative.hasPrefix(prefix) else { continue }
                    copy(file, to: target.appendingPathComponent(String(relative.dropFirst(prefix.count))))
                }
            } else { copy(url, to: musicFolder.appendingPathComponent(url.lastPathComponent)) }
        }
        return result
    }

    private struct FileStamp: Sendable { let size: Int; let modified: Date? }

    private nonisolated static func audioFiles() -> [String: FileStamp]? {
        let root = musicFolder.standardizedFileURL.path + "/"
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        var complete = true
        guard let walk = FileManager.default.enumerator(at: musicFolder, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles], errorHandler: { _, _ in complete = false; return true }) else { return nil }
        var files: [String: FileStamp] = [:]
        for case let url as URL in walk where audioExtensions.contains(url.pathExtension.lowercased()) {
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(root), let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true, let size = values.fileSize else { continue }
            files[String(path.dropFirst(root.count))] = FileStamp(size: size, modified: values.contentModificationDate)
        }
        return complete ? files : nil
    }

    /// Reads tags with AVFoundation; falls back to the file and folder names.
    private nonisolated static func readTrack(path: String) async -> Track {
        let url = musicFolder.appendingPathComponent(path)
        let id = songID(path)
        let asset = AVURLAsset(url: url)
        var title: String?, artist: String?, album: String?, trackNumber: Int?, artwork: Data?
        for item in (try? await asset.load(.commonMetadata)) ?? [] {
            switch item.commonKey {
            case .commonKeyTitle?: title = try? await item.load(.stringValue)
            case .commonKeyArtist?: artist = try? await item.load(.stringValue)
            case .commonKeyAlbumName?: album = try? await item.load(.stringValue)
            case .commonKeyArtwork?: artwork = try? await item.load(.dataValue)
            default: break
            }
        }
        for format in (try? await asset.load(.availableMetadataFormats)) ?? [] {
            for item in (try? await asset.loadMetadata(for: format)) ?? [] where trackNumber == nil {
                let key = item.identifier?.rawValue.lowercased() ?? ""
                guard key.contains("trkn") || key.contains("trck") || key.contains("tracknumber") else { continue }
                if let text = try? await item.load(.stringValue), let number = Int(text.split(separator: "/").first ?? "") {
                    trackNumber = number
                } else if let data = try? await item.load(.dataValue), data.count >= 4 {
                    trackNumber = Int(data[data.startIndex + 2]) << 8 | Int(data[data.startIndex + 3])
                }
            }
        }
        let seconds = (try? await asset.load(.duration))?.seconds
        // "03 - Title.mp3" / "03. Title" / "03 Title": leading number is the track, the rest the title.
        var fileName = url.deletingPathExtension().lastPathComponent
        if let match = fileName.firstMatch(of: /^(\d{1,3})[\s._-]+(.+)$/) {
            if trackNumber == nil { trackNumber = Int(match.1) }
            fileName = String(match.2)
        }
        if let artwork { try? artwork.write(to: artworkURL(for: id), options: .atomic) }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let song = Song(id: id, title: title?.nilIfBlank ?? fileName, artist: artist?.nilIfBlank,
                        album: album?.nilIfBlank,
                        coverArt: artwork == nil ? nil : id,
                        duration: seconds.flatMap { $0.isFinite ? $0 : nil }, suffix: url.pathExtension.lowercased(), size: Int64(size), track: trackNumber)
        return Track(path: path, song: song, added: Date(), size: size, albumTagChecked: true)
    }
}

private extension String {
    var nilIfBlank: String? { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self }
}

struct DeviceAlbum: Identifiable, Hashable, Codable {
    let id: String
    let title: String
    let songIDs: [String]

    @MainActor var songs: [Song] { songIDs.compactMap { LocalLibrary.shared.tracks[$0]?.song } }

    struct InvalidSelection: LocalizedError {
        var errorDescription: String? { String(localized: "Укажи название и выбери доступные треки для альбома.") }
    }
}
