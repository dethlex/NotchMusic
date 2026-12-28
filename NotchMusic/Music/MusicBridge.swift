import Foundation

enum MusicBridgeError: Error, Equatable {
    case notRunning, noAccess, failed(String)
}

struct LiveSnapshot: Equatable {
    var snapshot: PlayerSnapshot
    var position: TimeInterval
    /// nil when Music does not say (nothing loaded, a stream).
    var isFavorite: Bool? = nil
}

/// The only door to the Music app. Callers must check that Music is running first.
protocol MusicBridge: Sendable {
    func fetchLive() async throws -> LiveSnapshot
    func fetchArtwork() async throws -> Data?
    func playPause() async throws
    func nextTrack() async throws
    func backTrack() async throws
    func setPosition(_ seconds: TimeInterval) async throws
    func setFavorite(_ favorite: Bool) async throws
}
