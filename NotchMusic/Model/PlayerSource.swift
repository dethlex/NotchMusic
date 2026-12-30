import Foundation

/// A player the panel can show and control.
enum PlayerSource: String, CaseIterable, Sendable {
    case music, spotify

    var bundleID: String {
        switch self {
        case .music: "com.apple.Music"
        case .spotify: "com.spotify.client"
        }
    }

    var name: String {
        switch self {
        case .music: "Music"
        case .spotify: "Spotify"
        }
    }

    /// The distributed notification the player posts on every change of state or track.
    var notification: Notification.Name {
        switch self {
        case .music: Notification.Name("com.apple.Music.playerInfo")
        case .spotify: Notification.Name("com.spotify.client.PlaybackStateChanged")
        }
    }

    var other: PlayerSource { self == .music ? .spotify : .music }
}
