import XCTest
@testable import NotchMusic

final class SpotifyAddressTests: XCTestCase {
    func testPictureOnSpotifysImageServersIsAccepted() {
        XCTAssertEqual(
            SpotifyAddress.picture("https://i.scdn.co/image/ab67616d0000b273")?.absoluteString,
            "https://i.scdn.co/image/ab67616d0000b273"
        )
        XCTAssertNotNil(SpotifyAddress.picture("https://mosaic.scdn.co/640/ab67"))
        XCTAssertNotNil(SpotifyAddress.picture("https://image-cdn-ak.spotifycdn.com/image/ab67"))
    }

    func testPictureElsewhereIsRefused() {
        for address in [
            "http://i.scdn.co/image/ab67", "https://i.scdn.co.example.com/image/ab67",
            "https://example.com/i.scdn.co/image", "https://i.scdn.co@example.com/image", "https://scdn.co.example/x",
            "file:///tmp/picture.png", "spotify:image:ab67", "",
        ] {
            XCTAssertNil(SpotifyAddress.picture(address), address)
        }
        XCTAssertNil(SpotifyAddress.picture(nil))
    }

    func testTrackLinkIsAccepted() {
        XCTAssertEqual(
            SpotifyAddress.track("spotify:track:3DwQ7abcXYZ0123456789a")?.absoluteString,
            "spotify:track:3DwQ7abcXYZ0123456789a"
        )
    }

    func testOtherLinksAreRefused() {
        for link in [
            "spotify:local:Band:LP:Song:223", "spotify:episode:3DwQ7abc", "spotify:track:", "spotify:track:../x",
            "spotify:track:abc?x=1", "spotify:track:abc\n", "https://open.spotify.com/track/3DwQ7abc",
            "music://music.apple.com/us/album/lp/1", "",
        ] {
            XCTAssertNil(SpotifyAddress.track(link), link)
        }
        XCTAssertNil(SpotifyAddress.track(nil))
    }

    func testRedirectsStayOnSpotifysImageServers() {
        XCTAssertTrue(SpotifyAddress.allowsRedirect(to: URL(string: "https://i2.scdn.co/image/abc")))
        XCTAssertTrue(SpotifyAddress.allowsRedirect(to: URL(string: "https://mosaic.spotifycdn.com/x")))
        XCTAssertFalse(SpotifyAddress.allowsRedirect(to: URL(string: "https://example.com/image/abc")))
        XCTAssertFalse(SpotifyAddress.allowsRedirect(to: URL(string: "http://i.scdn.co/image/abc")))
        XCTAssertFalse(SpotifyAddress.allowsRedirect(to: nil))
    }
}
