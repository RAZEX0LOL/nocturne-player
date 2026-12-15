import Foundation
import CryptoKit

struct WebAudioAddress: Sendable {
    let original: String
    let url: URL
    let id: String

    init?(_ input: String) {
        let address = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        guard address.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              !address.contains("\\"), let url = URL(string: address), ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        self.original = address
        self.url = url
        self.id = "local:web:" + SHA256.hash(data: Data(address.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

struct Album: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var artist: String?
    var coverArt: String?
    var songCount: Int?
    var year: Int?
    var starred: String?
    var song: [Song]?
}

struct Song: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var title: String
    var artist: String?
    var album: String?
    /// Нужен «Авто» выравниванию громкости: альбом подряд узнаётся по соседям с тем же альбомом.
    var albumId: String?
    var coverArt: String?
    var duration: Double?
    var suffix: String?
    var bitRate: Int?
    var samplingRate: Int?
    var bitDepth: Int?
    var size: Int64?
    var created: String?
    var updated: String?
    var changed: String?
    var track: Int?
    var starred: String?
    var userRating: Int?
    var genre: String?
    /// OpenSubsonic ReplayGain values in dB.
    var replayGain: ReplayGain?

    // При замене записи на сервере старое измерение относится только к прежней копии.
    func displayDuration(measured: Double?, copy: Song?) -> Double? {
        guard let measured, measured.isFinite, measured > 0, let copy,
              matchesRecording(copy) else { return duration }
        return measured
    }
    func matchesRecording(_ other: Song) -> Bool {
        id == other.id && size == other.size && created == other.created && updated == other.updated
            && changed == other.changed && suffix == other.suffix && duration == other.duration
            && bitRate == other.bitRate && samplingRate == other.samplingRate
    }
}

/// Совпадение ID недостаточно: при повторном сканировании Navidrome может заменить файл.
struct StreamDurationRecord: Codable, Equatable, Sendable {
    let size: Int64?
    let created: String?
    let updated: String?
    let changed: String?
    let bitRate: Int?
    let samplingRate: Int?
    let suffix: String?
    let catalog: Double?
    let seconds: Double

    init?(_ song: Song, seconds: Double) {
        guard seconds.isFinite, seconds > 0,
              (song.size ?? 0) > 0 || song.created?.isEmpty == false || song.updated?.isEmpty == false || song.changed?.isEmpty == false
        else { return nil }
        size = song.size; created = song.created; updated = song.updated; changed = song.changed
        suffix = song.suffix; catalog = song.duration; bitRate = song.bitRate; samplingRate = song.samplingRate
        self.seconds = seconds
    }
    func matches(_ song: Song) -> Bool {
        size == song.size && created == song.created && updated == song.updated && changed == song.changed
            && suffix == song.suffix && catalog == song.duration && bitRate == song.bitRate && samplingRate == song.samplingRate
    }
}

struct ReplayGain: Codable, Hashable, Sendable {
    var trackGain: Double?
    var albumGain: Double?
    var trackPeak: Double?
    var albumPeak: Double?
}

struct RadioStation: Decodable, Hashable, Identifiable, Sendable {
    let id: String
    var name: String
    var streamUrl: String
    var homePageUrl: String?
}
struct RadioList: Decodable, Sendable { var internetRadioStation: [RadioStation]? }
struct ArtistInfo: Decodable, Sendable { var biography: String?; var largeImageUrl: String? }
struct AlbumInfo: Decodable, Sendable { var notes: String? }
struct Share: Decodable, Sendable { var url: String }
struct ShareList: Decodable, Sendable { var share: [Share]? }

struct MusicPlaylist: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var songCount: Int?
    var coverArt: String?
    var entry: [Song]?
}

struct Artist: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var albumCount: Int?
    var coverArt: String?
    var album: [Album]?
}

