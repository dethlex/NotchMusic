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
                let data = try await send(Self.request(picture))
                return data.isEmpty ? nil : data
            }
        }
        return nil
    }

    func page(for track: TrackInfo) async throws -> URL? {
        for country in Self.countries {
            guard var search = Self.songSearchRequest(for: track, country: country) else { return nil }
            // Someone is waiting for the page, and one that opens much later would only get in the way.
            search.timeoutInterval = 4
            if let page = try await bestPage(search, for: track) { return page }
        }
        return nil
    }

    private func bestPage(_ search: URLRequest, for track: TrackInfo) async throws -> URL? {
        let found = try JSONDecoder().decode(Reply.self, from: try await send(search)).results
        return found
            .compactMap { record -> (extra: Int, page: URL)? in
                guard let artist = record.artistName, LooseName.matches(artist, track.artist),
                      let album = record.collectionName, LooseName.matches(album, track.album),
                      let title = record.trackName, LooseName.matches(title, track.title),
                      let page = record.trackViewUrl.flatMap(Self.pageURL) else { return nil }
                return (Self.extra(album, track.album) + Self.extra(title, track.title), page)
            }
            .min { $0.extra < $1.extra }?
            .page
    }

    /// Album and song records both name the artist, the album and its picture.
    private func bestPicture(_ search: URLRequest, for track: TrackInfo) async throws -> URL? {
        let found = try JSONDecoder().decode(Reply.self, from: try await send(search)).results
        return found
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
        var components = URLComponents()
        components.scheme = "https"
        components.host = "itunes.apple.com"
        components.path = "/search"
        components.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: entity),
            URLQueryItem(name: "limit", value: "10"),
        ] + (country.map { [URLQueryItem(name: "country", value: $0)] } ?? [])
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

        enum CodingKeys: CodingKey {
            case artistName, collectionName, artworkUrl100, trackName, trackViewUrl
        }

        // Field by field: one record with an unexpected value must not spoil the whole answer.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            artistName = try? container.decode(String.self, forKey: .artistName)
            collectionName = try? container.decode(String.self, forKey: .collectionName)
            artworkUrl100 = try? container.decode(String.self, forKey: .artworkUrl100)
            trackName = try? container.decode(String.self, forKey: .trackName)
            trackViewUrl = try? container.decode(String.self, forKey: .trackViewUrl)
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

    /// The catalogue's web address of the song, rewritten for the Music app. "i" is the song on the album page.
    private static func pageURL(_ link: String) -> URL? {
        guard var components = URLComponents(string: link), components.scheme == "https",
              components.host == "music.apple.com",
              let song = components.queryItems?.first(where: { $0.name == "i" }) else { return nil }
        components.scheme = "music"
        components.queryItems = [song]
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
