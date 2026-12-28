import Foundation

/// Talks to Music through AppleScript (sources in `MusicScripts`).
final class AppleScriptMusicBridge: MusicBridge, @unchecked Sendable {
    // NSAppleScript is not thread-safe: every script is compiled and executed on this one thread.
    private let thread = SerialThread(name: "local.notchmusic.applescript")
    private var compiled: [String: NSAppleScript] = [:]

    func fetchLive() async throws -> LiveSnapshot {
        try await run(MusicScripts.live, LiveReply.parse)
    }

    func fetchArtwork() async throws -> Data? {
        try await run(MusicScripts.artwork) { result in
            // `missing value` comes back as a type descriptor, not as data.
            guard result.descriptorType != typeType else { return nil }
            let data = result.data
            return data.isEmpty ? nil : data
        }
    }

    func playPause() async throws { try await command("playpause") }
    func nextTrack() async throws { try await command("next track") }
    func backTrack() async throws { try await command("back track") }

    func setPosition(_ seconds: TimeInterval) async throws {
        try await command(String(format: "set player position to %.2f", seconds), cache: false)
    }

    func setFavorite(_ favorite: Bool) async throws {
        try await command(MusicScripts.setFavorite(favorite))
    }

    private func command(_ command: String, cache: Bool = true) async throws {
        try await run(MusicScripts.command(command), cache: cache) { result in
            if result.stringValue == LiveReply.notRunningMarker { throw MusicBridgeError.notRunning }
        }
    }

    private func run<T>(
        _ source: String,
        cache: Bool = true,
        _ transform: @escaping (NSAppleEventDescriptor) throws -> T
    ) async throws -> T {
        try await thread.perform { try transform(self.execute(source, cache: cache)) }
    }

    private func execute(_ source: String, cache: Bool) throws -> NSAppleEventDescriptor {
        let script: NSAppleScript
        if let existing = compiled[source] {
            script = existing
        } else {
            guard let created = NSAppleScript(source: source) else {
                throw MusicBridgeError.failed("script not created")
            }
            if cache { compiled[source] = created }
            script = created
        }

        var errorInfo: NSDictionary?
        let result = script.executeAndReturnError(&errorInfo)
        guard let errorInfo else { return result }

        switch errorInfo[NSAppleScript.errorNumber] as? Int {
        case -1743: throw MusicBridgeError.noAccess
        case -600, -609: throw MusicBridgeError.notRunning
        default: throw MusicBridgeError.failed(errorInfo[NSAppleScript.errorMessage] as? String ?? "unknown error")
        }
    }
}