struct AlbumList: Decodable, Sendable { var album: [Album]? }
struct PlaylistList: Decodable, Sendable { var playlist: [MusicPlaylist]? }
struct ArtistIndex: Decodable, Sendable { var artist: [Artist]? }
struct ArtistList: Decodable, Sendable { var index: [ArtistIndex]? }
struct SearchResult: Decodable, Sendable {
    var album: [Album]?
    var song: [Song]?
    var artist: [Artist]?

    mutating func append(_ page: SearchResult) {
        func unique<T: Identifiable>(_ current: [T]?, _ next: [T]?) -> [T]? {
            guard let next else { return current }
            var ids = Set((current ?? []).map(\.id))
            return (current ?? []) + next.filter { ids.insert($0.id).inserted }
        }
        artist = unique(artist, page.artist)
        album = unique(album, page.album)
        song = unique(song, page.song)
    }
}

struct SearchCursor: Equatable, Sendable {
    private(set) var songOffset = 0
    private(set) var albumOffset = 0
    private(set) var artistOffset = 0
    private var seen = Set<String>()

    mutating func advance(after page: SearchResult) -> Bool {
        let before = seen.count
        let songs = page.song ?? [], albums = page.album ?? [], artists = page.artist ?? []
        seen.formUnion(songs.map { "song:" + $0.id })
        seen.formUnion(albums.map { "album:" + $0.id })
        seen.formUnion(artists.map { "artist:" + $0.id })
        // Лимиты трёх списков различаются и сервер вправе вернуть меньше запрошенного.
        songOffset += songs.count
        albumOffset += albums.count
        artistOffset += artists.count
        return seen.count > before
    }
}

struct SongList: Decodable, Sendable { var song: [Song]? }
struct Starred: Decodable, Sendable { var song: [Song]?; var album: [Album]?; var artist: [Artist]? }
struct Genre: Decodable, Hashable, Identifiable, Sendable {
    let value: String
    var songCount: Int?
    var albumCount: Int?
    var id: String { value }
}
struct GenreList: Decodable, Sendable { var genre: [Genre]? }

/// OpenSubsonic structured lyrics; `start` is in milliseconds when `synced` is true.
struct LyricLine: Decodable, Hashable, Sendable { var start: Int?; var value: String }
struct StructuredLyrics: Decodable, Sendable { var lang: String?; var synced: Bool; var line: [LyricLine]? }
struct LyricsList: Decodable, Sendable { var structuredLyrics: [StructuredLyrics]? }
struct PlainLyrics: Decodable, Sendable { var value: String? }

/// Play queue stored on the server by any client: lets a song started on one device continue on another.
struct PlayQueue: Decodable, Sendable {
    var entry: [Song]?
    var current: String?
    var currentIndex: Int?

    var selectedIndex: Int? {
        guard let entry, !entry.isEmpty else { return nil }
        if let currentIndex, entry.indices.contains(currentIndex) { return currentIndex }
        return current.flatMap { id in entry.firstIndex { $0.id == id } } ?? 0
    }
    var acknowledgement: String {
        let fields = [changedBy ?? "", String(selectedIndex ?? -1), String(position ?? 0)] + (entry ?? []).map(\.id)
        let bytes = (try? JSONEncoder().encode(fields)) ?? Data()
        let fingerprint = Data(SHA256.hash(data: bytes)).base64EncodedString()
        return String(changedAt?.timeIntervalSince1970 ?? 0) + "|" + fingerprint
    }

    var selectedSong: Song? { selectedIndex.flatMap { entry?[$0] } }
    /// Milliseconds into the current song.
    var position: Int64?
    /// ISO 8601 time of the last save.
    var changed: String?
    /// Client name (`c` parameter) of whoever saved it: "Nocturne" here, "NocturneDesktop" on computers.
    var changedBy: String?

    var positionSeconds: Double { Double(position ?? 0) / 1000 }
    var changedAt: Date? {
        guard let changed else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: changed) ?? ISO8601DateFormatter().date(from: changed)
    }
}

