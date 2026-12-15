import Foundation
import CryptoKit

/// История и длительность реального воспроизведения остаются на устройстве.
@MainActor @Observable
final class StatsStore {
    static let shared = StatsStore()

    struct Play: Codable, Sendable {
        var songID: String
        var title: String
        var artist: String
        var album: String
        var seconds: Double
        var date: Date
        var playId: String? = nil
        var account: String? = nil
        // Старые записи содержат полную длительность трека на момент скроббла.
        var counted: Bool? = nil
        var coverArt: String? = nil
    }

    private(set) var plays: [Play] = []
    private let url: URL
    private let uptime: () -> TimeInterval
    private static let limit = 20_000

    init(url: URL = URL.applicationSupportDirectory.appendingPathComponent("stats.json"),
         uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.url = url
        self.uptime = uptime
        if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode([Play].self, from: data) { plays = saved }
    }

    private struct Interval {
        var song: Song
        var session: ListeningSession
        var since: TimeInterval
    }
    @ObservationIgnored private var interval: Interval?

    func observe(_ song: Song?, session: ListeningSession?, flush: Bool = false) {
        let now = uptime()
        let same = session != nil && interval?.session.playId == session?.playId && interval?.session.account == session?.account
        if let prior = interval {
            if same && !flush && now - prior.since < 60 { return }
            accumulate(prior.song, session: prior.session, seconds: max(0, now - prior.since))
        }
        if let song, let session { interval = Interval(song: song, session: session, since: now) }
        else { interval = nil }
    }

    func count(_ song: Song, session: ListeningSession) {
        accumulate(song, session: session, seconds: 0)
    }

    private func accumulate(_ song: Song, session: ListeningSession, seconds: Double) {
        if let i = plays.lastIndex(where: { $0.playId == session.playId && $0.account == session.account }) {
            guard let counted = plays[i].counted, seconds > 0 || (!counted && session.submitted) else { return }
            plays[i].seconds += seconds
            plays[i].counted = counted || session.submitted
        } else {
            guard seconds > 0 || session.submitted else { return }
            let start = Date(timeIntervalSince1970: session.startedAt / 1000)
            plays.append(Play(songID: song.id, title: song.title, artist: song.artist ?? String(localized: "Неизвестный исполнитель"),
                              album: song.album ?? "", seconds: seconds, date: start, playId: session.playId,
                              account: session.account, counted: session.submitted, coverArt: song.coverArt))
            if plays.count > Self.limit { plays.removeFirst(plays.count - Self.limit) }
        }
        save()
    }

    func clear() {
        plays = []
        try? FileManager.default.removeItem(at: historyDirectory)
        interval?.since = uptime()
        save()
    }

    private var historyDirectory: URL { url.deletingLastPathComponent().appendingPathComponent("YearHistory", isDirectory: true) }

    var hasHistory: Bool {
        !plays.isEmpty || ((try? FileManager.default.contentsOfDirectory(atPath: historyDirectory.path).isEmpty) == false)
    }

    private func historyURL(account: String, year: Int) -> URL {
        let key = SHA256.hash(data: Data(account.utf8)).map { String(format: "%02x", $0) }.joined()
        return historyDirectory.appendingPathComponent("\(key)-\(year).json")
    }

    func readHistory(account: String, year: Int) async -> NavidromeClient.YearHistory? {
        let file = historyURL(account: account, year: year)
        return await Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: file) else { return nil }
            return try? JSONDecoder().decode(NavidromeClient.YearHistory.self, from: data)
        }.value
    }

    func cacheHistory(_ history: NavidromeClient.YearHistory, account: String, year: Int) throws {
        try FileManager.default.createDirectory(at: historyDirectory, withIntermediateDirectories: true)
        try JSONEncoder().encode(history).write(to: historyURL(account: account, year: year),
                                                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func yearEvents(account: String?, known: [String: Song]) -> [ListeningYear.Event] {
        let unknownArtist: Set<String> = [String(localized: "Неизвестный исполнитель"), "Неизвестный исполнитель", "Unknown artist"]
        return plays.compactMap { play in
            let local = LocalLibrary.isLocal(play.songID)
            let legacy = play.account == nil
            let song = known[play.songID]
            // У старых событий нет владельца. Сверяем запись с медиатекой перед привязкой к серверу.
            guard local || (account != nil && play.account == account) ||
                    (legacy && song?.title == play.title && (song?.artist ?? play.artist) == play.artist) else { return nil }
            let artist = unknownArtist.contains(play.artist) ? nil : play.artist
            let displaySong = song ?? Song(id: play.songID, title: play.title, artist: artist, album: play.album, coverArt: play.coverArt)
            return ListeningYear.Event.deviceRecord(song: displaySong, date: play.date, seconds: play.seconds,
                                                     counted: play.counted, owner: play.account, activeAccount: account, local: local)
        }
    }

    func plays(since date: Date) -> [Play] { plays.filter { $0.date >= date } }

    /// Top entries by play count.
    func top(_ key: KeyPath<Play, String>, in plays: [Play], limit: Int = 5) -> [(name: String, count: Int)] {
        Dictionary(grouping: plays, by: { $0[keyPath: key] })
            .map { (name: $0.key, count: $0.value.count) }
            .sorted { left, right in
                if left.count == right.count { return left.name.localizedStandardCompare(right.name) == .orderedAscending }
                return left.count > right.count
            }
            .prefix(limit).map { $0 }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(plays) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
