import Foundation
import CryptoKit

struct Credentials: Codable, Sendable {
    let server: URL
    let username: String
    let password: String

    init(server: String, username: String, password: String) throws {
        let text = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text),
              !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !password.isEmpty
        else { throw MusicError.invalidServer }
        if let issue = Self.addressIssue(for: url) { throw issue }
        if let host = Self.magicDNSHost(for: url), host != url.host(percentEncoded: true) {
            // ATS сопоставляет домены с завершающей точкой и без неё отдельно.
            guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw MusicError.invalidServer }
            components.host = host
            guard let normalized = components.url else { throw MusicError.invalidServer }
            self.server = normalized
        } else {
            self.server = url
        }
        self.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        self.password = password
    }

    var isInsecure: Bool { server.scheme?.lowercased() == "http" }
    /// Stable identity of server + user, without secrets.
    var account: String { "\(username)@\(server.absoluteString)" }

    static func addressIssue(for url: URL) -> MusicError? {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil
        else { return .invalidServer }
        if scheme == "https" || isLocalNetworkHost(host) || magicDNSHost(for: url) != nil { return nil }
        return .insecureHTTP
    }

    static func magicDNSHost(for url: URL) -> String? {
        guard url.scheme?.lowercased() == "http", let host = url.host(percentEncoded: true)?.lowercased() else { return nil }
        let name = host.hasSuffix(".") ? String(host.dropLast()) : host
        guard name.utf8.count <= 253,
              name.wholeMatch(of: /(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.){2,}ts\.net/) != nil
        else { return nil }
        return name
    }

    /// Hosts that App Transport Security lets us reach over plain HTTP (`NSAllowsLocalNetworking`).
    static func isLocalNetworkHost(_ rawHost: String) -> Bool {
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".home.arpa") { return true }
        if host.contains(":") { return host == "::1" || host.hasPrefix("fe80:") || host.hasPrefix("fc") || host.hasPrefix("fd") }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        if labels.count == 1 { return true }
        let octets = labels.compactMap { UInt8($0) }
        guard labels.count == 4, octets.count == 4 else { return false }
        switch (octets[0], octets[1]) {
        case (10, _), (127, _), (192, 168), (169, 254), (172, 16...31), (100, 64...127): return true
        default: return false
        }
    }
}

struct NavidromeClient: Sendable {
    let credentials: Credentials
    private let queueSupport = QueueSupport()
    let session: URLSession
    /// Паузы перед повторами; в тестах их обнуляют, чтобы не ждать по-настоящему.
    let retryDelays: [Double]

    init(credentials: Credentials, session: URLSession? = nil, retryDelays: [Double] = [0.5, 2]) {
        self.credentials = credentials
        self.retryDelays = retryDelays
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 25
        self.session = session ?? URLSession(configuration: configuration)
    }

    /// `repeated` carries parameters that may appear several times, like `songId` in `createPlaylist`.
    func url(_ endpoint: String, parameters: [String: String] = [:], repeated: [URLQueryItem] = [],
             salt: String = UUID().uuidString) throws -> URL {
        let endpointURL = credentials.server.appendingPathComponent("rest").appendingPathComponent(endpoint + ".view")
        guard var components = URLComponents(url: endpointURL, resolvingAgainstBaseURL: false) else {
            throw MusicError.invalidServer
        }
        // MD5 требуется протоколом Subsonic; пароль передаётся только как salted token по HTTPS.
        let token = Insecure.MD5.hash(data: Data((credentials.password + salt).utf8))
            .map { String(format: "%02x", $0) }.joined()
        components.queryItems = [
            URLQueryItem(name: "u", value: credentials.username), URLQueryItem(name: "t", value: token),
            URLQueryItem(name: "s", value: salt), URLQueryItem(name: "v", value: "1.16.1"),
            URLQueryItem(name: "c", value: endpoint == "savePlayQueue" || endpoint == "savePlayQueueByIndex" ? Self.queueWriter : Self.clientName), URLQueryItem(name: "f", value: "json")
        ] + parameters.sorted(by: { $0.key < $1.key }).map { URLQueryItem(name: $0.key, value: $0.value) } + repeated
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else { throw MusicError.invalidServer }
        return url
    }

