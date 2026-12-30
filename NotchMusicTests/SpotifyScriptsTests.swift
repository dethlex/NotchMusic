import AppKit
import XCTest
@testable import NotchMusic

final class SpotifyScriptsTests: XCTestCase {
    private let all: [(name: String, source: String)] = [
        ("live", SpotifyScripts.live),
        ("addresses", SpotifyScripts.addresses),
        ("playpause", SpotifyScripts.command("playpause")),
        ("next", SpotifyScripts.command("next track")),
        ("previous", SpotifyScripts.command("previous track")),
        ("seek", SpotifyScripts.command("set player position to 12.50")),
    ]

    func testEveryScriptRefusesToLaunchSpotify() {
        for script in all {
            XCTAssertTrue(script.source.hasPrefix("if application \"Spotify\" is running then"), script.name)
        }
    }

    func testEveryScriptHasATimeout() {
        for script in all {
            XCTAssertTrue(script.source.contains("with timeout of 5 seconds"), script.name)
            XCTAssertTrue(script.source.contains("end timeout"), script.name)
        }
    }

    func testNoScriptTalksToMusic() {
        for script in all {
            XCTAssertFalse(script.source.contains("\"Music\""), script.name)
        }
    }

    func testLiveGivesTheDurationInSeconds() {
        XCTAssertTrue(SpotifyScripts.live.contains("(duration of t) / 1000"))
    }

    /// Inside its `tell` block Spotify takes `count of` for a command of its own and refuses it.
    func testNoScriptCountsInsideSpotify() {
        for script in all {
            XCTAssertFalse(script.source.contains("count of"), script.name)
        }
    }

    func testEveryScriptCompiles() throws {
        // On a Mac without Spotify the compiler would stop and ask where the app is.
        try XCTSkipIf(
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: PlayerSource.spotify.bundleID) == nil,
            "Spotify is not installed"
        )
        for script in all {
            var error: NSDictionary?
            let compiled = NSAppleScript(source: script.source)?.compileAndReturnError(&error)
            XCTAssertEqual(compiled, true, "\(script.name): \(String(describing: error))")
        }
    }
}
