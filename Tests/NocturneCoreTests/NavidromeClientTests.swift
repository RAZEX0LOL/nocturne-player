import XCTest
@testable import NocturneCore

final class NavidromeClientTests: XCTestCase {
    func testSubsonicAuthenticationMatchesOfficialVector() throws {
        let client = NavidromeClient(credentials: try Credentials(server: "https://music.example.com", username: "joe", password: "sesame"))
        let url = try client.url("ping", salt: "c19b2d")
        let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(query.first { $0.name == "t" }?.value, "26719a1196d2a940705a59634eb18eab")
        XCTAssertFalse(query.contains { $0.name == "p" })
        XCTAssertFalse(url.absoluteString.contains("sesame"))
    }

    func testServerSubpathAndUnicodeArePreserved() throws {
        let client = NavidromeClient(credentials: try Credentials(server: "https://music.example.com/navidrome/", username: "Иван + &", password: "test-only"))
        let url = try client.url("search3", parameters: ["query": "a&b + ночь"])
        XCTAssertEqual(url.path, "/navidrome/rest/search3.view")
        XCTAssertFalse(url.absoluteString.contains("+"))
        let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(query.first { $0.name == "u" }?.value, "Иван + &")
        XCTAssertEqual(query.first { $0.name == "query" }?.value, "a&b + ночь")
    }

    func testInvalidAndInsecureServerAddressesAreRejected() {
        for address in ["http://music.example.com", "ftp://host", "https://", "https://joe:secret@host", "https://host?token=value", "https://host/#secret"] {
            XCTAssertThrowsError(try Credentials(server: address, username: "test", password: "test-only"), address)
        }
    }

    func testPlainHTTPIsAllowedOnlyForLocalNetwork() throws {
        for address in ["http://192.168.1.20:4533", "http://10.0.0.5", "http://172.20.1.1", "http://nas.local:4533",
                        "http://localhost:4533", "http://nas", "http://100.101.102.103", "http://[fd12::1]:4533"] {
            XCTAssertTrue(try Credentials(server: address, username: "test", password: "test-only").isInsecure, address)
        }
        for address in ["http://8.8.8.8", "http://172.32.0.1", "http://music.example.com", "http://192.168.1.example.com"] {
            XCTAssertThrowsError(try Credentials(server: address, username: "test", password: "test-only"), address)
        }
        XCTAssertFalse(try Credentials(server: "https://music.example.com", username: "t", password: "p").isInsecure)
    }

    func testAccountKeyHasNoPassword() throws {
        let credentials = try Credentials(server: "https://host/navidrome", username: "joe", password: "sesame")
        XCTAssertEqual(credentials.account, "joe@https://host/navidrome")
    }

    func testTailscaleHTTPUsesQualifiedMachineNamesAndPreservesTheEndpoint() throws {
        let address = "http://Music.MyNet.TS.NET.:8080/Navidrome%20Server"
        let credentials = try Credentials(server: address, username: "test", password: "p")
        XCTAssertEqual(credentials.server.absoluteString, "http://music.mynet.ts.net:8080/Navidrome%20Server")
        let ping = try NavidromeClient(credentials: credentials).url("ping")
        XCTAssertEqual(ping.host, "music.mynet.ts.net")
        XCTAssertEqual(ping.port, 8080)
        XCTAssertEqual(ping.path(percentEncoded: true), "/Navidrome%20Server/rest/ping.view")
        let longLabel = String(repeating: "a", count: 64)
        for host in ["ts.net", "tail.ts.net", "controlplane.tailscale.com", "nas.ts.net.example", "nas..ts.net",
                     "nas.tail.ts.net..", "nas-.tail.ts.net", "-nas.tail.ts.net", "nas_test.tail.ts.net",
                     "\(longLabel).tail.ts.net", Array(repeating: String(repeating: "a", count: 62), count: 4).joined(separator: ".") + ".ts.net"] {
            let address = "http://" + host + "/music.ts.net"
            XCTAssertThrowsError(try Credentials(server: address, username: "test", password: "p")) { error in
                guard case MusicError.insecureHTTP = error else { return XCTFail("Unexpected error: \(error)") }
            }
        }
        for address in ["http://name:password@music.mynet.ts.net", "http://music.mynet.ts.net?token=x", "http://music.mynet.ts.net/#section"] {
            XCTAssertThrowsError(try Credentials(server: address, username: "test", password: "p"))
        }
        for address in ["http://rack.music.mynet.ts.net/music", "https://music.mynet.ts.net/music", "http://music:4533/music", "http://100.100.10.1:4533/music"] {
            XCTAssertNil(Credentials.addressIssue(for: try XCTUnwrap(URL(string: address))), address)
            XCTAssertEqual(try Credentials(server: address, username: "test", password: "p").server.absoluteString, address)
        }
    }