    /// Subsonic reads are idempotent, so transient network failures are retried with backoff.
    /// A server's own answer (wrong password, HTTP 500) is never retried: it would say the same again.
    func request(_ endpoint: String, parameters: [String: String] = [:], repeated: [URLQueryItem] = []) async throws -> ServerResponse {
        var attempt = 0
        while true {
            do { return try await perform(endpoint, parameters: parameters, repeated: repeated) }
            catch let error as URLError where (endpoint == "ping" || endpoint.hasPrefix("get") || endpoint.hasPrefix("search")) && attempt < retryDelays.count && Self.isTransient(error) {
                try await Task.sleep(for: .seconds(retryDelays[attempt]))
                attempt += 1
            }
        }
    }

    static func isTransient(_ error: URLError) -> Bool {
        [.timedOut, .networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed, .cannotFindHost].contains(error.code)
    }

    static func connectionMessage(_ error: Error, server: URL?) -> String {
        switch error {
        case MusicError.invalidResponse, MusicError.http(404), MusicError.http(405):
            return String(localized: "Адрес отвечает, но API Navidrome не найден. Проверь путь к серверу. Добавлять /rest не нужно.")
        case MusicError.server(40):
            return String(localized: "Navidrome отвечает. Проверь логин и пароль.")
        case MusicError.http(401), MusicError.http(403):
            return String(localized: "Адрес отвечает, но доступ запрещён. Проверь авторизацию на сервере или прокси.")
        case let known as MusicError: return known.localizedDescription
        case let network as URLError:
            switch network.code {
            case .notConnectedToInternet: return MusicError.offline.localizedDescription
            case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
                 .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
                return String(localized: "Защищённое соединение не установлено. Проверь сертификат и имя сервера.")
            case .cannotFindHost, .dnsLookupFailed:
                if let server, Credentials.magicDNSHost(for: server) != nil {
                    return String(localized: "Имя сервера не найдено. Проверь подключение к Tailscale и имя устройства в MagicDNS.")
                }
                return String(localized: "Имя сервера не найдено. Проверь адрес и DNS.")
            default: break
            }
        default: break
        }
        if let server, Credentials.magicDNSHost(for: server) != nil {
            return String(localized: "Нет ответа от сервера. Проверь Tailscale на обоих устройствах и порт Navidrome.")
        }
        return String(localized: "Нет ответа от сервера. Проверь сеть, адрес и порт Navidrome.")
    }

    private func perform(_ endpoint: String, parameters: [String: String], repeated: [URLQueryItem]) async throws -> ServerResponse {
        let (data, response) = try await session.data(from: url(endpoint, parameters: parameters, repeated: repeated))
        guard let http = response as? HTTPURLResponse else { throw MusicError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw MusicError.http(http.statusCode) }
        return try Self.decode(data)
    }

    static func decode(_ data: Data) throws -> ServerResponse {
        let envelope: ResponseEnvelope
        do { envelope = try JSONDecoder().decode(ResponseEnvelope.self, from: data) }
        catch { throw MusicError.invalidResponse }
        guard envelope.response.status == "ok" else { throw MusicError.server(envelope.response.error?.code ?? 0) }
        return envelope.response
    }

