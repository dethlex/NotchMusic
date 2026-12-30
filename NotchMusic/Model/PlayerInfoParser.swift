import Foundation

/// Parses the userInfo of the distributed notification a player posts on every change (`PlayerSource.notification`).
enum PlayerInfoParser {
    static func parse(_ userInfo: [AnyHashable: Any]?, from source: PlayerSource = .music) -> PlayerSnapshot {
        let status: PlaybackStatus
        switch userInfo?["Player State"] as? String {
        case "Playing": status = .playing
        case "Paused": status = .paused
        default: return PlayerSnapshot(status: .stopped, track: nil)
        }

        // Both players count the length in milliseconds, under different names.
        let durationKey = source == .music ? "Total Time" : "Duration"
        let milliseconds = (userInfo?[durationKey] as? NSNumber)?.doubleValue ?? 0
        let track = TrackInfo(
            title: userInfo?["Name"] as? String ?? "",
            artist: userInfo?["Artist"] as? String ?? "",
            album: userInfo?["Album"] as? String ?? "",
            duration: max(0, milliseconds / 1000)
        )
        return PlayerSnapshot(status: status, track: track)
    }
}
