import XCTest
@testable import NotchMusic

private final class PictureServer: @unchecked Sendable {
    private let lock = NSLock()
    private var received: [URLRequest] = []
    var status = 200
    var body = Data([1, 2, 3])

    var requests: [URLRequest] { lock.withLock { received } }

    func answer(_ request: URLRequest) throws -> (Data, URLResponse) {
        lock.withLock { received.append(request) }
        return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

/// Spotify itself is never talked to here: the bridge is always told that it is not running.
final class SpotifyBridgeTests: XCTestCase {
    private var server: PictureServer!
    private var bridge: SpotifyBridge!

    override func setUp() {
        let server = PictureServer()
        self.server = server
        bridge = SpotifyBridge(isRunning: { false }, transport: { try server.answer($0) })
    }

    private func assertNotRunning(_ name: String, _ body: () async throws -> Void) async {
        do {
            try await body()
            XCTFail("\(name) did not throw")
        } catch {
            XCTAssertEqual(error as? MusicBridgeError, .notRunning, name)
        }
    }

    func testNothingIsSentToASpotifyThatIsNotRunning() async throws {
        await assertNotRunning("fetchLive") { _ = try await bridge.fetchLive() }
        await assertNotRunning("fetchArtwork") { _ = try await bridge.fetchArtwork() }
        await assertNotRunning("trackLink") { _ = try await bridge.trackLink() }
        await assertNotRunning("playPause") { try await bridge.playPause() }
        await assertNotRunning("nextTrack") { try await bridge.nextTrack() }
        await assertNotRunning("backTrack") { try await bridge.backTrack() }
        await assertNotRunning("setPosition") { try await bridge.setPosition(12) }
        // Spotify has nothing to script for these two.
        try await bridge.setFavorite(true)
        try await bridge.revealTrack()
        XCTAssertTrue(server.requests.isEmpty)
    }

    func testPictureIsDownloadedWithTheAppsUserAgent() async throws {
        let artwork = try await bridge.artwork(at: "https://i.scdn.co/image/ab67")
        XCTAssertEqual(artwork, MusicArtwork(data: Data([1, 2, 3]), isStreamed: false))
        XCTAssertEqual(server.requests.map(\.url?.absoluteString), ["https://i.scdn.co/image/ab67"])
        XCTAssertEqual(server.requests.first?.value(forHTTPHeaderField: "User-Agent"), "NotchMusic/1.0")
    }

    func testForeignPictureAddressIsNotRequested() async throws {
        let artwork = try await bridge.artwork(at: "https://example.com/image/ab67")
        XCTAssertNil(artwork.data)
        XCTAssertTrue(server.requests.isEmpty)
    }

    func testTrackWithoutAPictureAddressAsksNothing() async throws {
        let none = try await bridge.artwork(at: nil)
        let empty = try await bridge.artwork(at: "")
        XCTAssertNil(none.data)
        XCTAssertNil(empty.data)
        XCTAssertTrue(server.requests.isEmpty)
    }

    func testFailedDownloadIsNoPicture() async throws {
        server.status = 404
        let artwork = try await bridge.artwork(at: "https://i.scdn.co/image/ab67")
        XCTAssertNil(artwork.data)
    }

    func testOversizedAnswerIsNoPicture() async throws {
        server.body = Data(count: 5_000_001)
        let artwork = try await bridge.artwork(at: "https://i.scdn.co/image/ab67")
        XCTAssertNil(artwork.data)
    }
}
