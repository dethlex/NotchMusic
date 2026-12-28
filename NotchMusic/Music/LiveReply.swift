import Foundation

/// Decodes the list returned by the live-state AppleScript:
/// {state, name, artist, album, duration, position, favorited}.
enum LiveReply {
    static let notRunningMarker = "not running"

    static func parse(_ reply: NSAppleEventDescriptor) throws -> LiveSnapshot {
        guard reply.numberOfItems >= 6 else {
            throw reply.atIndex(1)?.stringValue == notRunningMarker
                ? MusicBridgeError.notRunning
                : MusicBridgeError.failed("unexpected reply")
        }
        let status: PlaybackStatus
        switch reply.atIndex(1)?.stringValue {
        case "playing", "fast forwarding", "rewinding": status = .playing
        case "paused": status = .paused
        default: status = .stopped
        }
        guard status != .stopped else {
            return LiveSnapshot(snapshot: PlayerSnapshot(status: .stopped, track: nil), position: 0)
        }
        let track = TrackInfo(
            title: reply.atIndex(2)?.stringValue ?? "",
            artist: reply.atIndex(3)?.stringValue ?? "",
            album: reply.atIndex(4)?.stringValue ?? "",
            duration: max(0, reply.atIndex(5)?.doubleValue ?? 0)
        )
        // A stream reports the flag as well, but setting it does nothing.
        let isFavorite: Bool?
        switch track.duration > 0 ? reply.atIndex(7)?.stringValue : nil {
        case "true": isFavorite = true
        case "false": isFavorite = false
        default: isFavorite = nil
        }
        return LiveSnapshot(
            snapshot: PlayerSnapshot(status: status, track: track),
            position: max(0, reply.atIndex(6)?.doubleValue ?? 0),
            isFavorite: isFavorite
        )
    }
}
