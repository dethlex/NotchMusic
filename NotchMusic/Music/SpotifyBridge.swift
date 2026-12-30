import Foundation

private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(SpotifyAddress.allowsRedirect(to: request.url) ? request : nil)
    }
}

/// Talks to Spotify through AppleScript (sources in `SpotifyScripts`) and downloads the picture Spotify names.
final class SpotifyBridge: MusicBridge {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    // Ephemeral: nothing about what was listened to is left in cookies or an on-disk cache.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 20
        return URLSession(configuration: configuration, delegate: RedirectGuard(), delegateQueue: nil)
    }()
    private static let pictureLimit = 5_000_000

    private let runner = AppleScriptRunner(threadName: "local.notchmusic.applescript.spotify")
    private let isRunning: @Sendable () -> Bool
    private let transport: Transport

    init(isRunning: @escaping @Sendable () -> Bool, transport: Transport? = nil) {
        self.isRunning = isRunning
        self.transport = transport ?? { try await Self.session.data(for: $0) }
    }

    func fetchLive() async throws -> LiveSnapshot {
        try await run(SpotifyScripts.live, LiveReply.parse)
    }

    func fetchArtwork() async throws -> MusicArtwork {
        try await artwork(at: addresses().picture)
    }

    /// Spotify's picture belongs to the track it was asked about, so it is never treated as a streamed one.
    func artwork(at address: String?) async throws -> MusicArtwork {
        guard let url = SpotifyAddress.picture(address) else { return MusicArtwork() }
        var request = URLRequest(url: url)
        request.setValue("NotchMusic/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await transport(request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= Self.pictureLimit else {
            return MusicArtwork()
        }
        return MusicArtwork(data: data)
    }

    func trackLink() async throws -> URL? {
        try await SpotifyAddress.track(addresses().link)
    }

    func playPause() async throws { try await command("playpause") }
    func nextTrack() async throws { try await command("next track") }
    func backTrack() async throws { try await command("previous track") }

    func setPosition(_ seconds: TimeInterval) async throws {
        try await command(String(format: "set player position to %.2f", seconds), cache: false)
    }

    // Spotify has neither to script: its star is hidden, and a click opens `trackLink`.
    func setFavorite(_ favorite: Bool) async throws {}
    func revealTrack() async throws {}

    private func addresses() async throws -> (picture: String?, link: String?) {
        try await run(SpotifyScripts.addresses) { reply in
            guard reply.numberOfItems >= 2 else { return (nil, nil) }
            return (reply.atIndex(1)?.stringValue, reply.atIndex(2)?.stringValue)
        }
    }

    private func command(_ command: String, cache: Bool = true) async throws {
        try await run(SpotifyScripts.command(command), cache: cache) { result in
            if result.stringValue == LiveReply.notRunningMarker { throw MusicBridgeError.notRunning }
        }
    }

    /// A script that names Spotify is compiled on its first run, and on a Mac without Spotify the compiler may
    /// stop and ask where the app is. So nothing runs unless Spotify does.
    private func run<T>(
        _ source: String,
        cache: Bool = true,
        _ transform: @escaping (NSAppleEventDescriptor) throws -> T
    ) async throws -> T {
        guard isRunning() else { throw MusicBridgeError.notRunning }
        return try await runner.run(source, cache: cache, transform)
    }
}
