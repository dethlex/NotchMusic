import AppKit

@MainActor
final class PlayerState: ObservableObject {
    @Published var status: PlaybackStatus = .notRunning
    @Published var track: TrackInfo?
    @Published var clock: PlaybackClock?
    @Published var artwork: NSImage?
    /// nil hides the star: Music has not said, or the track cannot be a favorite.
    @Published var isFavorite: Bool?
}
