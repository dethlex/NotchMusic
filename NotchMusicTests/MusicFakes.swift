import XCTest
@testable import NotchMusic

@MainActor
final class FakeMusicBridge: MusicBridge {
    var live: Result<LiveSnapshot, MusicBridgeError> = .failure(.failed("unset"))
    var artwork: Data? = TestImages.png(side: 8)
    /// Replies for successive fetchArtwork calls; falls back to `artwork` when empty.
    var artworkQueue: [Data?] = []
    var streamed = false
    var onFetchLive: (() async -> Void)?
    var onFetchArtwork: (() async -> Void)?
    private(set) var calls: [String] = []

    func count(_ name: String) -> Int { calls.filter { $0 == name }.count }

    func fetchLive() async throws -> LiveSnapshot {
        calls.append("fetchLive")
        await onFetchLive?()
        return try live.get()
    }

    func fetchArtwork() async throws -> MusicArtwork {
        calls.append("fetchArtwork")
        let hook = onFetchArtwork
        onFetchArtwork = nil
        await hook?()
        return MusicArtwork(data: artworkQueue.isEmpty ? artwork : artworkQueue.removeFirst(), isStreamed: streamed)
    }

    var onCommand: (() async -> Void)?
    var commandError: MusicBridgeError?

    private func command(_ name: String) async throws {
        calls.append(name)
        await onCommand?()
        if let commandError { throw commandError }
    }

    func playPause() async throws { try await command("playPause") }
    func nextTrack() async throws { try await command("nextTrack") }
    func backTrack() async throws { try await command("backTrack") }
    func setPosition(_ seconds: TimeInterval) async throws { try await command("setPosition(\(Int(seconds)))") }
    func setFavorite(_ favorite: Bool) async throws { try await command("setFavorite(\(favorite))") }
    func revealTrack() async throws { try await command("revealTrack") }

    var link: URL?

    func trackLink() async throws -> URL? {
        calls.append("trackLink")
        return link
    }
}

@MainActor
final class FakeSongPages: SongPageProvider {
    var page: URL?
    var failure: Error?
    var onRequest: (() async -> Void)?
    private(set) var requests: [TrackInfo] = []

    func page(for track: TrackInfo) async throws -> URL? {
        requests.append(track)
        let answer = page
        let hook = onRequest
        onRequest = nil
        await hook?()
        if let failure { throw failure }
        return answer
    }
}

@MainActor
final class FakeArtworkCatalog: ArtworkProvider {
    var artwork: Data?
    var failure: Error?
    var onRequest: (() async -> Void)?
    private(set) var requests: [TrackInfo] = []

    func artwork(for track: TrackInfo) async throws -> Data? {
        requests.append(track)
        let hook = onRequest
        onRequest = nil
        await hook?()
        if let failure { throw failure }
        return artwork
    }
}