    func albums(type: String = "newest", offset: Int = 0, size: Int = 40, genre: String? = nil) async throws -> [Album] {
        var parameters = ["type": type, "size": String(size), "offset": String(offset)]
        parameters["genre"] = genre
        guard let list = try await request("getAlbumList2", parameters: parameters).albumList2 else { throw MusicError.invalidResponse }
        return list.album ?? []
    }
    func songs(albumID: String) async throws -> [Song] {
        guard let album = try await request("getAlbum", parameters: ["id": albumID]).album else { throw MusicError.invalidResponse }
        return album.song ?? []
    }
    func starred() async throws -> Starred {
        try await request("getStarred2").starred2 ?? Starred()
    }
    func topSongs(artist: String) async throws -> [Song] {
        try await request("getTopSongs", parameters: ["artist": artist, "count": "10"]).topSongs?.song ?? []
    }
    func genres() async throws -> [Genre] {
        (try await request("getGenres").genres?.genre ?? []).sorted { ($0.albumCount ?? 0) > ($1.albumCount ?? 0) }
    }
    /// Prefers synced OpenSubsonic lyrics; falls back to the legacy plain-text endpoint.
    func lyrics(for song: Song) async throws -> StructuredLyrics? {
        if let list = try? await request("getLyricsBySongId", parameters: ["id": song.id]).lyricsList?.structuredLyrics,
           let best = list.first(where: \.synced) ?? list.first, !(best.line ?? []).isEmpty {
            return best
        }
        let plain = try await request("getLyrics", parameters: ["artist": song.artist ?? "", "title": song.title]).lyrics?.value ?? ""
        let lines = plain.split(separator: "\n", omittingEmptySubsequences: false).map { LyricLine(value: String($0)) }
        return plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : StructuredLyrics(synced: false, line: lines)
    }
    func createPlaylist(name: String, songIDs: [String]) async throws {
        _ = try await request("createPlaylist", parameters: ["name": name], repeated: songIDs.map { URLQueryItem(name: "songId", value: $0) })
    }
    func addToPlaylist(id: String, songIDs: [String]) async throws {
        _ = try await request("updatePlaylist", parameters: ["playlistId": id], repeated: songIDs.map { URLQueryItem(name: "songIdToAdd", value: $0) })
    }
    func removeFromPlaylist(id: String, indexes: [Int]) async throws {
        _ = try await request("updatePlaylist", parameters: ["playlistId": id],
                              repeated: indexes.map { URLQueryItem(name: "songIndexToRemove", value: String($0)) })
    }
    /// `submission == false` reports "now playing"; `true` records the play (Last.fm / ListenBrainz via Navidrome).
    /// `time` backdates a play that was queued while offline.
    func scrobble(songID: String, submission: Bool, time: Date? = nil) async throws {
        var parameters = ["id": songID, "submission": submission ? "true" : "false"]
        if let time { parameters["time"] = String(Int64(time.timeIntervalSince1970 * 1000)) }
        _ = try await request("scrobble", parameters: parameters)
    }

    /// "Instant mix": tracks similar to the seed (needs Last.fm integration on the server).
    func similarSongs(to songID: String) async throws -> [Song] {
        try await request("getSimilarSongs2", parameters: ["id": songID, "count": "50"]).similarSongs2?.song ?? []
    }
    /// Client name sent as `c`; other devices see it in `PlayQueue.changedBy`.
    static let clientName = "Nocturne"

    static let queueWriter: String = {
        let key = "queue.installation"
        if let saved = UserDefaults.standard.string(forKey: key), UUID(uuidString: saved) != nil { return clientName + "-" + saved }
        let id = UUID().uuidString.lowercased()
        UserDefaults.standard.set(id, forKey: key)
        return clientName + "-" + id
    }()

    private actor QueueSupport {
        private var probe: Task<Bool, Error>?
        func indexed(_ client: NavidromeClient) async throws -> Bool {
            if let probe { return try await probe.value }
            let task = Task<Bool, Error> {
                do {
                    let extensions = try await client.request("getOpenSubsonicExtensions").openSubsonicExtensions
                    return extensions?.contains { $0.name == "indexBasedQueue" && $0.versions.contains(1) } == true
                } catch MusicError.http(let status) where [404, 405, 501].contains(status) {
                    return false
                } catch MusicError.server(70) {
                    return false
                }
            }
            probe = task
            do { return try await task.value }
            catch {
                // На время сбоя откладываем запись: legacy-формат потерял бы позицию повторяющегося трека.
                probe = nil
                throw error
            }
        }
    }

    func savePlayQueue(songIDs: [String], current: String?, position: Double, index: Int? = nil) async throws {
        let indexed = try await queueSupport.indexed(self)
        let selected = index ?? current.flatMap { songIDs.firstIndex(of: $0) }
        var parameters = ["position": String(Int64(max(0, position) * 1000))]
        if indexed, let selected, songIDs.indices.contains(selected) {
            parameters["currentIndex"] = String(selected)
        } else { parameters["current"] = current }
        _ = try await request(parameters["currentIndex"] != nil ? "savePlayQueueByIndex" : "savePlayQueue",
                              parameters: parameters, repeated: songIDs.map { URLQueryItem(name: "id", value: $0) })
    }

    func playQueue() async throws -> PlayQueue? {
        let indexed = try await queueSupport.indexed(self)
        let response = try await request(indexed ? "getPlayQueueByIndex" : "getPlayQueue")
        guard let queue = indexed ? response.playQueueByIndex : response.playQueue, !(queue.entry ?? []).isEmpty else { return nil }
        return queue
    }

