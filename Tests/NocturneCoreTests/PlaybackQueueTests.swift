import XCTest
@testable import NocturneCore

final class PlaybackQueueTests: XCTestCase {
    private let songs = (0..<6).map { Song(id: "s\($0)", title: "Song \($0)") }
    private func ids(_ entries: some Sequence<PlaybackQueue.Entry>) -> [String] { entries.map(\.song.id) }

    func testFilteredOrderPreservesPlaybackAndMissingDates() throws {
        let songs = [
            Song(id: "old", title: "Écho", duration: 100, created: "2026-01-01T00:00:00Z"),
            Song(id: "new", title: "Echo remix", duration: 50, created: "2026-02-01T00:00:00.000Z"),
            Song(id: "unknown", title: "Other")
        ]
        let shown = SongOrder.newest.apply(songs, query: " echo ")
        XCTAssertEqual(shown.map(\.id), ["new", "old"])
        XCTAssertEqual(PlaybackQueue(songs: shown, startAt: 1, shuffle: false).current?.song.id, "old")
        XCTAssertEqual(SongOrder.newest.apply(songs, query: "").map(\.id), ["new", "old", "unknown"])
        XCTAssertEqual(SongOrder.original.apply(songs, query: "missing"), [])
        let encoded = Data(#"{"id":"track","title":"Audio","suffix":"flac","bitRate":880,"samplingRate":44100,"bitDepth":16,"size":19866778,"created":"2026-01-01T00:00:00Z"}"#.utf8)
        let song = try JSONDecoder().decode(Song.self, from: encoded)
        let restored = try JSONDecoder().decode(Song.self, from: JSONEncoder().encode(song))
        XCTAssertEqual(restored.size, 19866778)
        XCTAssertEqual(restored.samplingRate, 44100)
        XCTAssertEqual(restored.suffix, "flac")
    }

    func testLinearOrderAndEnd() {
        var queue = PlaybackQueue(songs: songs, startAt: 4, shuffle: false)
        XCTAssertEqual(queue.current?.song.id, "s4")
        XCTAssertEqual(queue.nextPosition(automatic: true), 5)
        queue.jump(to: 5)
        XCTAssertNil(queue.nextPosition(automatic: true))
        queue.repeatMode = .all
        XCTAssertEqual(queue.nextPosition(automatic: true), 0)
    }

    func testRepeatOneLoopsOnlyAutomatically() {
        var queue = PlaybackQueue(songs: songs, startAt: 2, shuffle: false)
        queue.repeatMode = .one
        XCTAssertEqual(queue.nextPosition(automatic: true), 2)
        XCTAssertEqual(queue.nextPosition(automatic: false), 3)
    }

    func testShuffleIsPermutationWithCurrentFirstAndPreviousWorks() {
        var queue = PlaybackQueue(songs: songs, startAt: 3, shuffle: true)
        XCTAssertEqual(queue.current?.song.id, "s3")
        XCTAssertEqual(queue.position, 0)
        XCTAssertEqual(Set(ids(queue.items)), Set(ids(queue.natural)))
        XCTAssertEqual(queue.items.count, songs.count)
        let second = queue.items[1].song.id
        queue.jump(to: queue.nextPosition(automatic: false)!)
        queue.jump(to: queue.nextPosition(automatic: false)!)
        queue.jump(to: queue.previousPosition()!)
        XCTAssertEqual(queue.current?.song.id, second, "previous returns to the track that actually played")
    }

    func testShuffleOffRestoresNaturalOrderAroundCurrent() {
        var queue = PlaybackQueue(songs: songs, startAt: 0, shuffle: true)
        queue.jump(to: 3)
        let playing = queue.current!.song.id
        queue.setShuffle(false)
        XCTAssertEqual(ids(queue.items), ids(songs.map(PlaybackQueue.Entry.init)))
        XCTAssertEqual(queue.current?.song.id, playing)
    }

    func testInsertNextAppendRemoveAndMove() {
        var queue = PlaybackQueue(songs: Array(songs.prefix(3)), startAt: 1, shuffle: false)
        queue.insertNext([Song(id: "n", title: "Next")])
        queue.append([Song(id: "a", title: "Last")])
        XCTAssertEqual(ids(queue.items), ["s0", "s1", "n", "s2", "a"])
        queue.moveUpcoming(fromOffsets: [2], toOffset: 0)
        XCTAssertEqual(ids(queue.upcoming), ["a", "n", "s2"])
        queue.remove(id: queue.items[0].id)
        XCTAssertEqual(queue.current?.song.id, "s1", "removing history keeps the current track")
        queue.remove(id: queue.current!.id)
        XCTAssertEqual(queue.items.count, 4, "current entry can't be removed")
    }

    func testResumePositionSurvivesMissingDuration() {
        for duration in [nil, 0, 60] as [Double?] {
            let song = Song(id: "local:web:track", title: "Audio link", duration: duration)
            let queue = PlaybackQueue(songs: [song], startAt: 0, shuffle: false)
            let snapshot = QueueSnapshot(account: "on-device", queue: queue, elapsed: 75)
            XCTAssertEqual(snapshot.resumePosition, duration == 60 ? 60 : 75)
        }
    }

    func testSnapshotRoundTrip() throws {
        var queue = PlaybackQueue(songs: songs, startAt: 2, shuffle: true)
        queue.repeatMode = .all
        var snapshot = QueueSnapshot(account: "joe@https://host", queue: queue, elapsed: 42, deviceAlbumID: "device-album-a")
        let decoded = try JSONDecoder().decode(QueueSnapshot.self, from: JSONEncoder().encode(snapshot))
        XCTAssertEqual(decoded, snapshot)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot)) as? [String: Any])
        legacy.removeValue(forKey: "deviceAlbumID")
        snapshot.deviceAlbumID = nil
        let restored = try JSONDecoder().decode(QueueSnapshot.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertEqual(restored, snapshot)
    }

    func testPlaylistReturnPreservesDuplicateOccurrenceThroughQueueEditsAndRestore() throws {
        let playlist = [songs[0], songs[1], songs[0], songs[2]]
        var queue = PlaybackQueue(songs: playlist, startAt: 2, shuffle: true, playlistID: "night")
        let origin = try XCTUnwrap(queue.current?.playlistTrack)
        XCTAssertEqual(origin.playlistID, "night")
        XCTAssertEqual(origin.row(in: playlist), 2)
        XCTAssertEqual(origin.row(in: [songs[3]] + playlist), 3)
        XCTAssertNil(origin.row(in: [songs[0], songs[1]]))

        queue.setShuffle(false)
        queue.insertNext([songs[0]])
        XCTAssertNil(queue.upcoming.first?.playlistTrack)
        queue.append([songs[1]])
        queue.moveUpcoming(fromOffsets: [2], toOffset: 0)
        XCTAssertNil(queue.upcoming.first?.playlistTrack)
        let restored = try JSONDecoder().decode(PlaybackQueue.self, from: JSONEncoder().encode(queue))
        XCTAssertEqual(restored.current?.playlistTrack, origin)
        XCTAssertEqual(restored.items, queue.items)
    }

    func testEntriesFromLegacySnapshotsHaveNoPlaylistSource() throws {
        let legacy = #"{"id":"1F71697A-3A5C-4BB0-A670-5CC5C3F55FF0","song":{"id":"s0","title":"Song 0"}}"#
        let decoded = try JSONDecoder().decode(PlaybackQueue.Entry.self, from: Data(legacy.utf8))
        XCTAssertEqual(decoded.song.id, "s0")
        XCTAssertNil(decoded.playlistTrack)
    }

    func testReplayGainVolume() {
        var song = Song(id: "s", title: "Loud")
        song.replayGain = ReplayGain(trackGain: -6.02, albumGain: -3, trackPeak: 0.9, albumPeak: 1.6)
        XCTAssertEqual(ReplayGainMode.off.volume(for: song), 1)
        XCTAssertEqual(ReplayGainMode.track.volume(for: song), 0.5, accuracy: 0.01)
        XCTAssertEqual(ReplayGainMode.album.volume(for: song), Float(1 / 1.6), accuracy: 0.01, "peak limits the album gain")
        song.replayGain = ReplayGain(trackGain: 4)
        XCTAssertEqual(ReplayGainMode.track.volume(for: song), 1, "positive gain can't amplify past 1")
        XCTAssertEqual(ReplayGainMode.track.volume(for: Song(id: "n", title: "No tags")), 1)
    }
}
