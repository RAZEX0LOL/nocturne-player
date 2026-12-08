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
    var track: Int?
    var starred: String?
    var userRating: Int?
    var genre: String?
    /// OpenSubsonic ReplayGain values in dB.
    var replayGain: ReplayGain?

    // При замене записи на сервере старое измерение относится только к прежней копии.
    func displayDuration(measured: Double?, copy: Song?) -> Double? {
        guard let measured, measured.isFinite, measured > 0, let copy,
              id == copy.id, size == copy.size, created == copy.created,
              suffix == copy.suffix, duration == copy.duration else { return duration }
        return measured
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
    var error: ServerError?
    var albumList2: AlbumList?
    var album: Album?
    var playlists: PlaylistList?
    var playlist: MusicPlaylist?
    var artists: ArtistList?
    var artist: Artist?
    var searchResult3: SearchResult?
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