    func radioStations() async throws -> [RadioStation] {
        try await request("getInternetRadioStations").internetRadioStations?.internetRadioStation ?? []
    }
    func artistInfo(id: String) async throws -> ArtistInfo? {
        try await request("getArtistInfo2", parameters: ["id": id]).artistInfo2
    }
    func albumInfo(id: String) async throws -> AlbumInfo? {
        try await request("getAlbumInfo2", parameters: ["id": id]).albumInfo
    }
    /// `rating` 0 removes the rating, 1…5 sets it.
    func setRating(songID: String, rating: Int) async throws {
        _ = try await request("setRating", parameters: ["id": songID, "rating": String(min(max(rating, 0), 5))])
    }
    /// Public link to a song; requires `EnableSharing` in Navidrome.
    func createShare(songID: String) async throws -> URL? {
        let link = try await request("createShare", parameters: ["id": songID]).shares?.share?.first?.url
        return link.flatMap(URL.init(string:))
    }

    func search(_ query: String, after cursor: SearchCursor = SearchCursor()) async throws -> SearchResult {
        let parameters = ["query": query, "songCount": "50", "albumCount": "30", "artistCount": "20",
                          "songOffset": String(cursor.songOffset), "albumOffset": String(cursor.albumOffset),
                          "artistOffset": String(cursor.artistOffset)]
        return try await request("search3", parameters: parameters).searchResult3 ?? SearchResult()
    }

    /// Разные серверы сортируют search3 по-разному. Держим только верхние 50 записей и ID для контроля страниц.
    func newestTracks() async throws -> [Song] {
        let pageSize = 500
        var offset = 0, top: [(Song, Date)] = []
        var seen = Set<String>()
        let dates = ISO8601DateFormatter(), fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        while true {
            try Task.checkCancellation()
            let params = ["query": "", "artistCount": "0", "albumCount": "0", "songCount": String(pageSize), "songOffset": String(offset)]
            guard let page = try await request("search3", parameters: params).searchResult3 else { throw MusicError.invalidResponse }
            let songs = page.song ?? []
            let fresh = songs.filter { seen.insert($0.id).inserted }
            top += fresh.compactMap { song in
                guard let stamp = song.created, let date = fractional.date(from: stamp) ?? dates.date(from: stamp) else { return nil }
                return (song, date)
            }
            top.sort { $0.1 == $1.1 ? $0.0.id < $1.0.id : $0.1 > $1.1 }
            top = Array(top.prefix(50))
            if fresh.isEmpty || songs.isEmpty { break }
            offset += songs.count
        }
        return top.map { $0.0 }
    }
}

// MARK: - LRC и LRCLIB


/// LRC lyrics: "[mm:ss.xx] line"; one line may carry several timestamps (a repeated chorus).
/// Lines without a timestamp (metadata such as "[ar: …]") are skipped.
enum Lrc {
    static func parse(_ text: String) -> [LyricLine] {
        var lines: [LyricLine] = []
        let stamp = /\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]/
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw).trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            let matches = line.matches(of: stamp)
            guard let last = matches.last else { continue }
            let value = String(line[last.range.upperBound...]).trimmingCharacters(in: .whitespaces)
            for match in matches {
                let minutes = Int(match.output.1) ?? 0
                let seconds = Int(match.output.2) ?? 0
                let fraction = match.output.3.map { Int(String($0).padding(toLength: 3, withPad: "0", startingAt: 0)) ?? 0 } ?? 0
                lines.append(LyricLine(start: (minutes * 60 + seconds) * 1000 + fraction, value: value))
            }
        }
        return lines.sorted { ($0.start ?? 0) < ($1.start ?? 0) }
    }
}

/// Cleaning titles and artists for an LRCLIB search — the same rules as on Android and the desktop.
enum LyricsQuery {
    private static var noise: Regex<Substring> { /(?i)feat\.?|ft\.|prod\.|sped|slowed|reverb|remaster|version|edit|bonus|explicit|official|audio|video|lyrics/ }
    private static var suffix: Regex<Substring> { /(?i)\s+-\s+(?:bonus track|single version|radio edit|remaster(?:ed)?(?: \d{4})?)$/ }
    private static var featTail: Regex<Substring> { /(?i)\s+(?:feat\.?|ft\.)\s.*$/ }
    private static var separators: Regex<Substring> { /(?i)\s*(?:,|\/|;|\s&\s|\sx\s|\sfeat\.?\s|\sft\.\s|\sи\s)\s*/ }
    private static var unknown: Regex<Substring> { /(?i)^(?:неизвестен|неизвестный исполнитель|unknown(?: artist)?|various artists|\[unknown\])$/ }
    private static var altered: Regex<Substring> { /(?i)sped\s*up|slowed|nightcore|speed\s*up/ }

