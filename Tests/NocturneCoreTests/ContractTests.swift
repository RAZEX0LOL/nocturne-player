import XCTest
import AVFoundation
@testable import NocturneCore

/// Runs the cross-platform contract from `shared/cases` against this implementation.
/// Android and the desktop app run the very same files, so a difference in behaviour
/// shows up as the same named failure on whichever platform drifted.
/// Подставной транспорт: роняет связь или отвечает отказом столько раз, сколько просит кейс.
private final class StubTransport: URLProtocol, @unchecked Sendable {
    struct Plan {
        var kind: String
        var failures: Int
        var response = #"{"subsonic-response":{"status":"ok"}}"#
    }
    nonisolated(unsafe) static var plan = Plan(kind: "network", failures: 0)
    nonisolated(unsafe) static var attempts = 0
    nonisolated(unsafe) static var responseForURL: ((URL) -> String)?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.attempts += 1
        if let route = Self.responseForURL, let url = request.url {
            let response = route(url)
            return answer(status: response == "503" ? 503 : 200, body: response)
        }
        let failing = Self.attempts <= Self.plan.failures
        guard failing else { return answer(status: 200, body: Self.plan.response) }
        switch Self.plan.kind {
        case "network": client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
        case "auth": answer(status: 200, body: #"{"subsonic-response":{"status":"failed","error":{"code":40}}}"#)
        default: answer(status: 500, body: "")
        }
    }

