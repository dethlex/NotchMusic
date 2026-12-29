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

    /// Without `entity` the reply answers every search; with `country`, only searches of that catalogue.
    func reply(
        _ path: String, entity: String? = nil, country: String? = nil, status: Int = 200, results: [[String: Any]]
    ) {
        let json: [String: Any] = ["resultCount": results.count, "results": results]
        let key = path + (entity.map { "?entity=" + $0 } ?? "") + (country.map { "@" + $0 } ?? "")
        reply(key, status: status, body: try! JSONSerialization.data(withJSONObject: json))
    }

    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let url = try XCTUnwrap(request.url)
        let reply = lock.withLock { () -> (status: Int, body: Data) in
            sent.append(request)
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            let entity = query?.first { $0.name == "entity" }?.value.map { "?entity=" + $0 } ?? ""
            let country = query?.first { $0.name == "country" }?.value.map { "@" + $0 } ?? ""
            let keys = [entity + country, country, entity, ""].map { url.path + $0 }
            return keys.lazy.compactMap { self.replies[$0] }.first ?? (404, Data())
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
        XCTAssertEqual(transport.requests.count, 5)
    }

    func testPictureIsTakenOnlyFromApple() async throws {
        for host in ["https://example.com", "http://is1-ssl.mzstatic.com", "https://mzstatic.com.example.com"] {
            transport.reply("/search", results: [album("Album", host: host)])
            let found = try await client.artwork(for: track)
            XCTAssertNil(found, host)
        }
        XCTAssertEqual(transport.requests.count, 15)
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

    // MARK: - Song search, for albums the album search does not return

    private func query(of request: URLRequest) throws -> [String: String] {
        let components = try XCTUnwrap(request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) })
        return Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }

    func testSongSearchRequestCarriesArtistAndTitle() throws {
        let request = try XCTUnwrap(ITunesArtworkClient.songSearchRequest(for: track))
        XCTAssertEqual(request.url?.host, "itunes.apple.com")
        XCTAssertEqual(request.url?.path, "/search")
        XCTAssertEqual(try query(of: request), ["term": "Artist Song", "media": "music", "entity": "song", "limit": "10"])
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "NotchMusic/1.0")
    }

    func testAlbumMissingFromTheAlbumSearchIsFoundThroughItsSong() async throws {
        transport.reply("/search", entity: "album", results: [album("Unrelated", artist: "Somebody Else")])
        transport.reply("/search", entity: "song", results: [
            album("Other", picture: "/image/thumb/other/100x100bb.jpg"),
            album("Album", picture: "/image/thumb/wanted/100x100bb.jpg"),
        ])
        transport.reply("/image/thumb/wanted/300x300bb.jpg", body: picture)

        let found = try await client.artwork(for: track)
        XCTAssertEqual(found, picture)
        XCTAssertEqual(transport.requests.count, 3)
        XCTAssertEqual(try query(of: transport.requests[0])["entity"], "album")
        XCTAssertEqual(try query(of: transport.requests[1])["term"], "Artist Song")
        XCTAssertEqual(transport.requests[2].url?.path, "/image/thumb/wanted/300x300bb.jpg")
    }

    func testSongsAreNotSearchedWhenTheAlbumIsFound() async throws {
        transport.reply("/search", entity: "album", results: [album("Album")])
        transport.reply("/image/thumb/a/300x300bb.jpg", body: picture)
        _ = try await client.artwork(for: track)
        XCTAssertEqual(try transport.requests.map { try query(of: $0)["entity"] }, ["album", nil])
    }

    func testSongsOfOtherAlbumsAndArtistsAreSkipped() async throws {
        transport.reply("/search", results: [])
        transport.reply("/search", entity: "song", results: [
            album("Other"),
            album("Album", artist: "Somebody Else"),
        ])
        let found = try await client.artwork(for: track)
        XCTAssertNil(found)
        XCTAssertEqual(transport.requests.count, 5)
    }

    func testSongsAreNotSearchedWithoutATitle() async throws {
        let untitled = TrackInfo(title: " ", artist: "Artist", album: "Album", duration: 200)
        XCTAssertNil(ITunesArtworkClient.songSearchRequest(for: untitled))
        transport.reply("/search", results: [])
        let found = try await client.artwork(for: untitled)
        XCTAssertNil(found)
        XCTAssertEqual(try transport.requests.map { try query(of: $0)["entity"] }, ["album", "album", "musicArtist"])
    }

    func testFailedSongSearchIsAnError() async {
        transport.reply("/search", entity: "album", results: [])
        transport.reply("/search", entity: "song", status: 503, results: [])
        do {
            _ = try await client.artwork(for: track)
            XCTFail("expected an error")
        } catch {}
    }

    // MARK: - Song page

    private func song(
        _ title: String, album: String = "Album", artist: String = "Artist",
        page: String? = "https://music.apple.com/us/album/song/1?i=2&uo=4"
    ) -> [String: Any] {
        var record: [String: Any] = ["trackName": title, "collectionName": album, "artistName": artist]
        record["trackViewUrl"] = page
        return record
    }

    func testPageIsALinkForMusicToTheSongOnItsAlbum() async throws {
        transport.reply("/search", entity: "song", results: [song("Song")])
        let page = try await client.page(for: track)
        XCTAssertEqual(page?.absoluteString, "music://music.apple.com/us/album/song/1?i=2")
        XCTAssertEqual(transport.requests, [ITunesArtworkClient.songSearchRequest(for: track)])
    }

    func testPageIsTakenFromTheClosestTitleOnTheClosestAlbum() async throws {
        transport.reply("/search", results: [
            song("Song", album: "Another", page: "https://music.apple.com/us/album/a/1?i=1"),
            song("Song", artist: "Someone", page: "https://music.apple.com/us/album/a/1?i=2"),
            song("Song (Live)", page: "https://music.apple.com/us/album/a/1?i=3"),
            song("Song", album: "Album (Deluxe)", page: "https://music.apple.com/us/album/a/1?i=4"),
            song("Song", page: "https://music.apple.com/us/album/a/1?i=5"),
        ])
        let page = try await client.page(for: track)
        XCTAssertEqual(page?.query, "i=5")
    }

    func testNoPageForASongTheCatalogueDoesNotHave() async throws {
        transport.reply("/search", results: [song("Other")])
        let page = try await client.page(for: track)
        XCTAssertNil(page)
        XCTAssertEqual(transport.requests.count, 3)
    }

    func testOnlySongLinksToAppleMusicAreFollowed() async throws {
        for link in [
            nil, "http://music.apple.com/us/album/a/1?i=1", "https://music.apple.com.example.com/us/album/a/1?i=1",
            "https://example.com/us/album/a/1?i=1", "https://music.apple.com/us/album/a/1", "file:///etc/hosts?i=1",
        ] {
            transport.reply("/search", results: [song("Song", page: link)])
            let page = try await client.page(for: track)
            XCTAssertNil(page, link ?? "no link")
        }
        XCTAssertEqual(transport.requests.count, 18)
    }

    // MARK: - British catalogue, for albums the American one does not have

    func testAlbumMissingFromTheAmericanCatalogueIsFoundInTheBritishOne() async throws {
        transport.reply("/search", results: [])
        transport.reply("/search", entity: "album", country: "GB", results: [album("Album")])
        transport.reply("/image/thumb/a/300x300bb.jpg", body: picture)

        let found = try await client.artwork(for: track)
        XCTAssertEqual(found, picture)
        let searches = try transport.requests.dropLast().map { try query(of: $0) }
        XCTAssertEqual(searches.map { $0["entity"] }, ["album", "song", "album"])
        XCTAssertEqual(searches.map { $0["country"] }, [nil, nil, "GB"])
        XCTAssertEqual(searches.last, [
            "term": "Artist Album", "media": "music", "entity": "album", "limit": "10", "country": "GB",
        ])
    }

    func testBritishCatalogueIsAlsoSearchedByTheSong() async throws {
        transport.reply("/search", results: [])
        transport.reply("/search", entity: "song", country: "GB", results: [album("Album")])
        transport.reply("/image/thumb/a/300x300bb.jpg", body: picture)
        let found = try await client.artwork(for: track)
        XCTAssertEqual(found, picture)
        XCTAssertEqual(transport.requests.count, 5)
    }

    func testPageMissingFromTheAmericanCatalogueIsFoundInTheBritishOne() async throws {
        transport.reply("/search", results: [])
        transport.reply("/search", entity: "song", country: "GB", results: [
            song("Song", page: "https://music.apple.com/gb/album/song/1?i=2&uo=4"),
        ])
        let page = try await client.page(for: track)
        XCTAssertEqual(page?.absoluteString, "music://music.apple.com/gb/album/song/1?i=2")
        XCTAssertEqual(try transport.requests.map { try query(of: $0)["country"] }, [nil, "GB"])
    }

    func testBritishCatalogueIsNotAskedWhenTheAmericanOneFails() async {
        transport.reply("/search", status: 503)
        _ = try? await client.artwork(for: track)
        _ = try? await client.page(for: track)
        XCTAssertEqual(transport.requests.count, 2)
    }

    // MARK: - The artist's list of albums, for albums no search returns

    private func listed(
        _ name: String, picture: String = "/image/thumb/a/100x100bb.jpg",
        page: String = "https://music.apple.com/us/album/a/1?uo=4"
    ) -> [String: Any] {
        var record = album(name, picture: picture)
        record["collectionViewUrl"] = page
        return record
    }

    private func replyWithArtists(_ artists: [(name: String, id: Int)]) {
        transport.reply("/search", results: [])
        transport.reply("/search", entity: "musicArtist", results: artists.map {
            ["wrapperType": "artist", "artistName": $0.name, "artistId": $0.id]
        })
    }

    func testAlbumNoSearchReturnsIsFoundInTheArtistsList() async throws {
        replyWithArtists([("Artist", 7), ("Artist & Friends", 8), ("ARTIST", 9)])
        transport.reply("/lookup", results: [
            ["wrapperType": "artist", "artistName": "Artist", "artistId": 7],
            listed("Other", picture: "/image/thumb/other/100x100bb.jpg"),
            listed("Album", picture: "/image/thumb/wanted/100x100bb.jpg"),
        ])
        transport.reply("/image/thumb/wanted/300x300bb.jpg", body: picture)

        let found = try await client.artwork(for: track)
        XCTAssertEqual(found, picture)
        guard transport.requests.count == 7 else { return XCTFail("\(transport.requests.count) requests") }
        XCTAssertEqual(try query(of: transport.requests[4]), [
            "term": "Artist", "media": "music", "entity": "musicArtist", "limit": "10",
        ])
        let list = transport.requests[5]
        XCTAssertEqual(list.url?.host, "itunes.apple.com")
        XCTAssertEqual(list.url?.path, "/lookup")
        XCTAssertEqual(try query(of: list), ["id": "7,9", "entity": "album", "limit": "200"])
        XCTAssertEqual(list.value(forHTTPHeaderField: "User-Agent"), "NotchMusic/1.0")
    }

    func testArtistsListIsAlsoReadInTheBritishCatalogue() async throws {
        replyWithArtists([("Artist", 7)])
        transport.reply("/lookup", results: [listed("Other")])
        transport.reply("/lookup", entity: "album", country: "GB", results: [listed("Album")])
        transport.reply("/image/thumb/a/300x300bb.jpg", body: picture)
        let found = try await client.artwork(for: track)
        XCTAssertEqual(found, picture)
    }

    /// The list holds everything the artist released, so a name that merely contains the other proves nothing.
    func testOnlyTheSameAlbumNameIsTakenFromTheList() async throws {
        let short = TrackInfo(title: "Song", artist: "Artist", album: "IV", duration: 200)
        let symbols = TrackInfo(title: "Song", artist: "Artist", album: "÷", duration: 200)
        replyWithArtists([("Artist", 7)])
        transport.reply("/lookup", results: [listed("Live"), listed("?")])
        for track in [short, symbols] {
            let found = try await client.artwork(for: track)
            XCTAssertNil(found, track.album)
            let page = try await client.page(for: track)
            XCTAssertNil(page, track.album)
        }
    }

    func testPageOfASongNoSearchReturnsIsItsAlbum() async throws {
        replyWithArtists([("Artist", 7)])
        transport.reply("/lookup", results: [
            listed("Other", page: "https://music.apple.com/us/album/other/2?uo=4"), listed("Album"),
        ])
        let page = try await client.page(for: track)
        XCTAssertEqual(page?.absoluteString, "music://music.apple.com/us/album/a/1")
    }

    func testAlbumPageIsOpenedOnlyAtAppleMusic() async throws {
        replyWithArtists([("Artist", 7)])
        transport.reply("/lookup", results: [listed("Album", page: "https://example.com/us/album/a/1")])
        let page = try await client.page(for: track)
        XCTAssertNil(page)
    }
}
