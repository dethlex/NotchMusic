import XCTest
@testable import NotchMusic

private final class FakeTransport: @unchecked Sendable {
    private let lock = NSLock()
    private var sent: [URLRequest] = []
    private var replies: [String: (status: Int, body: String)] = [:]

    var requests: [URLRequest] { lock.withLock { sent } }

    func reply(_ path: String, status: Int = 200, json: Any = [String: Any]()) {
        let body = String(decoding: try! JSONSerialization.data(withJSONObject: json), as: UTF8.self)
        lock.withLock { replies[path] = (status, body) }
    }

    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let url = try XCTUnwrap(request.url)
        let reply = lock.withLock { () -> (status: Int, body: String) in
            sent.append(request)
            return replies[url.path] ?? (404, "{}")
        }
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: nil, headerFields: nil))
        return (Data(reply.body.utf8), response)
    }
}

final class LRCLIBClientTests: XCTestCase {
    private let track = TrackInfo(title: "Song", artist: "Artist", album: "Album", duration: 200.4)
    private var transport: FakeTransport!
    private var client: LRCLIBClient!

    override func setUp() {
        let transport = FakeTransport()
        self.transport = transport
        client = LRCLIBClient { try await transport.send($0) }
    }

    private func query(_ request: URLRequest?) -> [String: String] {
        let items = request?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems ?? []
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }

    private func record(
        duration: Double, synced: String?, instrumental: Bool = false, title: String = "Song", artist: String = "Artist"
    ) -> [String: Any] {
        [
            "id": 1, "trackName": title, "artistName": artist, "duration": duration,
            "instrumental": instrumental, "syncedLyrics": synced as Any? ?? NSNull(),
        ]
    }

    func testGetRequest() throws {
        let request = try XCTUnwrap(LRCLIBClient.getRequest(for: track))
        XCTAssertEqual(request.url?.host, "lrclib.net")
        XCTAssertEqual(request.url?.path, "/api/get")
        XCTAssertEqual(query(request), [
            "track_name": "Song", "artist_name": "Artist", "album_name": "Album", "duration": "200",
        ])
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "NotchMusic/1.0")
    }

    func testSearchRequest() throws {
        let request = try XCTUnwrap(LRCLIBClient.searchRequest(for: track))
        XCTAssertEqual(request.url?.path, "/api/search")
        XCTAssertEqual(query(request), ["track_name": "Song", "artist_name": "Artist"])
    }

    func testQueryEscapesReservedCharacters() throws {
        let odd = TrackInfo(title: "A+B & C", artist: "Группа", album: "", duration: 100)
        let request = try XCTUnwrap(LRCLIBClient.getRequest(for: odd))
        let url = try XCTUnwrap(request.url?.absoluteString)
        XCTAssertTrue(url.contains("track_name=A%2BB%20%26%20C"), url)
        XCTAssertEqual(query(request), ["track_name": "A+B & C", "artist_name": "Группа", "duration": "100"])
    }

    func testNothingIsSentWithoutTitleOrArtist() async throws {
        let nameless = TrackInfo(title: "", artist: "Artist", album: "", duration: 100)
        let anonymous = TrackInfo(title: "Song", artist: "", album: "", duration: 100)
        XCTAssertNil(LRCLIBClient.getRequest(for: nameless))
        let nothing = try await client.syncedLyrics(for: nameless)
        let nothingEither = try await client.syncedLyrics(for: anonymous)
        XCTAssertNil(nothing)
        XCTAssertNil(nothingEither)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testExactMatchWithSyncedLyrics() async throws {
        transport.reply("/api/get", json: record(duration: 200, synced: "[00:01.00] a\n[00:02.00] b"))
        let lyrics = try await client.syncedLyrics(for: track)
        XCTAssertEqual(lyrics?.lines.map(\.text), ["a", "b"])
        XCTAssertEqual(transport.requests.count, 1)
    }

    func testInstrumentalTrackSkipsSearch() async throws {
        transport.reply("/api/get", json: record(duration: 200, synced: nil, instrumental: true))
        let lyrics = try await client.syncedLyrics(for: track)
        XCTAssertNil(lyrics)
        XCTAssertEqual(transport.requests.count, 1)
    }

    func testMissFallsBackToSearchAndPicksClosestDuration() async throws {
        transport.reply("/api/search", json: [
            record(duration: 260, synced: "[00:01.00] other version"),
            record(duration: 202, synced: "[00:01.00] near"),
            record(duration: 201, synced: "[00:01.00] nearest"),
            record(duration: 200, synced: nil),
        ])
        let lyrics = try await client.syncedLyrics(for: track)
        XCTAssertEqual(lyrics?.lines.map(\.text), ["nearest"])
        XCTAssertEqual(transport.requests.map { $0.url?.path }, ["/api/get", "/api/search"])
    }

    func testMatchWithPlainTextOnlyFallsBackToSearch() async throws {
        transport.reply("/api/get", json: record(duration: 200, synced: nil))
        transport.reply("/api/search", json: [record(duration: 200, synced: "[00:01.00] found")])
        let lyrics = try await client.syncedLyrics(for: track)
        XCTAssertEqual(lyrics?.lines.map(\.text), ["found"])
    }

    func testSearchResultsOfAnotherLengthAreNotUsed() async throws {
        transport.reply("/api/search", json: [record(duration: 203, synced: "[00:01.00] live version")])
        let lyrics = try await client.syncedLyrics(for: track)
        XCTAssertNil(lyrics)
    }

    func testFailedLookupStillTriesSearch() async throws {
        transport.reply("/api/get", status: 500)
        transport.reply("/api/search", json: [record(duration: 200, synced: "[00:01.00] found")])
        let lyrics = try await client.syncedLyrics(for: track)
        XCTAssertEqual(lyrics?.lines.map(\.text), ["found"])
    }

    func testSearchResultForAnotherSongIsNotUsed() async throws {
        transport.reply("/api/search", json: [
            record(duration: 200, synced: "[00:01.00] wrong", title: "Other", artist: "Artist"),
            record(duration: 200, synced: "[00:01.00] wrong", title: "Song", artist: "Somebody"),
        ])
        let lyrics = try await client.syncedLyrics(for: track)
        XCTAssertNil(lyrics)
    }

    func testSearchResultWithDecoratedNamesIsUsed() async throws {
        transport.reply("/api/search", json: [
            record(duration: 200, synced: "[00:01.00] found", title: "SONG (Remastered 2011)", artist: "Artist & Friends"),
        ])
        let lyrics = try await client.syncedLyrics(for: track)
        XCTAssertEqual(lyrics?.lines.map(\.text), ["found"])
    }

    func testOddRecordDoesNotSpoilTheSearch() async throws {
        transport.reply("/api/search", json: [
            ["trackName": 7, "duration": "long", "syncedLyrics": ["a"]],
            record(duration: 200, synced: "[00:01.00] found"),
        ])
        let lyrics = try await client.syncedLyrics(for: track)
        XCTAssertEqual(lyrics?.lines.map(\.text), ["found"])
    }

    func testServerErrorIsThrown() async {
        transport.reply("/api/get", status: 500)
        do {
            _ = try await client.syncedLyrics(for: track)
            XCTFail("expected an error")
        } catch {}
    }

    func testFailedSearchIsThrown() async {
        transport.reply("/api/search", status: 429)
        do {
            _ = try await client.syncedLyrics(for: track)
            XCTFail("expected an error")
        } catch {}
    }
}
