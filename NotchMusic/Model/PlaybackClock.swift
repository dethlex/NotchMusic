import Foundation

/// A position measured at a known moment; extrapolates between polls of Music.
struct PlaybackClock: Equatable {
    var position: TimeInterval
    var measuredAt: Date
    var duration: TimeInterval
    var isPlaying: Bool

    func position(at now: Date) -> TimeInterval {
        let elapsed = isPlaying ? max(0, now.timeIntervalSince(measuredAt)) : 0
        let current = max(0, position + elapsed)
        return duration > 0 ? min(current, duration) : current
    }

    func fraction(at now: Date) -> Double {
        guard duration > 0 else { return 0 }
        return position(at: now) / duration
    }
}