struct ServerError: Decodable, Sendable { let code: Int; let message: String? }
struct ServerResponse: Decodable, Sendable {
    let status: String
    var type: String?
    var error: ServerError?
    var albumList2: AlbumList?
    var album: Album?
    var playlists: PlaylistList?
    var playlist: MusicPlaylist?
    var artists: ArtistList?
    var artist: Artist?
    var searchResult3: SearchResult?
    var song: Song?
    var starred2: Starred?
    var topSongs: SongList?
    var randomSongs: SongList?
    var genres: GenreList?
    var lyricsList: LyricsList?
    var lyrics: PlainLyrics?
    var similarSongs2: SongList?
    var internetRadioStations: RadioList?
    var artistInfo2: ArtistInfo?
    var albumInfo: AlbumInfo?
    var shares: ShareList?
    struct ServerExtension: Decodable, Sendable { var name: String; var versions: [Int] }
    var openSubsonicExtensions: [ServerExtension]?
    var playQueueByIndex: PlayQueue?
    var playQueue: PlayQueue?
}

struct ResponseEnvelope: Decodable, Sendable {
    let response: ServerResponse
    enum CodingKeys: String, CodingKey { case response = "subsonic-response" }
}

enum MusicError: LocalizedError {
    case invalidServer, insecureHTTP, http(Int), server(Int), invalidResponse, keychain, demo, offline
    var errorDescription: String? {
        switch self {
        case .invalidServer: String(localized: "Введи полный адрес сервера с http:// или https://. Укажи логин и пароль отдельно, убери параметры и фрагмент после #.")
        case .insecureHTTP: String(localized: "Для этого адреса нужен HTTPS. По HTTP можно подключиться по локальному адресу сервера или через Tailscale.")
        case .http(let code): String(localized: "Сервер вернул HTTP \(code). Проверь адрес и доступность Navidrome.")
        case .server(let code): code == 40 ? String(localized: "Неверный логин или пароль.") : String(localized: "Ошибка Navidrome (\(code)).")
        case .invalidResponse: String(localized: "Сервер вернул неожиданный ответ. Проверь адрес Navidrome.")
        case .keychain: String(localized: "Не удалось сохранить данные в Связке ключей.")
        case .demo: String(localized: "Это демомедиатека. Подключи Navidrome, чтобы слушать свою музыку.")
        case .offline: String(localized: "Нет подключения к сети.")
        }
    }
}

enum DemoLibrary {
    // Названия демомедиатеки переводятся вместе с интерфейсом: на английском устройстве русские
    // альбомы выглядели бы чужими — и в App Store тоже.
    static let albums: [Album] = [
        Album(id: "demo-0", name: String(localized: "Параллели"), artist: String(localized: "Свет внутри"), coverArt: "demo-0", songCount: 5, year: 2025),
        Album(id: "demo-1", name: String(localized: "Тихие дни"), artist: String(localized: "Корали"), coverArt: "demo-1", songCount: 5, year: 2024),
        Album(id: "demo-2", name: String(localized: "Где-то дальше"), artist: String(localized: "Монолит"), coverArt: "demo-2", songCount: 5, year: 2025),
        Album(id: "demo-3", name: String(localized: "Поздний июль"), artist: String(localized: "Небо рядом"), coverArt: "demo-3", songCount: 5, year: 2024),
        Album(id: "demo-4", name: "Afterglow", artist: "North Coast", coverArt: "demo-4", songCount: 5, year: 2025),
        Album(id: "demo-5", name: String(localized: "Сны на повторе"), artist: String(localized: "Каменные реки"), coverArt: "demo-5", songCount: 5, year: 2023)
    ]
    /// Только реальные элементы демокаталога: серверный ID с похожим префиксом не подходит.
    static func audioAsset(for songID: String) -> String? {
        for album in albums {
            for track in 0..<5 where songID == "\(album.id)-\(track)" {
                return "DemoAudio\(track)"
            }
        }
        return nil
    }