    func testStreamQualityParameters() {
        XCTAssertEqual(StreamQuality.original.streamParameters, ["format": "raw"])
        XCTAssertEqual(StreamQuality.mp3Medium.streamParameters["maxBitRate"], "192")
    }

    func testEmptyCredentialsAreRejected() {
        XCTAssertThrowsError(try Credentials(server: "https://host", username: "  ", password: "test-only"))
        XCTAssertThrowsError(try Credentials(server: "https://host", username: "test", password: ""))
    }

    func testEachRequestUsesFreshSalt() throws {
        let client = NavidromeClient(credentials: try Credentials(server: "https://host", username: "test", password: "test-only"))
        XCTAssertNotEqual(try client.url("ping"), try client.url("ping"))
    }

    func testAuthenticationFailureInsideHTTP200IsRejected() {
        let data = Data(#"{"subsonic-response":{"status":"failed","error":{"code":40,"message":"private detail"}}}"#.utf8)
        XCTAssertThrowsError(try NavidromeClient.decode(data)) { error in
            XCTAssertEqual(error.localizedDescription, "Неверный логин или пароль.")
            XCTAssertFalse(error.localizedDescription.contains("private detail"))
        }
    }

    func testMissingOptionalAlbumMetadataAndEmptyLists() throws {
        let data = Data(#"{"subsonic-response":{"status":"ok","albumList2":{"album":[{"id":"1","name":"Album"}]}}}"#.utf8)
        let response = try NavidromeClient.decode(data)
        XCTAssertEqual(response.albumList2?.album?.first?.name, "Album")
        XCTAssertNil(response.albumList2?.album?.first?.artist)
        let empty = try NavidromeClient.decode(Data(#"{"subsonic-response":{"status":"ok","albumList2":{}}}"#.utf8))
        XCTAssertNil(empty.albumList2?.album)
    }

    func testMalformedOrHTMLResponseIsRejected() {
        XCTAssertThrowsError(try NavidromeClient.decode(Data("<html>Proxy login</html>".utf8)))
        XCTAssertThrowsError(try NavidromeClient.decode(Data(#"{"unrelated":true}"#.utf8)))
    }

    func testAlbumSongsDecodeFractionalDuration() throws {
        let data = Data(#"{"subsonic-response":{"status":"ok","album":{"id":"a","name":"Album","song":[{"id":"s","title":"Song","duration":123.5}]}}}"#.utf8)
        XCTAssertEqual(try NavidromeClient.decode(data).album?.song?.first?.duration, 123.5)
    }

    func testRepeatedParametersKeepOrder() throws {
        let client = NavidromeClient(credentials: try Credentials(server: "https://host", username: "test", password: "test-only"))
        let url = try client.url("createPlaylist", parameters: ["name": "Mix"], repeated: ["a", "b"].map { URLQueryItem(name: "songId", value: $0) })
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items.filter { $0.name == "songId" }.map(\.value), ["a", "b"])
    }

    func testStarredGenresAndLyricsDecode() throws {
        let data = Data(#"""
        {"subsonic-response":{"status":"ok","starred2":{"song":[{"id":"s","title":"Song"}]},
         "genres":{"genre":[{"value":"Rock","albumCount":3}]},
         "lyricsList":{"structuredLyrics":[{"lang":"xxx","synced":true,"line":[{"start":1200,"value":"Hi"}]}]}}}
        """#.utf8)
        let response = try NavidromeClient.decode(data)
        XCTAssertEqual(response.starred2?.song?.first?.id, "s")
        XCTAssertEqual(response.genres?.genre?.first?.value, "Rock")
        XCTAssertEqual(response.lyricsList?.structuredLyrics?.first?.line?.first?.start, 1200)
    }

    func testRadioShareAndReplayGainDecode() throws {
        let data = Data(#"""
        {"subsonic-response":{"status":"ok",
         "internetRadioStations":{"internetRadioStation":[{"id":"r1","name":"Jazz","streamUrl":"https://radio.example/jazz"}]},
         "shares":{"share":[{"id":"x","url":"https://music.example/share/abc"}]},
         "album":{"id":"a","name":"A","song":[{"id":"s","title":"S","userRating":4,"replayGain":{"trackGain":-7.5,"trackPeak":0.98}}]}}}
        """#.utf8)
        let response = try NavidromeClient.decode(data)
        XCTAssertEqual(response.internetRadioStations?.internetRadioStation?.first?.streamUrl, "https://radio.example/jazz")
        XCTAssertEqual(response.shares?.share?.first?.url, "https://music.example/share/abc")
        XCTAssertEqual(response.album?.song?.first?.replayGain?.trackGain, -7.5)
        XCTAssertEqual(response.album?.song?.first?.userRating, 4)
    }
}

private final class InterruptedAudioProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let offset = request.value(forHTTPHeaderField: "Range")
        let isResume = offset == "bytes=4-" && request.value(forHTTPHeaderField: "If-Range") == "\"v1\""
        if url.path == "/stale", isResume {
            let response = HTTPURLResponse(url: url, statusCode: 416, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let replaced = url.path == "/stale" || (url.path == "/changed" && isResume)
        let status = isResume && !replaced ? 206 : 200
        var headers = ["Content-Type": "audio/mpeg", "ETag": replaced ? "\"v2\"" : "\"v1\"",
                       "Content-Length": status == 206 ? "6" : "10"]
        if status == 206 { headers["Content-Range"] = "bytes 4-9/10" }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let bytes = replaced ? "ABCDEFGHIJ" : (isResume ? "456789" : "0123")
        client?.urlProtocol(self, didLoad: Data(bytes.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

extension NavidromeClientTests {
    func testFreshTransferResumesVerifiedBytesAfterRelaunchOrReplacesChangedSource() async throws {
        for endpoint in ["same", "changed"] {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = URL(string: "https://music.example/" + endpoint)!
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [InterruptedAudioProtocol.self]
            func fresh() -> ResumableAudioTransfer {
                ResumableAudioTransfer(folder: folder, nameForResponse: { _ in "example.mp3" }, progress: { _ in })
            }
            do { _ = try await fresh().fetch(url, configuration: config); XCTFail("Truncated transfer succeeded") }
            catch { XCTAssertEqual((error as? URLError)?.code, .networkConnectionLost) }
            XCTAssertEqual(ResumableAudioTransfer.savedProgress(in: folder), 0.4)
            let result = try await fresh().fetch(url, configuration: config)
            XCTAssertEqual(try Data(contentsOf: result.file), Data((endpoint == "same" ? "0123456789" : "ABCDEFGHIJ").utf8))
        }
    }

    func testOutdatedRangeRestartsFromZeroInOneAttempt() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let checkpoint = ResumableAudioTransfer.Checkpoint(validator: "\"v1\"", expected: 10, name: "test.mp3")
        try JSONEncoder().encode(checkpoint).write(to: folder.appendingPathComponent("checkpoint.json"))
        try Data("0123".utf8).write(to: folder.appendingPathComponent("audio.part"))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [InterruptedAudioProtocol.self]
        let transfer = ResumableAudioTransfer(folder: folder, nameForResponse: { _ in "example.mp3" }, progress: { _ in })
        let result = try await transfer.fetch(URL(string: "https://music.example/stale")!, configuration: config)
        XCTAssertEqual(try Data(contentsOf: result.file), Data("ABCDEFGHIJ".utf8))
    }

    func testConnectionFeedbackDistinguishesPathCredentialsAndDNS() {
        let host = URL(string: "http://nas.example.ts.net:4533")
        let wrongPath = NavidromeClient.connectionMessage(MusicError.http(404), server: host)
        XCTAssertEqual(wrongPath, NavidromeClient.connectionMessage(MusicError.invalidResponse, server: host))
        XCTAssertNotEqual(wrongPath, NavidromeClient.connectionMessage(MusicError.server(40), server: host))
        XCTAssertTrue(NavidromeClient.connectionMessage(URLError(.cannotFindHost), server: host).contains("MagicDNS"))
        XCTAssertFalse(NavidromeClient.connectionMessage(URLError(.cannotConnectToHost), server: URL(string: "https://nas.example")).contains("Tailscale"))
    }

    func testOriginalStreamDurationFollowsRecordingVersion() throws {
        let seed = Song(id: "s1", title: "Test", duration: 192, suffix: "mp3", size: 125_500)
        let saved = try XCTUnwrap(StreamDurationRecord(seed, seconds: 100))
        XCTAssertTrue(saved.matches(seed))
        var changed = seed
        changed.size = 130_000
        XCTAssertFalse(saved.matches(changed))
        changed = seed
        changed.updated = "2026-02-01"
        XCTAssertFalse(saved.matches(changed))
        changed = seed
        changed.changed = "2026-02-01"
        XCTAssertFalse(saved.matches(changed))
        XCTAssertNil(StreamDurationRecord(seed, seconds: .infinity))
        XCTAssertNil(StreamDurationRecord(Song(id: "s1", title: "No revision"), seconds: 100))
    }
}
