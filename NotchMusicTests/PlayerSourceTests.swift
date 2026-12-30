import XCTest
@testable import NotchMusic

final class PlayerSourceTests: XCTestCase {
    func testBundleIdentifiersNamesAndNotifications() {
        XCTAssertEqual(PlayerSource.music.bundleID, "com.apple.Music")
        XCTAssertEqual(PlayerSource.music.name, "Music")
        XCTAssertEqual(PlayerSource.music.notification.rawValue, "com.apple.Music.playerInfo")
        XCTAssertEqual(PlayerSource.spotify.bundleID, "com.spotify.client")
        XCTAssertEqual(PlayerSource.spotify.name, "Spotify")
        XCTAssertEqual(PlayerSource.spotify.notification.rawValue, "com.spotify.client.PlaybackStateChanged")
    }

    func testOther() {
        XCTAssertEqual(PlayerSource.music.other, .spotify)
        XCTAssertEqual(PlayerSource.spotify.other, .music)
    }
}