    /// Without "(feat. …)", "(Sped Up)", "[Remastered 2020]", " - Bonus Track".
    static func cleanTitle(_ title: String) -> String {
        var result = title.replacing(/\s*[(\[][^)\]]*[)\]]/) { match in
            String(match.output).contains(noise) ? "" : String(match.output)
        }
        result = result.replacing(suffix, with: "").replacing(featTail, with: "").replacing(/\s{2,}/, with: " ")
        return result.trimmingCharacters(in: .whitespaces)
    }

    /// "Lil Wayne, Ty Dolla $ign" → "Lil Wayne".
    static func primaryArtist(_ artist: String) -> String {
        String(artist.split(separator: separators).first ?? Substring(artist)).trimmingCharacters(in: .whitespaces)
    }

    static func knownArtist(_ artist: String?) -> String {
        let trimmed = (artist ?? "").trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty || trimmed.wholeMatch(of: unknown) != nil ? "" : trimmed
    }

    static func isAltered(_ title: String) -> Bool { title.contains(altered) }
}

/// Lyrics from LRCLIB (lrclib.net), an open database of synced lyrics. Asked only when Navidrome has
/// none and the user turned it on: song titles go to a third-party service.
///
/// The album is not sent: LRCLIB matches it literally, and songs from VK or compilations carry "VK"
/// or a playlist name there, so the exact query always got 404. No exact match — search by the
/// cleaned title and the first artist.
struct LrclibClient: Sendable {
    let session: URLSession

    init(session: URLSession = .shared) { self.session = session }

