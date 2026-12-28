import Foundation

protocol LyricsProvider: Sendable {
    /// nil when there are no time-synced lyrics for the track.
    func syncedLyrics(for track: TrackInfo) async throws -> SyncedLyrics?
}

/// Time-synced lyrics from lrclib.net, an open service that needs no key or account.
struct LRCLIBClient: LyricsProvider {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    enum Failure: Error {
        case status(Int)
    }

    /// A recording of another length is another version of the song: its timings would not fit.
    static let durationTolerance: TimeInterval = 2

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

    func syncedLyrics(for track: TrackInfo) async throws -> SyncedLyrics? {
        guard let get = Self.getRequest(for: track), let search = Self.searchRequest(for: track) else { return nil }

        var lookupFailure: Error?
        do {
            if let exact: Record = try await send(get) {
                if let lyrics = exact.lyrics { return lyrics }
                if exact.instrumental == true { return nil }
            }
        } catch {
            try Task.checkCancellation()
            lookupFailure = error
        }
        // The exact lookup misses when the album is spelled differently ("… - Single", "Deluxe Edition").
        let found: [Record] = try await send(search) ?? []
        let best = found
            .compactMap { record -> (distance: TimeInterval, lyrics: SyncedLyrics)? in
                guard Self.sameName(record.trackName, track.title), Self.sameName(record.artistName, track.artist),
                      let duration = record.duration, let lyrics = record.lyrics else { return nil }
                return (abs(duration - track.duration), lyrics)
            }
            .filter { $0.distance <= Self.durationTolerance }
            .min { $0.distance < $1.distance }
        if let best { return best.lyrics }
        // "No lyrics" must not be the answer when the lookup itself failed.
        if let lookupFailure { throw lookupFailure }
        return nil
    }

    static func getRequest(for track: TrackInfo) -> URLRequest? {
        guard var items = identity(of: track) else { return nil }
        let album = track.album.trimmingCharacters(in: .whitespaces)
        if !album.isEmpty { items.append(URLQueryItem(name: "album_name", value: album)) }
        if track.duration > 0 {
            items.append(URLQueryItem(name: "duration", value: String(Int(track.duration.rounded()))))
        }
        return request("get", items)
    }

    static func searchRequest(for track: TrackInfo) -> URLRequest? {
        identity(of: track).flatMap { request("search", $0) }
    }

    // MARK: - Private

    private struct Record: Decodable {
        var trackName: String?
        var artistName: String?
        var duration: Double?
        var instrumental: Bool?
        var syncedLyrics: String?

        enum CodingKeys: CodingKey {
            case trackName, artistName, duration, instrumental, syncedLyrics
        }

        // Field by field: one record with an unexpected value must not spoil the whole answer.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            trackName = try? container.decode(String.self, forKey: .trackName)
            artistName = try? container.decode(String.self, forKey: .artistName)
            duration = try? container.decode(Double.self, forKey: .duration)
            instrumental = try? container.decode(Bool.self, forKey: .instrumental)
            syncedLyrics = try? container.decode(String.self, forKey: .syncedLyrics)
        }

        var lyrics: SyncedLyrics? { syncedLyrics.flatMap(SyncedLyrics.init(lrc:)) }
    }

    /// Names are spelled differently across catalogues ("Song (Remastered)", "Artist & Friends"), so one name only
    /// has to contain the other.
    private static func sameName(_ found: String?, _ wanted: String) -> Bool {
        guard let found else { return true }
        let (theirs, ours) = (letters(found), letters(wanted))
        guard !theirs.isEmpty, !ours.isEmpty else { return true }
        return theirs.contains(ours) || ours.contains(theirs)
    }

    private static func letters(_ name: String) -> String {
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        return String(folded.unicodeScalars.filter(CharacterSet.alphanumerics.contains))
    }

    private static func identity(of track: TrackInfo) -> [URLQueryItem]? {
        let title = track.title.trimmingCharacters(in: .whitespaces)
        let artist = track.artist.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty, !artist.isEmpty else { return nil }
        return [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist)]
    }

    private static func request(_ endpoint: String, _ items: [URLQueryItem]) -> URLRequest? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "lrclib.net"
        components.path = "/api/\(endpoint)"
        components.queryItems = items
        // URLComponents leaves "+" as it is, and servers read it as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("NotchMusic/1.0", forHTTPHeaderField: "User-Agent")
        return request
    }

    /// nil when the service has no such record.
    private func send<Reply: Decodable>(_ request: URLRequest) async throws -> Reply? {
        let (data, response) = try await transport(request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return try JSONDecoder().decode(Reply.self, from: data)
        case 404: return nil
        case let status: throw Failure.status(status ?? 0)
        }
    }
}