    private func answer(status: Int, body: String) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private final class RecapTimeTransport: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var status = 204
    nonisolated(unsafe) static var headers: [String: String] = [:]
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: Self.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class ContractTests: XCTestCase {
    func testWebAudioAddressKeepsQueryAndCaseAndIgnoresFragment() throws {
        let text = "https://music.example/Audio.wav?part=2&v=1"
        let track = try XCTUnwrap(WebAudioAddress(" " + text + "#t=15 "))
        XCTAssertEqual(track.url.absoluteString, text)
        XCTAssertEqual(track.id, WebAudioAddress(text)?.id)
        XCTAssertEqual(track.id.count, "local:web:".count + 64)
        XCTAssertNotEqual(track.id, WebAudioAddress(text.lowercased())?.id)
        XCTAssertNotEqual(track.id, WebAudioAddress(text + "0")?.id)
        for invalid in ["file:///tmp/test", "https://user:pass@example.com/song", "https:///a", "/relative"] {
            XCTAssertNil(WebAudioAddress(invalid))
        }
    }

    private func fixtureClient() throws -> NavidromeClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubTransport.self]
        return NavidromeClient(credentials: try Credentials(server: "https://fixture", username: "test", password: "demo"),
                               session: URLSession(configuration: config))
    }

    func testNewTracksHandlesShortRepeatedAndOverlappingPages() async throws {
        StubTransport.responseForURL = { url in
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let offset = items.first { $0.name == "songOffset" }?.value
            let old = #"{"id":"a","title":"A","created":"2025-01-01T00:00:00Z"}"#
            let newer = #"{"id":"b","title":"B","created":"2026-01-01T02:03:04.5+02:00"}"#
            let undated = #"{"id":"c","title":"C"}"#
            let page: [String]
            switch offset {
            case "0": page = [old, undated]
            case "2", "4": page = [old, newer]
            default: return "{}"
            }
            return #"{"subsonic-response":{"status":"ok","searchResult3":{"song":[\#(page.joined(separator: ","))]}}}"#
        }
        let songs = try await fixtureClient().newestTracks()
        XCTAssertEqual(songs.map(\.id), ["b", "a"])
        XCTAssertEqual(StubTransport.attempts, 3)
    }

    func testSearchUsesActualOffsetsForEachKindAndStopsAtRepeatedPage() async throws {
        StubTransport.responseForURL = { url in
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let offset = { (name: String) in items.first { $0.name == name }?.value ?? "" }
            let song = #"{"id":"s","title":"S"}"#
            let album = #"{"id":"a","name":"A"}"#
            let artist = #"{"id":"r","name":"R"}"#
            let payload: String
            switch (offset("songOffset"), offset("albumOffset"), offset("artistOffset")) {
            case ("0","0","0"): payload = #""song":[\#(song)],"album":[\#(album)],"artist":[\#(artist)]"#
            case ("1","1","1"): payload = #""song":[{"id":"next","title":"Next"}],"album":[\#(album)]"#
            case ("2","2","1"): payload = #""song":[{"id":"next","title":"Next"}]"#
            default: return "{}"
            }
            return #"{"subsonic-response":{"status":"ok","searchResult3":{\#(payload)}}}"#
        }
        let client = try fixtureClient()
        var cursor = SearchCursor()
        let first = try await client.search("x")
        XCTAssertTrue(cursor.advance(after: first))
        let second = try await client.search("x", after: cursor)
        XCTAssertEqual(second.song?.first?.id, "next")
        XCTAssertTrue(cursor.advance(after: second))
        let repeated = try await client.search("x", after: cursor)
        XCTAssertFalse(cursor.advance(after: repeated))
    }

    func testFailedCapabilityProbeIsRetriedNextTime() async throws {
        StubTransport.responseForURL = { url in
            switch url.deletingPathExtension().lastPathComponent {
            case "getOpenSubsonicExtensions" where StubTransport.attempts == 1: return "503"
            case "getOpenSubsonicExtensions": return #"{"subsonic-response":{"status":"ok","openSubsonicExtensions":[{"name":"indexBasedQueue","versions":[1]}]}}"#
            case "savePlayQueueByIndex": return #"{"subsonic-response":{"status":"ok"}}"#
            default: return "{}"
            }
        }
        let client = try fixtureClient()
        do {
            try await client.savePlayQueue(songIDs: ["a", "a"], current: "a", position: 5, index: 1)
            XCTFail("Временная ошибка проверки возможностей должна отложить запись")
        } catch MusicError.http(let code) { XCTAssertEqual(code, 503) }
        XCTAssertEqual(StubTransport.attempts, 1)
        try await client.savePlayQueue(songIDs: ["a", "a"], current: "a", position: 5, index: 1)
        XCTAssertEqual(StubTransport.attempts, 3)
    }

    func testQueueNegotiatesOnceAndPreservesLegacyCompatibility() async throws {
        for indexed in [true, false] {
            StubTransport.attempts = 0
            let selection = indexed ? #""currentIndex":2"# : #""current":"a""#
            StubTransport.responseForURL = { url in
                let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                let field: (String) -> String? = { name in items.first { $0.name == name }?.value }
                let base = #"{"status":"ok""#
                let payload: String
                switch url.deletingPathExtension().lastPathComponent {
                case "getOpenSubsonicExtensions":
                    payload = #","openSubsonicExtensions":[\#(indexed ? #"{"name":"indexBasedQueue","versions":[1]}"# : "")]"#
                case indexed ? "savePlayQueueByIndex" : "savePlayQueue":
                    guard field("c") == NavidromeClient.queueWriter, field("position") == "12345",
                          items.filter({ $0.name == "id" }).compactMap(\.value) == ["a", "b", "a"],
                          field(indexed ? "currentIndex" : "current") == (indexed ? "2" : "a") else { return "{}" }
                    payload = ""
                case indexed ? "getPlayQueueByIndex" : "getPlayQueue":
                    guard field("c") == NavidromeClient.clientName else { return "{}" }
                    let entries = #"{"id":"a","title":"A"},{"id":"b","title":"B"},{"id":"a","title":"A"}"#
                    payload = #","\#(indexed ? "playQueueByIndex" : "playQueue")":{\#(selection),"entry":[\#(entries)],"position":12345}"#
                default: return "{}"
                }
                return #"{"subsonic-response":\#(base)\#(payload)}}"#
            }
            let client = try fixtureClient()
            try await client.savePlayQueue(songIDs: ["a", "b", "a"], current: "a", position: 12.345, index: 2)
            let queue = try await client.playQueue()
            XCTAssertEqual(queue?.selectedIndex, indexed ? 2 : 0)
            XCTAssertEqual(queue?.positionSeconds, 12.345)
            XCTAssertEqual(StubTransport.attempts, 3)
        }
    }

    func testCustomAccentMatchesSharedDesignPalette() {
        let cases: [(UInt32, UInt32, UInt32)] = [
            (0, 0xADADAD, 0), (0xFFFFFF, 0xFFFFFF, 0x575757),
            (0x4ADE80, 0x4ADE80, 0x216238), (0x9698FF, 0x9EA0FF, 0x51528A)
        ]
        for (raw, dark, light) in cases {
            let accent = CustomAccent(raw)
            XCTAssertEqual(accent.raw, raw)
            XCTAssertEqual(accent.dark.fill, dark)
            XCTAssertEqual(accent.light.fill, light)
            XCTAssertEqual(accent.dark.foreground, 0)
            XCTAssertEqual(accent.light.foreground, 0xFFFFFF)
        }
    }

    func testRecapUsesUTCAndOnlyTrustsFreshMonotonicSamples() throws {
        let clock = ContinuousClock.now
        let dec = try XCTUnwrap(RecapTimeService.parseDate("Tue, 01 Dec 2026 00:00:00 GMT"))
        let jan = try XCTUnwrap(RecapTimeService.parseDate("Fri, 01 Jan 2027 00:00:00 GMT"))
        XCTAssertNil(ListeningYear.seasonYear(at: dec.addingTimeInterval(-1)))
        XCTAssertEqual(ListeningYear.seasonYear(at: dec), 2026)
        XCTAssertEqual(ListeningYear.seasonYear(at: jan.addingTimeInterval(-1)), 2026)
        XCTAssertNil(ListeningYear.seasonYear(at: jan))

        let sample = try XCTUnwrap(RecapTimeSample(date: dec, started: clock, received: clock + .seconds(2)))
        XCTAssertEqual(sample.trustedDate(at: clock + .seconds(62)), dec.addingTimeInterval(60))
        XCTAssertNil(sample.trustedDate(at: clock))
        XCTAssertNotNil(sample.trustedDate(at: clock + .seconds(86_399)))
        XCTAssertNil(sample.trustedDate(at: clock + .seconds(86_400)))
        XCTAssertNil(RecapTimeSample(date: dec, started: clock, received: clock + .seconds(11)))
        let nearNewYear = try XCTUnwrap(RecapTimeSample(date: jan.addingTimeInterval(-10), started: clock, received: clock + .seconds(3)))
        XCTAssertNotNil(nearNewYear.trustedDate(at: clock + .seconds(8)))
        XCTAssertNil(nearNewYear.trustedDate(at: clock + .seconds(10)))
    }

    func testRecapTimeAcceptsOnlyFreshCanonicalResponseAndAnonymousRequest() async throws {
        let request = RecapTimeService.request()
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "nocturne.razex.online")
        XCTAssertEqual(url.path, "/recap-time")
        let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(query.map(\.name), ["v"])
        XCTAssertNotEqual(url, RecapTimeService.request().url)
        XCTAssertNil(request.httpBody)
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertFalse(request.httpShouldHandleCookies)
        let date = "Tue, 01 Dec 2026 00:00:00 GMT"
        XCTAssertNotNil(RecapTimeService.parseDate(date))
        for value in ["", "Dec 1 2026", "Wed, 01 Dec 2026 00:00:00 GMT", date + " garbled", "Tue, 01 Dec 2026 00:00:00 PST"] {
            XCTAssertNil(RecapTimeService.parseDate(value))
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RecapTimeTransport.self]
        for (status, header, age, succeeds) in [(204, date, "0", true), (200, date, "0", false),
                    (302, date, "0", false), (204, date, "4", false), (204, "", "0", false)] {
            RecapTimeTransport.status = status
            RecapTimeTransport.headers = ["Date": header, "Age": age]
            do {
                let received = try await RecapTimeService.fetch(configuration: config)
                XCTAssertTrue(succeeds)
                XCTAssertEqual(received, RecapTimeService.parseDate(date))
            } catch {
                XCTAssertFalse(succeeds, error.localizedDescription)
            }
        }
    }

    func testListeningYearNativeContract() throws {
        struct Sample: Decodable {
            struct Expected: Decodable { let plays, days: Int; let rankedIds: [String]; let monthLeaders: [String: String] }
            let year: Int
            let events: [ServerListen]
            let expected: Expected
        }
        let data = try Data(contentsOf: Self.casesFolder.appendingPathComponent("year-recap.json"))
        let samples = try JSONDecoder().decode([String: [Sample]].self, from: data)["cases"] ?? []
        XCTAssertFalse(samples.isEmpty)
        let calendar = ListeningYear.calendar(timeZone: TimeZone(secondsFromGMT: 0)!)
        for sample in samples {
            let today = ListeningYear.interval(sample.year, calendar: calendar).end
            let recap = ListeningYear(year: sample.year, calendar: calendar, local: [], remote: sample.events, songs: [:], now: today)
            XCTAssertEqual(recap.count, sample.expected.plays)
            XCTAssertEqual(recap.activeDays, sample.expected.days)
            XCTAssertEqual(recap.tracks.map(\.id), sample.expected.rankedIds)
            let months = Dictionary(uniqueKeysWithValues: recap.months.map { (String(calendar.component(.month, from: $0.date)), $0.track.id) })
            XCTAssertEqual(months, sample.expected.monthLeaders)
            XCTAssertEqual(recap.seconds, 0)
        }
    }

    func testListeningYearKeepsTrueRepeatsAndMeasuredTime() {
        let calendar = ListeningYear.calendar(timeZone: TimeZone(secondsFromGMT: 4 * 3600)!)
        let first = ListeningYear.interval(2026, calendar: calendar).start
        let now = first.addingTimeInterval(400)
        let track = Song(id: "one", title: "Record", artist: "A")
        let counted = ListeningYear.Event(song: track, date: first, counted: true, seconds: 45, matchesServer: true)
        let partial = ListeningYear.Event(song: track, date: first, counted: false, seconds: 3)
        let legacy = ListeningYear.Event(song: track, date: now, counted: true, seconds: 90, estimated: true)
        let stamp = Int64(first.timeIntervalSince1970)
        let native = ServerListen(id: 1, mediaFileId: "one", submissionTime: stamp)
        let repeatListen = ServerListen(id: 2, mediaFileId: "one", submissionTime: stamp)
        let old = ServerListen(id: 3, mediaFileId: "one", submissionTime: stamp - 1)
        let future = ServerListen(id: 4, mediaFileId: "one", submissionTime: stamp + 600)
        let result = ListeningYear(year: 2026, calendar: calendar, local: [partial, counted, legacy],
                                   remote: [native, native, repeatListen, old, future], songs: [track.id: track], now: now)
        XCTAssertEqual(result.count, 3)
        XCTAssertEqual(result.seconds, 138)
        XCTAssertTrue(result.estimated)
        XCTAssertEqual(result.activeDays, 1)
        XCTAssertEqual(result.tracks.first?.count, 3)
        XCTAssertEqual(result.topArtist, "A")
    }

    func testOlderListenWithoutOwnerWarnsEvenAtTheSameSecond() {
        let calendar = ListeningYear.calendar(timeZone: TimeZone(secondsFromGMT: 0)!)
        let date = ListeningYear.interval(2026, calendar: calendar).start
        let song = Song(id: "server-song", title: "Record")
        let older = ListeningYear.Event.deviceRecord(song: song, date: date, seconds: 135, counted: nil,
                                                    owner: nil, activeAccount: "A", local: false)
        XCTAssertFalse(older.matchesServer)
        let remote = ServerListen(id: 1, mediaFileId: song.id, submissionTime: Int64(date.timeIntervalSince1970))
        let year = ListeningYear(year: 2026, calendar: calendar, local: [older], remote: [remote], songs: [song.id: song], now: date)
        XCTAssertEqual(year.count, 2)
        XCTAssertTrue(year.estimated)
        XCTAssertTrue(year.possibleLegacyOverlap)
    }

    func testMixedYearPlaylistIsScopedForReadsAndMutations() throws {
        let mixed = DevicePlaylist(id: "year-a", name: "2026", songIDs: ["local:one", "two"], serverAccount: "account-a")
        let ordinary = try JSONDecoder().decode(DevicePlaylist.self, from: Data(#"{"id":"local-list","name":"Mix","songIDs":["local:one"]}"#.utf8))
        let playlists = [mixed, ordinary]
        for account in [nil, "account-b"] {
            XCTAssertEqual(playlists.filter { $0.belongs(to: account) }.map(\.id), [ordinary.id])
            XCTAssertNil(playlists.accessibleIndex(mixed.id, account: account))
            XCTAssertEqual(playlists.accessibleIndex(ordinary.id, account: account), 1)
        }
        XCTAssertEqual(playlists.accessibleIndex(mixed.id, account: "account-a"), 0)
    }

    private static let casesFolder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("shared/cases")

    private func load(_ file: String) throws -> [String: Any] {
        let url = Self.casesFolder.appendingPathComponent(file)
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        return try XCTUnwrap(object as? [String: Any], "\(file) is not a JSON object")
    }

    override func setUp() {
        super.setUp()
        StubTransport.attempts = 0
        StubTransport.responseForURL = nil
    }

    private func cases(_ file: String, _ key: String = "cases") throws -> [[String: Any]] {
        try XCTUnwrap(load(file)[key] as? [[String: Any]], "\(file) has no \(key)")
    }

    func testMeasuredDurationBelongsToTheDownloadedRecording() throws {
        let file = try load("measured-duration.json")
        let original = try XCTUnwrap(file["catalog"] as? [String: Any])
        func decode(_ object: [String: Any]) throws -> Song {
            try JSONDecoder().decode(Song.self, from: JSONSerialization.data(withJSONObject: object))
        }
        let saved = try decode(original)
        for item in try cases("measured-duration.json") {
            let fields = original.merging(item["changed"] as? [String: Any] ?? [:]) { _, new in new }
            let song = try decode(fields)
            let result = song.displayDuration(measured: item["seconds"] as? Double,
                                              copy: item["absent"] as? Bool == true ? nil : saved)
            XCTAssertEqual(result, item["expected"] as? Double, item["name"] as? String ?? "")
        }
    }

    func testImportKeepsDifferentRecordingsWithTheSameName() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = directory.appendingPathComponent("Music")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        var importer = AudioFileImport(filesBySize: [:])
        let source = directory.appendingPathComponent("Track.wav")
        let target = library.appendingPathComponent("Track.wav")
        try Data([1, 2, 3]).write(to: source)
        XCTAssertTrue(try importer.copy(source, to: target, within: library))
        XCTAssertFalse(try importer.copy(source, to: target, within: library))
        XCTAssertFalse(try importer.copy(source, to: library.appendingPathComponent("Renamed.wav"), within: library))
        try Data([3, 2, 1]).write(to: source)
        XCTAssertTrue(try importer.copy(source, to: target, within: library))
        XCTAssertFalse(try importer.copy(source, to: target, within: library))
        XCTAssertEqual(try Data(contentsOf: target), Data([1, 2, 3]))
        XCTAssertEqual(try Data(contentsOf: library.appendingPathComponent("Track 2.wav")), Data([3, 2, 1]))
    }

    func testDemoAudioResourcesAreDecodableAndMatchCatalog() async throws {
        let assets = Self.casesFolder.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Nocturne/Resources/Assets.xcassets")
        var checked = Set<String>()
        for album in DemoLibrary.albums {
            let songs = DemoLibrary.songs(for: album)
            XCTAssertEqual(album.songCount, songs.count)
            for song in songs {
                let asset = try XCTUnwrap(DemoLibrary.audioAsset(for: song.id))
                guard checked.insert(asset).inserted else { continue }
                let url = assets.appendingPathComponent("\(asset).dataset/sample.m4a")
                let tracks = try await AVURLAsset(url: url).loadTracks(withMediaType: .audio)
                XCTAssertEqual(tracks.count, 1)
                if asset == "DemoAudio4" { XCTAssertEqual(tracks.first?.trackID, 7) }
                let file = try AVAudioFile(forReading: url)
                let duration = Double(file.length) / file.processingFormat.sampleRate
                XCTAssertEqual(duration, try XCTUnwrap(song.duration), accuracy: 0.1)
                let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 22050))
                try file.read(into: buffer)
                let samples = try XCTUnwrap(buffer.floatChannelData?[0])
                let energy = (0..<Int(buffer.frameLength)).reduce(0.0) { $0 + Double(samples[$1] * samples[$1]) }
                XCTAssertGreaterThan(energy / Double(buffer.frameLength), 0.001, "\(asset) не должен быть тишиной")
            }
        }
        XCTAssertEqual(checked.count, 5)
        XCTAssertNil(DemoLibrary.audioAsset(for: "demo-0"))
        XCTAssertNil(DemoLibrary.audioAsset(for: "demo-0-5"))
        XCTAssertNil(DemoLibrary.audioAsset(for: "server-track"))
    }

    // MARK: - credentials.json

    func testCredentialCases() throws {
        for item in try cases("credentials.json") {
            let name = item["name"] as? String ?? "?"
            let server = item["server"] as? String ?? ""
            let username = item["username"] as? String ?? ""
            let password = item["password"] as? String ?? ""
            guard item["valid"] as? Bool == true else {
                XCTAssertThrowsError(try Credentials(server: server, username: username, password: password), name)
                continue
            }
            let credentials = try XCTUnwrap(try? Credentials(server: server, username: username, password: password), name)
            if let insecure = item["insecure"] as? Bool { XCTAssertEqual(credentials.isInsecure, insecure, name) }
            if let account = item["account"] as? String { XCTAssertEqual(credentials.account, account, name) }
        }
    }

    // MARK: - requests.json

    func testRequestCases() throws {
        for item in try cases("requests.json") {
            let name = item["name"] as? String ?? "?"
            let credentials = try Credentials(server: item["server"] as? String ?? "",
                                              username: item["username"] as? String ?? "",
                                              password: item["password"] as? String ?? "")
            let repeated = (item["repeated"] as? [[String: String]] ?? [])
                .map { URLQueryItem(name: $0["name"] ?? "", value: $0["value"]) }
            let url = try NavidromeClient(credentials: credentials)
                .url(item["endpoint"] as? String ?? "ping",
                     parameters: item["parameters"] as? [String: String] ?? [:],
                     repeated: repeated,
                     salt: item["salt"] as? String ?? "salt")
            let expect = item["expect"] as? [String: Any] ?? [:]
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []

            if let path = expect["path"] as? String { XCTAssertEqual(url.path, path, name) }
            for (key, value) in expect["query"] as? [String: String] ?? [:] {
                XCTAssertEqual(query.first { $0.name == key }?.value, value, "\(name): \(key)")
            }
            if let prefix = expect["clientNameStartsWith"] as? String {
                let client = query.first { $0.name == "c" }?.value ?? ""
                XCTAssertTrue(client.hasPrefix(prefix), "\(name): client name \(client)")
            }
            for key in expect["absentParameters"] as? [String] ?? [] {
                XCTAssertFalse(query.contains { $0.name == key }, "\(name): \(key) must not be sent")
            }
            for text in expect["absentSubstrings"] as? [String] ?? [] {
                XCTAssertFalse(url.absoluteString.contains(text), "\(name): url must not contain \(text)")
            }
            for (key, values) in expect["repeated"] as? [String: [String]] ?? [:] {
                XCTAssertEqual(query.filter { $0.name == key }.map(\.value), values, "\(name): \(key)")
            }
        }
    }

    func testStreamQualityCases() throws {
        for item in try cases("requests.json", "streamQuality") {
            let name = item["name"] as? String ?? "?"
            let quality = try XCTUnwrap(StreamQuality(rawValue: item["quality"] as? String ?? ""), name)
            XCTAssertEqual(quality.streamParameters, item["parameters"] as? [String: String] ?? [:], name)
        }
    }

    func testFreshSaltCase() throws {
        let item = try XCTUnwrap(load("requests.json")["freshSalt"] as? [String: Any])
        let client = NavidromeClient(credentials: try Credentials(server: item["server"] as? String ?? "",
                                                                  username: item["username"] as? String ?? "",
                                                                  password: item["password"] as? String ?? ""))
        let endpoint = item["endpoint"] as? String ?? "ping"
        XCTAssertNotEqual(try client.url(endpoint), try client.url(endpoint), item["name"] as? String ?? "?")
    }

    // MARK: - decode.json

    func testDecodeCases() throws {
        for item in try cases("decode.json") {
            let name = item["name"] as? String ?? "?"
            let data = Data((item["json"] as? String ?? "").utf8)
            guard item["accept"] as? Bool == true else {
                XCTAssertThrowsError(try NavidromeClient.decode(data), name) { error in
                    for text in item["errorMustNotContain"] as? [String] ?? [] {
                        XCTAssertFalse(error.localizedDescription.contains(text), "\(name): error leaks server detail")
                    }
                }
                continue
            }
            let response = try NavidromeClient.decode(data)
            let expect = item["expect"] as? [String: Any] ?? [:]
            for (key, value) in expect {
                switch key {
                case "firstAlbumName": XCTAssertEqual(response.albumList2?.album?.first?.name, value as? String, name)
                case "firstAlbumArtist": XCTAssertNil(response.albumList2?.album?.first?.artist, name)
                case "albumCount": XCTAssertEqual(response.albumList2?.album?.count ?? 0, value as? Int, name)
                case "firstSongDuration": XCTAssertEqual(response.album?.song?.first?.duration, value as? Double, name)
                case "firstStarredSongId": XCTAssertEqual(response.starred2?.song?.first?.id, value as? String, name)
                case "firstGenreValue": XCTAssertEqual(response.genres?.genre?.first?.value, value as? String, name)
                case "firstLyricStart": XCTAssertEqual(response.lyricsList?.structuredLyrics?.first?.line?.first?.start, value as? Int, name)
                case "firstRadioStreamUrl": XCTAssertEqual(response.internetRadioStations?.internetRadioStation?.first?.streamUrl, value as? String, name)
                case "firstShareUrl": XCTAssertEqual(response.shares?.share?.first?.url, value as? String, name)
                case "firstSongTrackGain": XCTAssertEqual(response.album?.song?.first?.replayGain?.trackGain, value as? Double, name)
                case "firstSongRating": XCTAssertEqual(response.album?.song?.first?.userRating, value as? Int, name)
                default: XCTFail("\(name): unknown check \(key)")
                }
            }
        }
    }

    // MARK: - replaygain.json

    func testReplayGainCases() throws {
        let file = try load("replaygain.json")
        let tolerance = Float(file["tolerance"] as? Double ?? 0.01)
        for item in try cases("replaygain.json") {
            let name = item["name"] as? String ?? "?"
            var song = Song(id: "s", title: "S")
            if let gain = item["replayGain"] as? [String: Double] {
                song.replayGain = ReplayGain(trackGain: gain["trackGain"], albumGain: gain["albumGain"],
                                             trackPeak: gain["trackPeak"], albumPeak: gain["albumPeak"])
            }
            let mode = try XCTUnwrap(ReplayGainMode(rawValue: item["mode"] as? String ?? ""), name)
            let expected = Float(item["expected"] as? Double ?? 1)
            XCTAssertEqual(mode.volume(for: song), expected, accuracy: tolerance, name)
        }
    }

    // MARK: - retries.json

    func testLatestAlbumsRequiresAlbumListAndAcceptsEmptyCollections() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubTransport.self]
        let client = NavidromeClient(credentials: try Credentials(server: "https://host", username: "test", password: "test-only"),
                                     session: URLSession(configuration: configuration))
        StubTransport.plan = .init(kind: "network", failures: 0)
        do {
            _ = try await client.albums()
            XCTFail("An unrelated successful response must not replace cached albums")
        } catch MusicError.invalidResponse { }
        for list in ["{}", #"{"album":[]}"#] {
            StubTransport.plan.response = #"{"subsonic-response":{"status":"ok","albumList2":\#(list)}}"#
            let albums = try await client.albums()
            XCTAssertTrue(albums.isEmpty)
        }
    }

    func testAlbumTracksRequiresAlbumAndAcceptsEmptyTrackList() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubTransport.self]
        let client = NavidromeClient(credentials: try Credentials(server: "https://host", username: "test", password: "test-only"),
                                     session: URLSession(configuration: configuration))
        StubTransport.plan = .init(kind: "network", failures: 0)
        do {
            _ = try await client.songs(albumID: "a")
            XCTFail("A missing album is not a successful track list")
        } catch MusicError.invalidResponse { }
        StubTransport.plan.response = #"{"subsonic-response":{"status":"ok","album":{"id":"a","name":"Empty"}}}"#
        let songs = try await client.songs(albumID: "a")
        XCTAssertTrue(songs.isEmpty)
    }

    func testRetryCases() async throws {
        for item in try cases("retries.json") {
            let name = item["name"] as? String ?? "?"
            let failures = item["failures"] as? Int ?? 0
            StubTransport.plan = StubTransport.Plan(kind: item["failure"] as? String ?? "network", failures: failures)
            StubTransport.attempts = 0

            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [StubTransport.self]
            // Паузы в тесте нулевые: проверяем число попыток, а не терпение.
            let client = NavidromeClient(credentials: try Credentials(server: "https://host", username: "test", password: "test-only"),
                                         session: URLSession(configuration: configuration), retryDelays: [0, 0])
            var succeeded = false
            do {
                _ = try await client.request(item["endpoint"] as? String ?? "ping")
                succeeded = true
            } catch {
                XCTAssertTrue(error is MusicError || error is URLError, "\(name): ошибка понятна человеку")
            }
            XCTAssertEqual(succeeded, item["succeeds"] as? Bool, name)
            XCTAssertEqual(StubTransport.attempts, item["attempts"] as? Int, "\(name): число попыток")
        }
    }

    // MARK: - quality.json и scrobbles.json

    func testQualityByNetworkCases() throws {
        for item in try cases("quality.json") {
            let name = item["name"] as? String ?? "?"
            let wifi = try XCTUnwrap(StreamQuality(rawValue: item["wifi"] as? String ?? ""), name)
            let cellular = try XCTUnwrap(StreamQuality(rawValue: item["cellular"] as? String ?? ""), name)
            let expected = try XCTUnwrap(StreamQuality(rawValue: item["expected"] as? String ?? ""), name)
            let chosen = StreamQuality.forNetwork(expensive: item["expensive"] as? Bool ?? false, wifi: wifi, cellular: cellular)
            XCTAssertEqual(chosen, expected, name)
        }
        let defaults = try XCTUnwrap(load("quality.json")["defaults"] as? [String: String])
        XCTAssertEqual(StreamQuality.defaultWifi.rawValue, defaults["wifi"])
        XCTAssertEqual(StreamQuality.defaultCellular.rawValue, defaults["cellular"])
    }

    func testScrobbleQueueCases() throws {
        for item in try cases("scrobbles.json") {
            let name = item["name"] as? String ?? "?"
            let queue = (item["keep"] as? [[String: Any]] ?? []).reduce(into: [ScrobblePlay]()) { result, play in
                result = Scrobbles.keep(result, plays(play))
            }
            XCTAssertEqual(Scrobbles.ordered(queue), (item["expected"] as? [[String: Any]] ?? []).map(plays), name)
        }
        for item in try cases("scrobbles.json", "afterSending") {
            let name = item["name"] as? String ?? "?"
            let kept = (item["kept"] as? [[String: Any]] ?? []).map(plays)
            let sent = (item["sent"] as? [[String: Any]] ?? []).map(plays)
            XCTAssertEqual(Scrobbles.remaining(kept, sent: sent), (item["remaining"] as? [[String: Any]] ?? []).map(plays), name)
        }
    }

    private func plays(_ raw: [String: Any]) -> ScrobblePlay {
        ScrobblePlay(id: raw["id"] as? String ?? "", time: raw["time"] as? Double ?? 0, account: raw["account"] as? String, playId: raw["playId"] as? String)
    }

    // MARK: - queue.json

    func testQueueCases() throws {
        for item in try cases("queue.json") {
            let name = item["name"] as? String ?? "?"
            let ids = item["songs"] as? [String] ?? []
            let songs = ids.map { Song(id: $0, title: $0) }
            var queue = PlaybackQueue(songs: songs, startAt: item["startAt"] as? Int ?? 0,
                                      shuffle: item["shuffle"] as? Bool ?? false)
            var remembered: [String: String] = [:]

            for step in item["steps"] as? [[String: Any]] ?? [] {
                switch step["op"] as? String {
                case "roundTrip": queue = try JSONDecoder().decode(PlaybackQueue.self, from: JSONEncoder().encode(queue))
                case "jump": queue.jump(to: step["pos"] as? Int ?? 0)
                case "jumpNext":
                    let next = try XCTUnwrap(queue.nextPosition(automatic: false), "\(name): no next position")
                    queue.jump(to: next)
                case "jumpPrevious":
                    let previous = try XCTUnwrap(queue.previousPosition(), "\(name): no previous position")
                    queue.jump(to: previous)
                case "setShuffle": queue.setShuffle(step["enabled"] as? Bool ?? false)
                case "setRepeat": queue.repeatMode = try XCTUnwrap(PlaybackQueue.Repeat(rawValue: step["mode"] as? String ?? ""), name)
                case "insertNext": queue.insertNext((step["songs"] as? [String] ?? []).map { Song(id: $0, title: $0) })
                case "append": queue.append((step["songs"] as? [String] ?? []).map { Song(id: $0, title: $0) })
                case "removeAt": queue.remove(id: queue.items[step["pos"] as? Int ?? 0].id)
                case "removeCurrent": queue.remove(id: try XCTUnwrap(queue.current?.id, name))
                case "moveUpcoming":
                    queue.moveUpcoming(fromOffsets: IndexSet(step["from"] as? [Int] ?? []), toOffset: step["to"] as? Int ?? 0)
                case "remember":
                    let key = step["as"] as? String ?? ""
                    if step["atCurrent"] as? Bool == true {
                        remembered[key] = queue.current?.song.id
                    } else {
                        remembered[key] = queue.items[step["atPosition"] as? Int ?? 0].song.id
                    }
                case nil: break
                case let other?: XCTFail("\(name): unknown operation \(other)")
                }

                for (key, value) in step["expect"] as? [String: Any] ?? [:] {
                    switch key {
                    case "comment": break
                    case "currentId": XCTAssertEqual(queue.current?.song.id, value as? String, name)
                    case "position": XCTAssertEqual(queue.position, value as? Int, name)
                    case "count": XCTAssertEqual(queue.items.count, value as? Int, name)
                    case "itemIds": XCTAssertEqual(queue.items.map(\.song.id), value as? [String], name)
                    case "upcomingIds": XCTAssertEqual(queue.upcoming.map(\.song.id), value as? [String], name)
                    case "nextPositionAutomatic": XCTAssertEqual(queue.nextPosition(automatic: true), value as? Int, name)
                    case "nextPositionManual": XCTAssertEqual(queue.nextPosition(automatic: false), value as? Int, name)
                    case "isPermutationOfNatural":
                        XCTAssertEqual(Set(queue.items.map(\.song.id)), Set(queue.natural.map(\.song.id)), name)
                    case "currentIsFirst": XCTAssertEqual(queue.position, 0, name)
                    case "currentIdIsRemembered":
                        XCTAssertEqual(queue.current?.song.id, remembered[value as? String ?? ""], name)
                    default: XCTFail("\(name): unknown check \(key)")
                    }
                }
            }
        }
    }
    func testListeningLifecycle() throws {
        for item in try cases("lifecycle.json") {
            var session: ListeningSession?
            var marks: [String] = []
            var pending: [ScrobblePlay] = []
            for event in item["events"] as? [[String: Any]] ?? [] {
                switch event["op"] as? String {
                case "start":
                    session = ListeningSession(account: event["account"] as! String, songId: event["songId"] as! String,
                                               playId: event["playId"] as! String, startedAt: event["startedAt"] as! Double)
                case "restart":
                    session = try JSONDecoder().decode(ListeningSession.self, from: JSONEncoder().encode(XCTUnwrap(session)))
                    session?.recover(pending: pending)
                case "check", "queueOnly":
                    var working = session
                    if let mark = working?.claim(account: event["account"] as! String, duration: event["duration"] as! Double, position: event["position"] as! Double) {
                        pending.append(mark)
                        marks.append("\(mark.account!):\(mark.playId!):\(Int(mark.time))")
                    }
                    if event["op"] as? String == "check" { session = working }
                default: XCTFail("Unknown lifecycle event")
                }
            }
            XCTAssertEqual(marks, item["expected"] as? [String], item["name"] as? String ?? "")
        }
    }

    @MainActor func testSwitchAccountWhileDownloadResumeIsPending() async {
        let resumes = AccountDownloadResumes()
        var started: [String] = []
        await resumes.run(for: "A") {
            started.append("A")
            await resumes.run(for: "B") {
                started.append("B")
                await resumes.run(for: "A") { XCTFail("A is already pending") }
                await resumes.run(for: "B") { XCTFail("B is already pending") }
            }
            await resumes.run(for: "B") { started.append("B") }
            await resumes.run(for: "A") { XCTFail("A still owns its original request") }
        }
        await resumes.run(for: "A") { started.append("A") }
        XCTAssertEqual(started, ["A", "B", "B", "A"])
    }

    func testOfflinePreparation() throws {
        for item in try cases("preparation.json") {
            let songs = try JSONDecoder().decode([Song].self, from: JSONSerialization.data(withJSONObject: (item["songs"] as! [[String: Any]]).map { $0.merging(["title": $0["id"]!]) { a, _ in a } }))
            XCTAssertEqual(OfflinePreparation.songs(songs, enabled: item["enabled"] as! Bool, online: item["online"] as! Bool, unmetered: item["unmetered"] as! Bool).map(\.id), item["expected"] as? [String], item["name"] as? String ?? "")
        }
    }

}
