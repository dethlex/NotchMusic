import AppKit

@MainActor
final class PlayerState: ObservableObject {
    /// The player everything below is about.
    @Published var source: PlayerSource = .music
    @Published var status: PlaybackStatus = .notRunning
    @Published var track: TrackInfo?
    @Published var clock: PlaybackClock?
    @Published var artwork: NSImage? {
        didSet { if let artwork { tint = ArtworkTint.color(of: artwork) } }
    }
    /// Accent colour of the artwork for the equalizer; nil is white. It outlives the artwork while the next
    /// track's picture loads, so the bars do not flash white between tracks.
    @Published var tint: NSColor?
    /// nil hides the star: Music has not said, or the track cannot be a favorite.
    @Published var isFavorite: Bool?
}
