import XCTest
@testable import NotchMusic

final class MusicScriptsTests: XCTestCase {
    private let all: [(name: String, source: String)] = [
        ("live", MusicScripts.live),
        ("artwork", MusicScripts.artwork),
        ("playpause", MusicScripts.command("playpause")),
        ("seek", MusicScripts.command("set player position to 12.50")),
        ("favorite", MusicScripts.command(MusicScripts.setFavorite(true))),
        ("reveal", MusicScripts.command("reveal current track")),
        ("unfavorite", MusicScripts.command(MusicScripts.setFavorite(false))),
    ]

    func testEveryScriptRefusesToLaunchMusic() {
        for script in all {
            XCTAssertTrue(script.source.hasPrefix("if application \"Music\" is running then"), script.name)
        }
    }

    func testEveryScriptHasATimeout() {
        for script in all {
            XCTAssertTrue(script.source.contains("with timeout of 5 seconds"), script.name)
            XCTAssertTrue(script.source.contains("end timeout"), script.name)
        }
    }

    func testEveryScriptCompiles() {
        for script in all {
            var error: NSDictionary?
            let compiled = NSAppleScript(source: script.source)?.compileAndReturnError(&error)
            XCTAssertEqual(compiled, true, "\(script.name): \(String(describing: error))")
        }
    }
}