    static func songs(for album: Album) -> [Song] {
        [String(localized: "Первый свет"), String(localized: "Между нами"), String(localized: "Тишина"), "Afterglow", String(localized: "Остаться")].enumerated().map {
            Song(id: "\(album.id)-\($0.offset)", title: $0.element, artist: album.artist,
                 album: album.name, albumId: album.id, coverArt: album.coverArt, duration: 24, track: $0.offset + 1)
        }
    }
}

enum SongOrder: String, CaseIterable {
    case original, title, artist, duration, newest
    var title: String {
        switch self {
        case .original: String(localized: "Порядок альбома")
        case .title: String(localized: "По названию")
        case .artist: String(localized: "По исполнителю")
        case .duration: String(localized: "По длительности")
        case .newest: String(localized: "Сначала новые")
        }
    }
    func apply(_ songs: [Song], query: String, durationOf: (Song) -> Double? = { $0.duration }) -> [Song] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let rows = songs.enumerated().filter { _, song in
            text.isEmpty || [song.title, song.artist ?? "", song.album ?? ""].joined(separator: " ").range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        return rows.sorted { a, b in
            let order: ComparisonResult
            switch self {
            case .original: return a.offset < b.offset
            case .title: order = a.element.title.localizedStandardCompare(b.element.title)
            case .artist: order = (a.element.artist ?? "").localizedStandardCompare(b.element.artist ?? "")
            case .duration:
                let left = durationOf(a.element) ?? 0, right = durationOf(b.element) ?? 0
                return left == right ? a.offset < b.offset : left < right
            case .newest:
                let left = Self.date(a.element.created), right = Self.date(b.element.created)
                return left == right ? a.offset < b.offset : left > right
            }
            return order == .orderedSame ? a.offset < b.offset : order == .orderedAscending
        }.map(\.element)
    }
    private static func date(_ value: String?) -> Date {
        guard let value else { return .distantPast }
        return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value))
            ?? (try? Date.ISO8601FormatStyle().parse(value)) ?? .distantPast
    }
}

struct CustomAccent: Equatable, Sendable {
    struct Pair: Equatable, Sendable {
        let fill: UInt32
        let foreground: UInt32
    }

    let raw: UInt32
    let dark: Pair
    let light: Pair

    init(_ raw: UInt32, darkSurfaces: [UInt32] = [0x151720, 0x1D202C, 0x292C3A],
         lightSurfaces: [UInt32] = [0xF8F9FD, 0xEEF0F7, 0xE2E5F0]) {
        self.raw = raw
        dark = Self.resolve(raw, toward: 0xFFFFFF, surfaces: darkSurfaces)
        light = Self.resolve(raw, toward: 0, surfaces: lightSurfaces)
    }

    private static func mix(_ from: UInt32, _ to: UInt32, amount: Double) -> UInt32 {
        func byte(_ shift: Int) -> UInt32 {
            let a = Double((from >> shift) & 255), b = Double((to >> shift) & 255)
            return UInt32((a + (b - a) * amount).rounded()) << shift
        }
        return byte(16) | byte(8) | byte(0)
    }

