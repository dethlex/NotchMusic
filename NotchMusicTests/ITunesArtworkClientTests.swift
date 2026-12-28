import XCTest
@testable import NotchMusic

private final class FakeTransport: @unchecked Sendable {
    private let lock = NSLock()
    private var sent: [URLRequest] = []
    private var replies: [String: (status: Int, body: Data)] = [:]

    var requests: [URLRequest] { lock.withLock { sent } }

    func reply(_ path: String, status: Int = 200, body: Data = Data()) {
        lock.withLock { replies[path] = (status, body) }
    }

    func reply(_ path: String, status: Int = 200, results: [[String: Any]]) {
        let json: [String: Any] = ["resultCount": results.count, "results": results]
        reply(path, status: status, body: try! JSONSerialization.data(withJSONObject: json))
    }

    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let url = try XCTUnwrap(request.url)
        let reply = lock.withLock { () -> (status: Int, body: Data) in
            sent.append(request)
            return replies[url.path] ?? (404, Data())
        }
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: nil, headerFields: nil))
        return (reply.body, response)
    }
}

final class ITunesArtworkClientTests: XCTestCase {
    private let track = TrackInfo(title: "Song", artist: "Artist", album: "Album", duration: 200)
    private let picture = TestImages.png(side: 12)
    private var transport: FakeTransport!
    private var client: ITunesArtworkClient!

    override func setUp() {
        let transport = FakeTransport()
        self.transport = transport
        client = ITunesArtworkClient { try await transport.send($0) }
    }

    private func album(
        _ name: String?, artist: String? = "Artist", picture: String? = "/image/thumb/a/100x100bb.jpg",
        host: String = "https://is1-ssl.mzstatic.com"
    ) -> [String: Any] {
        var record: [String: Any] = ["wrapperType": "collection", "collectionId": 1]
        record["collectionName"] = name
        record["artistName"] = artist
        if let picture { record["artworkUrl100"] = host + picture }
        return record
    }

    func testSearchRequestCarriesOnlyArtistAndAlbum() throws {
        let request = try XCTUnwrap(ITunesArtworkClient.searchRequest(for: track))
        let components = try XCTUnwrap(request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) })
        XCTAssertEqual(components.scheme, "https")
        XCTAssertEqual(components.host, "itunes.apple.com")
        XCTAssertEqual(components.path, "/search")
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(query, ["term": "Artist Album", "media": "music", "entity": "album", "limit": "10"])
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "NotchMusic/1.0")
    }

    func testNothingIsAskedWithoutArtistOrAlbum() async throws {
        for incomplete in [
            TrackInfo(title: "Song", artist: " ", album: "Album", duration: 200),
            TrackInfo(title: "Song", artist: "Artist", album: "", duration: 200),
        ] {
            XCTAssertNil(ITunesArtworkClient.searchRequest(for: incomplete))
            let found = try await client.artwork(for: incomplete)
            XCTAssertNil(found)
        }
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testDownloadsThePictureOfTheMatchingAlbum() async throws {
        transport.reply("/search", results: [
            album("Other", picture: "/image/thumb/other/100x100bb.jpg"),
            album("Album", picture: "/image/thumb/wanted/100x100bb.jpg"),
        ])
        transport.reply("/image/thumb/wanted/300x300bb.jpg", body: picture)

        let found = try await client.artwork(for: track)
        XCTAssertEqual(found, picture)
        let image = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(image.url?.absoluteString, "https://is1-ssl.mzstatic.com/image/thumb/wanted/300x300bb.jpg")
        XCTAssertEqual(image.value(forHTTPHeaderField: "User-Agent"), "NotchMusic/1.0")
        XCTAssertEqual(transport.requests.count, 2)
    }

    func testExactAlbumNameIsPreferredToALongerOne() async throws {
        transport.reply("/search", results: [
            album("Album (Deluxe Edition)", picture: "/image/thumb/deluxe/100x100bb.jpg"),
            album("ALBUM", picture: "/image/thumb/plain/100x100bb.jpg"),
        ])
        transport.reply("/image/thumb/plain/300x300bb.jpg", body: picture)
        let found = try await client.artwork(for: track)
        XCTAssertEqual(found, picture)
    }

    func testAnotherSpellingOfTheAlbumIsAccepted() async throws {
        transport.reply("/search", results: [
            album("Album (Deluxe Edition)", artist: "ARTIST", picture: "/image/thumb/deluxe/100x100bb.jpg"),
        ])
        transport.reply("/image/thumb/deluxe/300x300bb.jpg", body: picture)
        let found = try await client.artwork(for: track)
        XCTAssertEqual(found, picture)
    }

    func testAlbumsOfOtherArtistsAndIncompleteRecordsAreSkipped() async throws {
        transport.reply("/search", results: [
            album("Album", artist: "Somebody Else"),
            album("Album", artist: nil),
            album(nil),
            album("Album", picture: nil),
        ])
        let found = try await client.artwork(for: track)
        XCTAssertNil(found)
        XCTAssertEqual(transport.requests.count, 1)
    }

    func testPictureIsTakenOnlyFromApple() async throws {
        for host in ["https://example.com", "http://is1-ssl.mzstatic.com", "https://mzstatic.com.example.com"] {
            transport.reply("/search", results: [album("Album", host: host)])
            let found = try await client.artwork(for: track)
            XCTAssertNil(found, host)
        }
        XCTAssertEqual(transport.requests.count, 3)
    }

    func testFailedSearchIsAnErrorNotAMissingPicture() async {
        transport.reply("/search", status: 503)
        do {
            _ = try await client.artwork(for: track)
            XCTFail("expected an error")
        } catch {}
    }

    func testFailedDownloadIsAnError() async {
        transport.reply("/search", results: [album("Album")])
        transport.reply("/image/thumb/a/300x300bb.jpg", status: 500)
        do {
            _ = try await client.artwork(for: track)
            XCTFail("expected an error")
        } catch {}
    }

    func testEmptyAnswerMeansNoPicture() async throws {
        transport.reply("/search", results: [])
        let found = try await client.artwork(for: track)
        XCTAssertNil(found)
    }
}
