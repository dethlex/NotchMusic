import Foundation

/// Talks to Music through AppleScript (sources in `MusicScripts`).
final class AppleScriptMusicBridge: MusicBridge {
    private let runner = AppleScriptRunner(threadName: "local.notchmusic.applescript")

    func fetchLive() async throws -> LiveSnapshot {
        try await runner.run(MusicScripts.live, LiveReply.parse)
    }

    func fetchArtwork() async throws -> MusicArtwork {
        try await runner.run(MusicScripts.artwork, ArtworkReply.parse)
    }

    func playPause() async throws { try await command("playpause") }
    func nextTrack() async throws { try await command("next track") }
    func backTrack() async throws { try await command("back track") }
    func revealTrack() async throws { try await command("reveal current track") }
    func trackLink() async throws -> URL? { nil }

    func setPosition(_ seconds: TimeInterval) async throws {
        try await command(String(format: "set player position to %.2f", seconds), cache: false)
    }

    func setFavorite(_ favorite: Bool) async throws {
        try await command(MusicScripts.setFavorite(favorite))
    }

    private func command(_ command: String, cache: Bool = true) async throws {
        try await runner.run(MusicScripts.command(command), cache: cache) { result in
            if result.stringValue == LiveReply.notRunningMarker { throw MusicBridgeError.notRunning }
        }
    }
}
