import Foundation

/// Parses the userInfo of the `com.apple.Music.playerInfo` distributed notification.
enum PlayerInfoParser {
    static func parse(_ userInfo: [AnyHashable: Any]?) -> PlayerSnapshot {
        let status: PlaybackStatus
        switch userInfo?["Player State"] as? String {
        case "Playing": status = .playing
        case "Paused": status = .paused
        default: return PlayerSnapshot(status: .stopped, track: nil)
        }

        let milliseconds = (userInfo?["Total Time"] as? NSNumber)?.doubleValue ?? 0
        let track = TrackInfo(
            title: userInfo?["Name"] as? String ?? "",
            artist: userInfo?["Artist"] as? String ?? "",
            album: userInfo?["Album"] as? String ?? "",
            duration: max(0, milliseconds / 1000)
        )
        return PlayerSnapshot(status: status, track: track)
    }
}