    /// The exact query; there is none without an artist.
    static func url(for song: Song) -> URL? {
        let artist = LyricsQuery.knownArtist(song.artist)
        guard !artist.isEmpty, !song.title.isEmpty else { return nil }
        var items = [URLQueryItem(name: "track_name", value: song.title), URLQueryItem(name: "artist_name", value: artist)]
        if let duration = song.duration { items.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded())))) }
        return address("get", items)
    }

    /// Searches in order when the exact query finds nothing.
    static func searchURLs(for song: Song) -> [URL] {
        guard !song.title.isEmpty else { return [] }
        let artist = LyricsQuery.knownArtist(song.artist)
        let cleaned = LyricsQuery.cleanTitle(song.title)
        let title = cleaned.isEmpty ? song.title : cleaned
        guard !artist.isEmpty else { return [address("search", [URLQueryItem(name: "q", value: title)])].compactMap { $0 } }
        let first = LyricsQuery.primaryArtist(artist)
        var queries = [
            [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: first)],
            [URLQueryItem(name: "q", value: "\(first) \(title)")],
        ]
        // A sped-up or slowed version is usually someone else's song: the original's lyrics by title alone.
        if LyricsQuery.isAltered(song.title) { queries.append([URLQueryItem(name: "track_name", value: title)]) }
        return queries.compactMap { address("search", $0) }
    }

    private static func address(_ path: String, _ items: [URLQueryItem]) -> URL? {
        var components = URLComponents(string: "https://lrclib.net/api/\(path)")
        components?.queryItems = items
        return components?.url
    }

    struct Record: Decodable {
        var duration: Double?
        var instrumental: Bool?
        var syncedLyrics: String?
        var plainLyrics: String?
    }

    static func decode(_ data: Data) -> StructuredLyrics? {
        guard let record = try? JSONDecoder().decode(Record.self, from: data) else { return nil }
        return lyrics(from: record, synced: true)
    }

    private static func lyrics(from record: Record, synced: Bool) -> StructuredLyrics? {
        let lrc = record.syncedLyrics.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        if synced, let lrc {
            let lines = Lrc.parse(lrc)
            if !lines.isEmpty { return StructuredLyrics(synced: true, line: lines) }
        }
        var plain = record.plainLyrics ?? ""
        if plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let lrc { plain = Lrc.parse(lrc).map(\.value).joined(separator: "\n") }
        guard !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return StructuredLyrics(synced: false, line: plain.split(separator: "\n", omittingEmptySubsequences: false).map { LyricLine(value: String($0)) })
    }

    /// The best match: duration within 5 seconds, synced first. No duration matches (a sped-up
    /// version) — plain text only: someone else's timings would drift from the sound.
    static func pick(_ records: [Record], duration: Double?) -> StructuredLyrics? {
        let usable = records.filter { $0.instrumental != true && ($0.syncedLyrics?.isEmpty == false || $0.plainLyrics?.isEmpty == false) }
        guard !usable.isEmpty else { return nil }
        func distance(_ record: Record) -> Double {
            guard let duration, let own = record.duration else { return 0 }
            return abs(own - duration)
        }
        let close = usable.filter { distance($0) <= 5 }
        if !close.isEmpty {
            let best = close.min { a, b in
                let (sa, sb) = (a.syncedLyrics?.isEmpty == false, b.syncedLyrics?.isEmpty == false)
                return sa != sb ? sa : distance(a) < distance(b)
            }!
            return lyrics(from: best, synced: true)
        }
        return lyrics(from: usable.min { distance($0) < distance($1) }!, synced: false)
    }

    func lyrics(for song: Song) async -> StructuredLyrics? {
        if let url = Self.url(for: song), let data = await fetch(url),
           let record = try? JSONDecoder().decode(Record.self, from: data),
           let found = Self.pick([record], duration: song.duration) { return found }
        for url in Self.searchURLs(for: song) {
            guard let data = await fetch(url), let records = try? JSONDecoder().decode([Record].self, from: data) else { continue }
            if let found = Self.pick(records, duration: song.duration) { return found }
        }
        return nil
    }

    private func fetch(_ url: URL) async -> Data? {
        guard let (data, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}

/// Загрузки пользователя переживают обрыв и перезапуск. Запись идёт на последовательной
/// очереди URLSession, поэтому каждый подтверждённый префикс файла готов для следующего Range.
final class ResumableAudioTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    struct Checkpoint: Codable {
        let validator: String?
        let expected: Int64?
        let name: String
    }
    struct Result: Sendable { let file: URL; let name: String }
    private struct StaleRange: Error {}
    private let folder: URL
    private let nameForResponse: @Sendable (HTTPURLResponse) -> String?
    private let progress: @Sendable (Double) -> Void
    private var completion: CheckedContinuation<Result, Error>?
    private var handle: FileHandle?
    private var checkpoint: Checkpoint?
    private var count: Int64 = 0
    private var failure: Error?
    private var lastProgress = Date.distantPast
    private var partial: URL { folder.appendingPathComponent("audio.part") }
    private var metadata: URL { folder.appendingPathComponent("checkpoint.json") }

    init(folder: URL, nameForResponse: @escaping @Sendable (HTTPURLResponse) -> String?,
         progress: @escaping @Sendable (Double) -> Void) {
        self.folder = folder
        self.nameForResponse = nameForResponse
        self.progress = progress
    }

    static func savedProgress(in folder: URL) -> Double? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("checkpoint.json")),
              let saved = try? JSONDecoder().decode(Checkpoint.self, from: data),
              saved.validator != nil, let expected = saved.expected, expected > 0,
              let count = try? folder.appendingPathComponent("audio.part").resourceValues(forKeys: [.fileSizeKey]).fileSize,
              count > 0, Int64(count) <= expected else { return nil }
        return Double(count) / Double(expected)
    }

    func fetch(_ url: URL, configuration: URLSessionConfiguration = .ephemeral) async throws -> Result {
        do { return try await attempt(url, configuration: configuration) }
        catch is StaleRange {
            // Следующая попытка начинается с нуля, предыдущая сессия завершает свои callbacks отдельно.
            let fresh = ResumableAudioTransfer(folder: folder, nameForResponse: nameForResponse, progress: progress)
            return try await fresh.attempt(url, configuration: configuration)
        }
    }

    private func attempt(_ url: URL, configuration: URLSessionConfiguration) async throws -> Result {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var folder = folder
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try? folder.setResourceValues(flags)
        checkpoint = (try? Data(contentsOf: metadata)).flatMap { try? JSONDecoder().decode(Checkpoint.self, from: $0) }
        count = Int64((try? partial.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        if let checkpoint, let expected = checkpoint.expected, expected > 0, expected == count {
            return Result(file: partial, name: checkpoint.name)
        }
        var request = URLRequest(url: url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if let validator = checkpoint?.validator, count > 0 {
            request.setValue("bytes=\(count)-", forHTTPHeaderField: "Range")
            request.setValue(validator, forHTTPHeaderField: "If-Range")
        }
        return try await withCheckedThrowingContinuation { continuation in
            completion = continuation
            let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
            session.dataTask(with: request).resume()
            session.finishTasksAndInvalidate()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        do {
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            let requestedRange = dataTask.originalRequest?.value(forHTTPHeaderField: "Range") != nil
            if http.statusCode == 416 && requestedRange { discardPartial(); throw StaleRange() }
            guard [200, 206].contains(http.statusCode) else { throw URLError(.badServerResponse) }
            guard let name = nameForResponse(http) else { throw URLError(.cannotDecodeContentData) }
            let etag = http.value(forHTTPHeaderField: "ETag")
            let validator = etag.flatMap { $0.hasPrefix("W/") ? nil : $0 } ?? http.value(forHTTPHeaderField: "Last-Modified")
            var expected = http.expectedContentLength > 0 ? http.expectedContentLength : nil
            let encoded = http.value(forHTTPHeaderField: "Content-Encoding")?.lowercased()
            let identity = encoded == nil || encoded == "identity"
            if !identity { expected = nil }
            if http.statusCode == 206 {
                guard identity, let value = http.value(forHTTPHeaderField: "Content-Range"),
                      let parts = value.wholeMatch(of: /bytes (\d+)-(\d+)\/(\d+)/),
                      let first = Int64(parts.1), let last = Int64(parts.2), let total = Int64(parts.3),
                      first == count, last >= first, total > 0, last == total - 1,
                      expected == nil || expected == last - first + 1,
                      checkpoint?.expected == nil || checkpoint?.expected == total,
                      count == 0 || (checkpoint?.validator != nil && (validator == nil || validator == checkpoint?.validator))
                else {
                    discardPartial()
                    if requestedRange { throw StaleRange() }
                    throw URLError(.badServerResponse)
                }
                expected = total
            } else {
                // Источник сменился или проигнорировал Range: начинаем файл с нуля.
                count = 0
                try Data().write(to: partial, options: .atomic)
            }
            if !FileManager.default.fileExists(atPath: partial.path) { try Data().write(to: partial) }
            let saved = Checkpoint(validator: identity ? (validator ?? (http.statusCode == 206 ? checkpoint?.validator : nil)) : nil,
                                   expected: expected, name: name)
            try JSONEncoder().encode(saved).write(to: metadata, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            checkpoint = saved
            handle = try FileHandle(forWritingTo: partial)
            try handle?.seekToEnd()
            completionHandler(.allow)
        } catch { failure = error; completionHandler(.cancel) }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil, let handle else { return }
        do {
            try handle.write(contentsOf: data)
            count += Int64(data.count)
            if let expected = checkpoint?.expected, Date().timeIntervalSince(lastProgress) >= 0.3 {
                progress(min(1, Double(count) / Double(expected)))
                lastProgress = Date()
            }
        } catch { failure = error; dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        do { try handle?.close() } catch { failure = error }
        handle = nil
        defer { completion = nil }
        if let error = failure ?? error {
            completion?.resume(throwing: error)
        } else if let checkpoint, count > 0, checkpoint.expected == nil || checkpoint.expected == count {
            completion?.resume(returning: Result(file: partial, name: checkpoint.name))
        } else { completion?.resume(throwing: URLError(.networkConnectionLost)) }
    }

    private func discardPartial() {
        try? FileManager.default.removeItem(at: partial)
        try? FileManager.default.removeItem(at: metadata)
        checkpoint = nil
        count = 0
    }
}

private final class RejectHTTPRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum RecapTimeService {
    static func request() -> URLRequest {
        var address = URLComponents(string: "https://nocturne.razex.online/recap-time")!
        address.queryItems = [URLQueryItem(name: "v", value: UUID().uuidString)]
        var request = URLRequest(url: address.url!, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 8)
        request.httpShouldHandleCookies = false
        request.setValue("no-cache, no-store", forHTTPHeaderField: "Cache-Control")
        return request
    }

    static func fetch(configuration: URLSessionConfiguration = .ephemeral) async throws -> Date {
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 10
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let request = Self.request()
        let (body, response) = try await session.data(for: request, delegate: RejectHTTPRedirects())
        guard let http = response as? HTTPURLResponse, http.url == request.url, http.statusCode == 204,
              body.isEmpty, (http.value(forHTTPHeaderField: "Age") ?? "0") == "0",
              let header = http.value(forHTTPHeaderField: "Date"), let date = parseDate(header) else {
            throw URLError(.badServerResponse)
        }
        return date
    }

    static func parseDate(_ header: String) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = ListeningYear.utcCalendar
        format.timeZone = .gmt
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        format.isLenient = false
        guard let date = format.date(from: header), format.string(from: date) == header else { return nil }
        return date
    }
}

extension NavidromeClient {
    struct YearHistory: Codable, Sendable {
        var events: [ServerListen]
        var songs: [String: Song]
    }

    /// Нативный API доступен только у Navidrome 0.64+. Путь инсталляции, например /music, сохраняется.
    func yearHistory(in span: DateInterval, known: [String: Song], now: Date = .now) async throws -> YearHistory {
        guard try await request("ping").type?.lowercased() == "navidrome" else { throw MusicError.http(404) }
        let policy = RejectHTTPRedirects()
        func native(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let (data, response) = try await session.data(for: request, delegate: policy)
            guard let http = response as? HTTPURLResponse else { throw MusicError.invalidResponse }
            guard (200..<300).contains(http.statusCode) else { throw MusicError.http(http.statusCode) }
            return (data, http)
        }
        let loginURL = credentials.server.appendingPathComponent("auth/login")
        var login = URLRequest(url: loginURL)
        login.httpMethod = "POST"
        login.setValue("application/json", forHTTPHeaderField: "Content-Type")
        login.httpBody = try JSONEncoder().encode(["username": credentials.username, "password": credentials.password])
        struct Login: Decodable { let token: String }
        let token = try JSONDecoder().decode(Login.self, from: try await native(login).0).token
        guard !token.isEmpty else { throw MusicError.invalidResponse }
        let base = credentials.server.appendingPathComponent("api/scrobble")
        let pageSize = 500
        var offset = 0
        var records: [ServerListen] = []
        var ids = Set<Int64>()
        while true {
            try Task.checkCancellation()
            var parts = URLComponents(url: base, resolvingAgainstBaseURL: false)!
            parts.queryItems = ["from": String(Int64(span.start.timeIntervalSince1970)),
                                "to": String(Int64(min(span.end.timeIntervalSince1970 - 1, now.timeIntervalSince1970))),
                                "_start": String(offset), "_end": String(offset + pageSize),
                                "_sort": "id", "_order": "ASC"].map { URLQueryItem(name: $0.key, value: $0.value) }
            var pageRequest = URLRequest(url: parts.url!)
            pageRequest.setValue("Bearer " + token, forHTTPHeaderField: "X-ND-Authorization")
            let (data, response) = try await native(pageRequest)
            let page = try JSONDecoder().decode([ServerListen].self, from: data)
            guard !page.isEmpty else { break }
            let unique = page.filter { ids.insert($0.id).inserted }
            guard !unique.isEmpty else { throw MusicError.invalidResponse }
            records += unique
            offset += page.count
            let total = response.value(forHTTPHeaderField: "X-Total-Count").flatMap(Int.init)
            if let total, offset >= total { break }
            if total == nil && page.count < pageSize { break }
        }
        var songs = known
        var missing = Set(records.map(\.mediaFileId)).subtracting(known.keys)
        // Большую коллекцию читаем страницами, иначе первый обзор потребует отдельного запроса на каждый трек.
        if missing.count > 60 {
            var songOffset = 0
            var scanned = Set<String>()
            while missing.count > 60 {
                try Task.checkCancellation()
                let params = ["query": "", "songCount": "500", "songOffset": String(songOffset), "albumCount": "0", "artistCount": "0"]
                let batch = try await request("search3", parameters: params).searchResult3?.song ?? []
                guard !batch.isEmpty, batch.contains(where: { !scanned.contains($0.id) }) else { break }
                for song in batch {
                    scanned.insert(song.id)
                    if missing.remove(song.id) != nil { songs[song.id] = song }
                }
                songOffset += batch.count
            }
        }
        // Удалённая из медиатеки запись остаётся в подсчёте дней и прослушиваний.
        var iterator = missing.makeIterator()
        while let first = iterator.next() {
            try Task.checkCancellation()
            var batch = [first]
            for _ in 1..<6 { if let id = iterator.next() { batch.append(id) } }
            try await withThrowingTaskGroup(of: Song?.self) { group in
                for id in batch {
                    group.addTask {
                        do { return try await self.request("getSong", parameters: ["id": id]).song }
                        catch MusicError.server(70) { return nil }
                        catch MusicError.http(404) { return nil }
                    }
                }
                for try await song in group { if let song { songs[song.id] = song } }
            }
        }
        let used = Set(records.map(\.mediaFileId))
        return YearHistory(events: records, songs: songs.filter { used.contains($0.key) })
    }
}
