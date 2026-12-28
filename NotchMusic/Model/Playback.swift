import Foundation

enum PlaybackStatus: Equatable {
    case notRunning, noAccess, stopped, paused, playing
}

struct TrackInfo: Equatable {
    var title: String
    var artist: String
    var album: String
    /// Seconds; 0 when unknown (radio streams).
    var duration: TimeInterval
}

struct PlayerSnapshot: Equatable {
    var status: PlaybackStatus
    var track: TrackInfo?
}

extension TrackInfo {
    /// Duration is left out: the notification and AppleScript report it with different precision.
    func isSameTrack(as other: TrackInfo?) -> Bool {
        title == other?.title && artist == other?.artist && album == other?.album
    }
}

extension PlaybackStatus {
    /// The collapsed notch keeps the artwork visible while a track is loaded, playing or paused.
    var showsEars: Bool { self == .playing || self == .paused }
}
