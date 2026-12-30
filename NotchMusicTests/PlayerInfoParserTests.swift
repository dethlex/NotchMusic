import XCTest
@testable import NotchMusic

final class PlayerInfoParserTests: XCTestCase {
    private let fullTrack: [AnyHashable: Any] = [
        "Name": "Song", "Artist": "Band", "Album": "LP", "Total Time": 223_000,
    ]

    private func info(_ state: String, _ extra: [AnyHashable: Any]) -> [AnyHashable: Any] {
        var result = extra
        result["Player State"] = state
        return result
    }

    func testPlayingTrack() {
        let snapshot = PlayerInfoParser.parse(info("Playing", fullTrack))
        XCTAssertEqual(snapshot.status, .playing)
        XCTAssertEqual(snapshot.track, TrackInfo(title: "Song", artist: "Band", album: "LP", duration: 223))
    }

    func testPaused() {
        let snapshot = PlayerInfoParser.parse(info("Paused", fullTrack))
        XCTAssertEqual(snapshot.status, .paused)
        XCTAssertEqual(snapshot.track, TrackInfo(title: "Song", artist: "Band", album: "LP", duration: 223))
    }

    func testStoppedHasNoTrack() {
        let snapshot = PlayerInfoParser.parse(info("Stopped", fullTrack))
        XCTAssertEqual(snapshot.status, .stopped)
        XCTAssertNil(snapshot.track)
    }

    func testMissingFieldsBecomeEmpty() {
        let snapshot = PlayerInfoParser.parse(info("Playing", ["Name": "Radio"]))
        XCTAssertEqual(snapshot.status, .playing)
        XCTAssertEqual(snapshot.track, TrackInfo(title: "Radio", artist: "", album: "", duration: 0))
    }

    func testUnknownStateAndNilUserInfoAreStopped() {
        let unknown = PlayerInfoParser.parse(info("Fast Forwarding?", fullTrack))
        XCTAssertEqual(unknown, PlayerSnapshot(status: .stopped, track: nil))
        XCTAssertEqual(PlayerInfoParser.parse(nil), PlayerSnapshot(status: .stopped, track: nil))
    }

    func testTotalTimeAsDoubleOrNSNumber() {
        var asDouble = fullTrack
        asDouble["Total Time"] = 223_000.0
        XCTAssertEqual(PlayerInfoParser.parse(info("Playing", asDouble)).track?.duration, 223)

        var asNumber = fullTrack
        asNumber["Total Time"] = NSNumber(value: 223_000)
        XCTAssertEqual(PlayerInfoParser.parse(info("Playing", asNumber)).track?.duration, 223)
    }

    // MARK: - Spotify

    private let spotifyTrack: [AnyHashable: Any] = [
        "Name": "Song", "Artist": "Band", "Album": "LP", "Duration": 331_560, "Playback Position": 59.5,
    ]

    func testSpotifyDurationIsInMilliseconds() {
        let snapshot = PlayerInfoParser.parse(info("Playing", spotifyTrack), from: .spotify)
        XCTAssertEqual(snapshot.status, .playing)
        XCTAssertEqual(snapshot.track, TrackInfo(title: "Song", artist: "Band", album: "LP", duration: 331.56))
    }

    func testSpotifyIgnoresMusicsDurationKey() {
        let snapshot = PlayerInfoParser.parse(info("Playing", fullTrack), from: .spotify)
        XCTAssertEqual(snapshot.track?.duration, 0)
    }

    func testMusicIgnoresSpotifysDurationKey() {
        XCTAssertEqual(PlayerInfoParser.parse(info("Playing", spotifyTrack)).track?.duration, 0)
    }

    func testSpotifyPausedAndStopped() {
        XCTAssertEqual(PlayerInfoParser.parse(info("Paused", spotifyTrack), from: .spotify).status, .paused)
        XCTAssertEqual(
            PlayerInfoParser.parse(info("Stopped", spotifyTrack), from: .spotify),
            PlayerSnapshot(status: .stopped, track: nil)
        )
    }
}
