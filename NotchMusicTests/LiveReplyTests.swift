import XCTest
@testable import NotchMusic

final class LiveReplyTests: XCTestCase {
    private func reply(_ items: [Any]) -> NSAppleEventDescriptor {
        let list = NSAppleEventDescriptor.list()
        for (index, item) in items.enumerated() {
            let descriptor: NSAppleEventDescriptor
            switch item {
            case let text as String: descriptor = NSAppleEventDescriptor(string: text)
            case let number as Double: descriptor = NSAppleEventDescriptor(double: number)
            default: descriptor = NSAppleEventDescriptor.null()
            }
            list.insert(descriptor, at: index + 1)
        }
        return list
    }

    func testPlayingReply() throws {
        let live = try LiveReply.parse(reply(["playing", "Song", "Band", "LP", 223.5, 72.25]))
        XCTAssertEqual(live.snapshot.status, .playing)
        XCTAssertEqual(live.snapshot.track, TrackInfo(title: "Song", artist: "Band", album: "LP", duration: 223.5))
        XCTAssertEqual(live.position, 72.25)
    }

    func testSeekingStatesCountAsPlaying() throws {
        XCTAssertEqual(try LiveReply.parse(reply(["fast forwarding", "S", "", "", 10.0, 1.0])).snapshot.status, .playing)
        XCTAssertEqual(try LiveReply.parse(reply(["rewinding", "S", "", "", 10.0, 1.0])).snapshot.status, .playing)
    }

    func testPausedKeepsTrack() throws {
        let live = try LiveReply.parse(reply(["paused", "Song", "", "", 0.0, 0.0]))
        XCTAssertEqual(live.snapshot.status, .paused)
        XCTAssertEqual(live.snapshot.track?.title, "Song")
    }

    func testStoppedHasNoTrack() throws {
        let live = try LiveReply.parse(reply(["stopped", "", "", "", 0.0, 0.0]))
        XCTAssertEqual(live, LiveSnapshot(snapshot: PlayerSnapshot(status: .stopped, track: nil), position: 0))
    }

    func testNegativeNumbersAreClamped() throws {
        let live = try LiveReply.parse(reply(["playing", "Song", "", "", -5.0, -1.0]))
        XCTAssertEqual(live.snapshot.track?.duration, 0)
        XCTAssertEqual(live.position, 0)
    }

    func testFavoriteFlag() throws {
        XCTAssertEqual(try LiveReply.parse(reply(["playing", "S", "", "", 10.0, 1.0, "true"])).isFavorite, true)
        XCTAssertEqual(try LiveReply.parse(reply(["paused", "S", "", "", 10.0, 1.0, "false"])).isFavorite, false)
    }

    func testFavoriteIsUnknownWhenMusicDoesNotSay() throws {
        XCTAssertNil(try LiveReply.parse(reply(["playing", "S", "", "", 10.0, 1.0, ""])).isFavorite)
        XCTAssertNil(try LiveReply.parse(reply(["playing", "S", "", "", 10.0, 1.0])).isFavorite)
        XCTAssertNil(try LiveReply.parse(reply(["stopped", "", "", "", 0.0, 0.0, ""])).isFavorite)
    }

    func testStreamHasNoFavoriteFlag() throws {
        XCTAssertNil(try LiveReply.parse(reply(["playing", "Radio", "", "", 0.0, 15.0, "false"])).isFavorite)
    }

    func testNotRunningMarker() {
        XCTAssertThrowsError(try LiveReply.parse(reply([LiveReply.notRunningMarker]))) { error in
            XCTAssertEqual(error as? MusicBridgeError, .notRunning)
        }
    }

    func testShortReplyIsFailure() {
        XCTAssertThrowsError(try LiveReply.parse(reply(["playing", "Song"]))) { error in
            XCTAssertEqual(error as? MusicBridgeError, .failed("unexpected reply"))
        }
    }
}