    private static func luminance(_ rgb: UInt32) -> Double {
        func linear(_ shift: Int) -> Double {
            let x = Double((rgb >> shift) & 255) / 255
            return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        return linear(16) * 0.2126 + linear(8) * 0.7152 + linear(0) * 0.0722
    }

    private static func contrast(_ a: Double, _ b: Double) -> Double {
        (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    static func resolve(_ raw: UInt32, toward endpoint: UInt32, surfaces: [UInt32]) -> Pair {
        // Как на других платформах, проверяем и подложку выбранной строки с 14% акцента.
        var fill = raw
        for step in 0...50 {
            fill = mix(raw, endpoint, amount: Double(step) / 50)
            let level = luminance(fill)
            if surfaces.allSatisfy({ contrast(level, luminance(mix($0, fill, amount: 0.14))) >= 4.55 }) { break }
        }
        let level = luminance(fill)
        return Pair(fill: fill, foreground: contrast(level, 0) > contrast(level, 1) ? 0 : 0xFFFFFF)
    }
}

struct AudioFileImport {
    var filesBySize: [Int: [URL]]

    mutating func copy(_ source: URL, to destination: URL, within root: URL) throws -> Bool {
        let files = FileManager.default
        let parent = destination.deletingLastPathComponent()
        let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.path
        let directory = parent.resolvingSymlinksInPath().standardizedFileURL.path
        guard directory == rootPath || directory.hasPrefix(rootPath + "/") else { throw CocoaError(.fileWriteNoPermission) }
        try files.createDirectory(at: parent, withIntermediateDirectories: true)
        // После ошибки файлового провайдера недочитанный файл не попадёт в медиатеку.
        let temporary = parent.appendingPathComponent(".import-\(UUID().uuidString)")
        defer { try? files.removeItem(at: temporary) }
        try files.copyItem(at: source, to: temporary)
        guard let size = try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if filesBySize[size]?.contains(where: { files.contentsEqual(atPath: temporary.path, andPath: $0.path) }) == true {
            return false
        }
        var target = destination
        var number = 1
        while files.fileExists(atPath: target.path) {
            number += 1
            let name = "\(destination.deletingPathExtension().lastPathComponent) \(number)"
            target = parent.appendingPathComponent(name).appendingPathExtension(destination.pathExtension)
        }
        try files.moveItem(at: temporary, to: target)
        filesBySize[size, default: []].append(target)
        return true
    }
}

/// Формат содержит только переносимые имена и байты аудио. URL, учётная запись и пути остаются на устройстве.
enum PlaylistArchive {
    static let fileExtension = "nocturneplaylist"
    private static let magic = Data("NCTPL001".utf8)
    private static let manifestLimit = 4 * 1024 * 1024
    private static let itemLimit = 10_000
    private static let extensions = Set(["mp3", "m4a", "m4b", "aac", "flac", "wav", "aif", "aiff"])
    private static let chunkSize = 256 * 1024

    private static func containsControl(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }

    private static func safeName(_ name: String) -> Bool {
        let stem = name.split(separator: ".", omittingEmptySubsequences: false).first.map { $0.uppercased() } ?? ""
        return !name.isEmpty && name.utf8.count <= 255 && !name.hasPrefix(".")
            && !name.hasSuffix(" ") && !name.hasSuffix(".")
            && !containsControl(name) && name.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:<>|?*\"")) == nil
            && !["CON", "PRN", "AUX", "NUL"].contains(stem)
            && stem.range(of: #"^(COM|LPT)[1-9]$"#, options: .regularExpression) == nil
    }

    enum Failure: LocalizedError {
        case invalid, unsupported, missing
        var errorDescription: String? {
            switch self {
            case .invalid: String(localized: "Файл плейлиста повреждён или имеет неизвестный формат.")
            case .unsupported: String(localized: "Один из треков имеет неподдерживаемый для переноса формат.")
            case .missing: String(localized: "Для экспорта нужны аудиофайлы всех треков на этом устройстве.")
            }
        }
    }

    struct Entry: Codable, Sendable {
        let name: String
        let size: Int64
        let sha256: String
    }
    struct Manifest: Codable, Sendable {
        let name: String
        let files: [Entry]
        let order: [Int]

        fileprivate func validate() throws {
            guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !containsControl(name), !order.isEmpty,
                  files.count <= itemLimit, order.count <= itemLimit,
                  Set(order) == Set(files.indices),
                  Set(files.map(\.sha256)).count == files.count else { throw Failure.invalid }
            for entry in files {
                guard entry.size > 0, safeName(entry.name),
                      entry.sha256.utf8.count == 64,
                      entry.sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw Failure.invalid }
                guard extensions.contains((entry.name as NSString).pathExtension.lowercased()) else { throw Failure.unsupported }
            }
        }
    }

    /// Ограничиваем чтение размером записи, чтобы при повреждении не захватить соседний трек.
    private static func transfer(from input: FileHandle, into output: FileHandle? = nil, bytes: Int64) throws -> String {
        var remaining = bytes
        var digest = SHA256()
        while remaining > 0 {
            try Task.checkCancellation()
            guard let data = try input.read(upToCount: Int(min(Int64(chunkSize), remaining))), !data.isEmpty else { throw Failure.invalid }
            digest.update(data: data)
            try output?.write(contentsOf: data)
            remaining -= Int64(data.count)
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func fingerprint(_ url: URL) throws -> Entry {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size > 0 else { throw Failure.missing }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        return Entry(name: url.lastPathComponent, size: Int64(size), sha256: try transfer(from: input, bytes: Int64(size)))
    }

    static func write(name: String, songs: [URL], to destination: URL) throws {
        guard songs.count <= itemLimit else { throw Failure.invalid }
        var entries: [Entry] = [], sources: [URL] = [], order: [Int] = []
        var byDigest: [String: Int] = [:], byURL: [URL: Int] = [:]
        for url in songs {
            if let index = byURL[url] { order.append(index); continue }
            let entry = try fingerprint(url)
            let index = byDigest[entry.sha256] ?? entries.count
            if index == entries.count {
                byDigest[entry.sha256] = index
                guard extensions.contains(url.pathExtension.lowercased()) else { throw Failure.unsupported }
                let filename = safeName(entry.name) ? entry.name : "Track-\(index + 1)." + url.pathExtension.lowercased()
                entries.append(Entry(name: filename, size: entry.size, sha256: entry.sha256))
                sources.append(url)
            }
            byURL[url] = index
            order.append(index)
        }
        let manifest = Manifest(name: name, files: entries, order: order)
        try manifest.validate()
        let json = try JSONEncoder().encode(manifest)
        guard json.count <= manifestLimit else { throw Failure.invalid }
        let fm = FileManager.default
        let scratch = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try Data().write(to: scratch, options: .withoutOverwriting)
        defer { try? fm.removeItem(at: scratch) }
        let out = try FileHandle(forWritingTo: scratch)
        defer { try? out.close() }
        var length = UInt32(json.count).bigEndian
        try out.write(contentsOf: magic + withUnsafeBytes(of: &length) { Data($0) } + json)
        for (index, url) in sources.enumerated() {
            let input = try FileHandle(forReadingFrom: url)
            defer { try? input.close() }
            let entry = entries[index]
            guard try transfer(from: input, into: out, bytes: entry.size) == entry.sha256,
                  try (input.read(upToCount: 1) ?? Data()).isEmpty else { throw Failure.invalid }
        }
        try out.close()
        try fm.moveItem(at: scratch, to: destination)
    }

    /// Распаковываем в отдельную новую папку. В медиатеку попадают только полностью проверенные файлы.
    static func unpack(_ source: URL, into stage: URL) throws -> (Manifest, [URL]) {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let total = try input.seekToEnd()
        try input.seek(toOffset: 0)
        guard try input.read(upToCount: 8) == magic,
              let bytes = try input.read(upToCount: 4), bytes.count == 4 else { throw Failure.invalid }
        let length = bytes.reduce(0) { ($0 << 8) | Int($1) }
        guard length > 0, length <= manifestLimit, let json = try input.read(upToCount: length), json.count == length,
              let manifest = try? JSONDecoder().decode(Manifest.self, from: json) else { throw Failure.invalid }
        try manifest.validate()
        var left = total - UInt64(length + 12)
        for entry in manifest.files {
            guard UInt64(entry.size) <= left else { throw Failure.invalid }
            left -= UInt64(entry.size)
        }
        guard left == 0 else { throw Failure.invalid }
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
        do {
            var urls: [URL] = []
            for (index, entry) in manifest.files.enumerated() {
                let folder = stage.appendingPathComponent(String(index), isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                let file = folder.appendingPathComponent(entry.name)
                try Data().write(to: file, options: .withoutOverwriting)
                let output = try FileHandle(forWritingTo: file)
                defer { try? output.close() }
                guard try transfer(from: input, into: output, bytes: entry.size) == entry.sha256 else { throw Failure.invalid }
                try output.close()
                urls.append(file)
            }
            guard try (input.read(upToCount: 1) ?? Data()).isEmpty else { throw Failure.invalid }
            return (manifest, urls)
        } catch {
            try? FileManager.default.removeItem(at: stage)
            throw error
        }
    }
}

struct DevicePlaylist: Codable {
    let id: String
    var name: String
    var songIDs: [String]
    var serverAccount: String?
    var serverTracks: [String: Song]?

    func belongs(to account: String?) -> Bool { serverAccount == nil || serverAccount == account }
}

extension Array where Element == DevicePlaylist {
    // Один и тот же индекс разрешает чтение и изменение, в том числе при открытом окне и смене аккаунта.
    func accessibleIndex(_ id: String, account: String?) -> Int? {
        firstIndex { $0.id == id && $0.belongs(to: account) }
    }
}

/// Серверная запись фиксирует факт прослушивания, но не его длительность.
struct ServerListen: Codable, Sendable {
    let id: Int64
    let mediaFileId: String
    let submissionTime: Int64
}

/// Снимок живёт только в памяти. ContinuousClock учитывает сон устройства и не зависит от его календаря.
struct RecapTimeSample: Sendable {
    let date: Date
    let received: ContinuousClock.Instant
    let expires: ContinuousClock.Instant

    init?(date: Date, started: ContinuousClock.Instant, received: ContinuousClock.Instant) {
        guard started <= received, started.duration(to: received) <= .seconds(10),
              let month = ListeningYear.utcCalendar.dateInterval(of: .month, for: date) else { return nil }
        // Date имеет точность до секунды. Окно отсчитываем с начала запроса с запасом на округление.
        let lifetime = min(86_400, month.end.timeIntervalSince(date) - 1)
        let expires = started.advanced(by: .seconds(lifetime))
        guard received < expires else { return nil }
        self.date = date
        self.received = received
        self.expires = expires
    }

    func trustedDate(at instant: ContinuousClock.Instant) -> Date? {
        guard instant >= received, instant < expires else { return nil }
        let elapsed = received.duration(to: instant).components
        return date.addingTimeInterval(Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
    }
}

struct ListeningYear {
    struct Event {
        let song: Song
        let date: Date
        let counted: Bool
        let seconds: Double?
        var estimated = false
        var matchesServer = false
        var mayOverlapServer = false

        static func deviceRecord(song: Song, date: Date, seconds: Double, counted: Bool?,
                                 owner: String?, activeAccount: String?, local: Bool) -> Self {
            let onServer = !local && activeAccount != nil
            return Self(song: song, date: date, counted: counted != false, seconds: seconds,
                        estimated: counted == nil,
                        matchesServer: onServer && counted != nil && owner == activeAccount,
                        mayOverlapServer: onServer && counted == nil && (owner == nil || owner == activeAccount))
        }
    }

    struct Track: Identifiable {
        let song: Song
        var count: Int
        var latest: Date
        var id: String { song.id }
    }

    struct Month: Identifiable {
        let date: Date
        let count: Int
        let track: Track
        let artist: String?
        var id: Date { date }
    }

    let tracks: [Track]
    let months: [Month]
    let count: Int
    let artistCount: Int
    let topArtist: String?
    let activeDays: Int
    let seconds: Double
    let estimated: Bool
    let possibleLegacyOverlap: Bool
    let first: Date?
    let last: Date?

    static func calendar(timeZone: TimeZone = .current) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    static var utcCalendar: Calendar { calendar(timeZone: .gmt) }

    static func seasonYear(at date: Date) -> Int? {
        let parts = utcCalendar.dateComponents([.month, .year], from: date)
        return parts.month == 12 ? parts.year : nil
    }

    static func interval(_ year: Int, calendar: Calendar) -> DateInterval {
        let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1))!
        return DateInterval(start: start, end: calendar.date(byAdding: .year, value: 1, to: start)!)
    }

    init(year: Int, calendar: Calendar, local: [Event], remote: [ServerListen],
         songs: [String: Song], now: Date = .now) {
        struct Stamp: Hashable { let song: String; let second: Int64 }
        let span = Self.interval(year, calendar: calendar)
        func inYear(_ date: Date) -> Bool { date >= span.start && date < span.end && date <= now }
        var events = local.filter { inYear($0.date) }
        seconds = events.compactMap(\.seconds).filter { $0.isFinite && $0 > 0 }.reduce(0, +)
        estimated = events.contains { $0.estimated && ($0.seconds ?? 0) > 0 }
        // Navidrome округляет дату до секунд. Сопоставляем по одному событию, сохраняя настоящие повторы.
        var corresponding: [Stamp: Int] = [:]
        for event in events where event.counted && event.matchesServer {
            corresponding[Stamp(song: event.song.id, second: Int64(floor(event.date.timeIntervalSince1970))), default: 0] += 1
        }
        let legacyDays = Set(events.filter { $0.counted && $0.mayOverlapServer }.map {
            Stamp(song: $0.song.id, second: Int64(calendar.startOfDay(for: $0.date).timeIntervalSince1970))
        })
        var overlaps = false
        var seen = Set<Int64>()
        for record in remote where seen.insert(record.id).inserted {
            let date = Date(timeIntervalSince1970: Double(record.submissionTime))
            guard inYear(date) else { continue }
            let key = Stamp(song: record.mediaFileId, second: record.submissionTime)
            if let remaining = corresponding[key], remaining > 0 {
                corresponding[key] = remaining - 1
            } else {
                overlaps = overlaps || legacyDays.contains(Stamp(song: record.mediaFileId, second: Int64(calendar.startOfDay(for: date).timeIntervalSince1970)))
                let song = songs[record.mediaFileId] ?? Song(id: record.mediaFileId, title: String(localized: "Недоступный трек"))
                events.append(Event(song: song, date: date, counted: true, seconds: nil))
            }
        }
        possibleLegacyOverlap = overlaps
        let plays = events.filter(\.counted)
        count = plays.count
        first = events.map(\.date).min()
        last = events.map(\.date).max()
        activeDays = Set(plays.map { calendar.startOfDay(for: $0.date) }).count
        let artists = Self.artists(plays)
        artistCount = artists.count
        topArtist = artists.first?.key
        tracks = Self.rank(plays)
        months = Dictionary(grouping: plays) { calendar.dateInterval(of: .month, for: $0.date)!.start }
            .compactMap { date, entries in
                guard let track = Self.rank(entries).first else { return nil }
                return Month(date: date, count: entries.count, track: track, artist: Self.artists(entries).first?.key)
            }.sorted { $0.date < $1.date }
    }

    private static func artists(_ events: [Event]) -> [(key: String, value: [Event])] {
        let groups = Dictionary(grouping: events.filter { !($0.song.artist?.isEmpty ?? true) }) { $0.song.artist! }
        return groups.sorted { left, right in
            if left.value.count != right.value.count { return left.value.count > right.value.count }
            let a = left.value.map(\.date).max(), b = right.value.map(\.date).max()
            if let a, let b, a != b { return a > b }
            return left.key < right.key
        }
    }

    private static func rank(_ events: [Event]) -> [Track] {
        var tracks: [String: Track] = [:]
        for event in events {
            var item = tracks[event.song.id] ?? Track(song: event.song, count: 0, latest: event.date)
            item.count += 1
            item.latest = max(item.latest, event.date)
            tracks[event.song.id] = item
        }
        return tracks.values.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            if $0.latest != $1.latest { return $0.latest > $1.latest }
            return $0.id < $1.id
        }
    }
}
