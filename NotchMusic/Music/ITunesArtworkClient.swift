import Foundation

protocol ArtworkProvider: Sendable {
    /// nil when there is no picture for the track's album.
    func artwork(for track: TrackInfo) async throws -> Data?
}

protocol SongPageProvider: Sendable {
    /// The song's place on its album page, as a link for the Music app; nil when the catalogue has no such song.
    func page(for track: TrackInfo) async throws -> URL?
}

/// Album artwork and song pages from Apple's public catalogue search, which needs no key or account.
struct ITunesArtworkClient: ArtworkProvider, SongPageProvider {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    enum Failure: Error {
        case status(Int)
    }

    /// The panel never shows the picture larger than this.
    static let pictureSide = 300

    /// Catalogues in the order they are asked; nil is the default one, the American. Some albums are not sold there.
    private static let countries: [String?] = [nil, "GB"]
    /// Someone is waiting for the page, and one that opens much later would only get in the way.
    private static let pageTimeout: TimeInterval = 4

    // Ephemeral: nothing about what was listened to is left in cookies or an on-disk cache.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        return URLSession(configuration: configuration)
    }()

    private let transport: Transport

    init(transport: @escaping Transport) {
        self.transport = transport
    }

    init() {
        self.init { try await Self.session.data(for: $0) }
    }

    func artwork(for track: TrackInfo) async throws -> Data? {
        for country in Self.countries {
            let searches = [
                Self.searchRequest(for: track, country: country), Self.songSearchRequest(for: track, country: country),
            ]
            for search in searches.compactMap({ $0 }) {
                guard let picture = try await bestPicture(search, for: track) else { continue }
                return try await download(picture)
            }
        }
        let listed = try await listedAlbum(of: track) { $0.artworkUrl100.flatMap(Self.pictureURL) }
        guard let listed else { return nil }
        return try await download(listed)
    }

    private func download(_ picture: URL) async throws -> Data? {
        let data = try await send(Self.request(picture))
        return data.isEmpty ? nil : data
    }

    func page(for track: TrackInfo) async throws -> URL? {
        for country in Self.countries {
            guard let search = Self.songSearchRequest(for: track, country: country) else { return nil }
            if let page = try await bestPage(search, for: track) { return page }
        }
        return try await listedAlbum(of: track, timeout: Self.pageTimeout) {
            $0.collectionViewUrl.flatMap { Self.pageURL($0, ofSong: false) }
        }
    }

    /// The search index has holes: an album it never returns can still be in the artist's own list of albums.
    /// The list holds everything the artist released, so only the very same name is taken from it.
    private func listedAlbum(
        of track: TrackInfo, timeout: TimeInterval = 10, _ value: (Record) -> URL?
    ) async throws -> URL? {
        let artist = track.artist.trimmingCharacters(in: .whitespaces)
        let (artistName, albumName) = (LooseName.letters(artist), LooseName.letters(track.album))
        guard !artistName.isEmpty, !albumName.isEmpty,
              let search = Self.searchRequest(term: artist, entity: "musicArtist", country: nil) else { return nil }
        // Several artists can share a name, and one artist can have several records.
        let artists = try await records(search, timeout: timeout)
            .filter { $0.artistName.map(LooseName.letters) == artistName }
            .compactMap(\.artistId)
        guard !artists.isEmpty else { return nil }
        for country in Self.countries {
            guard let list = Self.albumListRequest(artists: artists, country: country) else { return nil }
            let found = try await records(list, timeout: timeout)
                .filter { $0.collectionName.map(LooseName.letters) == albumName }
            if let first = found.lazy.compactMap(value).first { return first }
        }
        return nil
    }

    private func records(_ request: URLRequest, timeout: TimeInterval = 10) async throws -> [Record] {
        var request = request
        request.timeoutInterval = timeout
        return try JSONDecoder().decode(Reply.self, from: try await send(request)).results
    }

    private func bestPage(_ search: URLRequest, for track: TrackInfo) async throws -> URL? {
        try await records(search, timeout: Self.pageTimeout)
            .compactMap { record -> (extra: Int, page: URL)? in
                guard let artist = record.artistName, LooseName.matches(artist, track.artist),
                      let album = record.collectionName, LooseName.matches(album, track.album),
                      let title = record.trackName, LooseName.matches(title, track.title),
                      let page = record.trackViewUrl.flatMap({ Self.pageURL($0, ofSong: true) }) else { return nil }
                return (Self.extra(album, track.album) + Self.extra(title, track.title), page)
            }
            .min { $0.extra < $1.extra }?
            .page
    }

    /// Album and song records both name the artist, the album and its picture.
    private func bestPicture(_ search: URLRequest, for track: TrackInfo) async throws -> URL? {
        try await records(search)
            .compactMap { record -> (extra: Int, picture: URL)? in
                guard let artist = record.artistName, LooseName.matches(artist, track.artist),
                      let album = record.collectionName, LooseName.matches(album, track.album),
                      let picture = record.artworkUrl100.flatMap(Self.pictureURL) else { return nil }
                return (Self.extra(album, track.album), picture)
            }
            .min { $0.extra < $1.extra }?
            .picture
    }

    /// How much longer or shorter one spelling is than the other.
    private static func extra(_ found: String, _ wanted: String) -> Int {
        abs(LooseName.letters(found).count - LooseName.letters(wanted).count)
    }

    static func searchRequest(for track: TrackInfo, country: String? = nil) -> URLRequest? {
        let artist = track.artist.trimmingCharacters(in: .whitespaces)
        let album = track.album.trimmingCharacters(in: .whitespaces)
        guard !artist.isEmpty, !album.isEmpty else { return nil }
        return searchRequest(term: "\(artist) \(album)", entity: "album", country: country)
    }

    /// The album search does not return every album the catalogue has; its songs still name it.
    static func songSearchRequest(for track: TrackInfo, country: String? = nil) -> URLRequest? {
        let artist = track.artist.trimmingCharacters(in: .whitespaces)
        let title = track.title.trimmingCharacters(in: .whitespaces)
        guard !artist.isEmpty, !title.isEmpty,
              !track.album.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return searchRequest(term: "\(artist) \(title)", entity: "song", country: country)
    }

    private static func searchRequest(term: String, entity: String, country: String?) -> URLRequest? {
        catalogueRequest("/search", ["term": term, "media": "music", "entity": entity, "limit": "10"], country: country)
    }

    private static func albumListRequest(artists: [Int], country: String?) -> URLRequest? {
        let ids = artists.map(String.init).joined(separator: ",")
        return catalogueRequest("/lookup", ["id": ids, "entity": "album", "limit": "200"], country: country)
    }

    private static func catalogueRequest(
        _ path: String, _ query: KeyValuePairs<String, String>, country: String?
    ) -> URLRequest? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "itunes.apple.com"
        components.path = path
        components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } + (country.map { [URLQueryItem(name: "country", value: $0)] } ?? [])
        // URLComponents leaves "+" as it is, and servers read it as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url.map(request)
    }

    // MARK: - Private

    private struct Reply: Decodable {
        var results: [Record]
    }

    private struct Record: Decodable {
        var artistName: String?
        var collectionName: String?
        var artworkUrl100: String?
        var trackName: String?
        var trackViewUrl: String?
        var artistId: Int?
        var collectionViewUrl: String?

        enum CodingKeys: CodingKey {
            case artistName, collectionName, artworkUrl100, trackName, trackViewUrl, artistId, collectionViewUrl
        }

        // Field by field: one record with an unexpected value must not spoil the whole answer.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            artistName = try? container.decode(String.self, forKey: .artistName)
            collectionName = try? container.decode(String.self, forKey: .collectionName)
            artworkUrl100 = try? container.decode(String.self, forKey: .artworkUrl100)
            trackName = try? container.decode(String.self, forKey: .trackName)
            trackViewUrl = try? container.decode(String.self, forKey: .trackViewUrl)
            artistId = try? container.decode(Int.self, forKey: .artistId)
            collectionViewUrl = try? container.decode(String.self, forKey: .collectionViewUrl)
        }
    }

    /// The catalogue names a 100 px thumbnail; the last path component is the size to ask for.
    /// The address comes from a reply, so it is followed only to Apple's image servers.
    private static func pictureURL(_ thumbnail: String) -> URL? {
        guard let url = URL(string: thumbnail), url.scheme == "https",
              let host = url.host, host.hasSuffix(".mzstatic.com") else { return nil }
        let format = url.pathExtension.isEmpty ? "jpg" : url.pathExtension
        return url.deletingLastPathComponent().appendingPathComponent("\(pictureSide)x\(pictureSide)bb.\(format)")
    }

    /// The catalogue's web address of an album page, rewritten for the Music app. "i" is the song to show on it.
    private static func pageURL(_ link: String, ofSong: Bool) -> URL? {
        guard var components = URLComponents(string: link), components.scheme == "https",
              components.host == "music.apple.com" else { return nil }
        let song = components.queryItems?.first { $0.name == "i" }
        if ofSong, song == nil { return nil }
        components.scheme = "music"
        components.queryItems = song.map { [$0] }
        return components.url
    }

    private static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("NotchMusic/1.0", forHTTPHeaderField: "User-Agent")
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await transport(request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, status == 200 else {
            throw Failure.status((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        return data
    }
}
