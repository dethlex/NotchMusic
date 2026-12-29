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

/// What Music's scripting interface hands out as the current track's picture.
struct MusicArtwork: Equatable {
    var data: Data?
    /// Played from the Apple Music catalogue, not from the library.
    var isStreamed = false
}

/// The only door to the Music app. Callers must check that Music is running first.
protocol MusicBridge: Sendable {
    func fetchLive() async throws -> LiveSnapshot
    func fetchArtwork() async throws -> MusicArtwork
    func playPause() async throws
    func nextTrack() async throws
    func backTrack() async throws
    func setPosition(_ seconds: TimeInterval) async throws
    func setFavorite(_ favorite: Bool) async throws
    /// Shows the current track in Music's own window.
    func revealTrack() async throws
}
