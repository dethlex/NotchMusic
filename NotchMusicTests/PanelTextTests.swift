import XCTest
@testable import NotchMusic

final class PanelTextTests: XCTestCase {
    func testMusicKeepsItsWording() {
        XCTAssertEqual(PanelText.notRunning(.music), "Music is not running")
        XCTAssertEqual(PanelText.open(.music), "Open Music")
        XCTAssertEqual(PanelText.noAccess(.music), "No access to Music")
        XCTAssertEqual(PanelText.showSong(.music), "Show Song in Music")
    }

    func testSpotifyIsNamed() {
        XCTAssertEqual(PanelText.notRunning(.spotify), "Spotify is not running")
        XCTAssertEqual(PanelText.open(.spotify), "Open Spotify")
        XCTAssertEqual(PanelText.noAccess(.spotify), "No access to Spotify")
        XCTAssertEqual(PanelText.showSong(.spotify), "Show Song in Spotify")
    }

    func testPermissionPromptsNameBothPlayers() throws {
        let automation = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "NSAppleEventsUsageDescription") as? String)
        XCTAssertTrue(automation.contains("Music") && automation.contains("Spotify"), automation)
        let audio = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "NSAudioCaptureUsageDescription") as? String)
        XCTAssertTrue(audio.contains("the player it shows"), audio)
    }
}
