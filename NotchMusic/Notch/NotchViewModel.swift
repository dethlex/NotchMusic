import SwiftUI

@MainActor
final class NotchViewModel: ObservableObject {
    @Published var isExpanded = false
    @Published var notchSize = CGSize(width: 200, height: 32)
    @Published var expandedSize = CGSize(width: NotchGeometry.expandedWidth, height: 32 + NotchGeometry.expandedContentHeight)

    /// Set by the window controller; shows the settings menu under the gear.
    var showSettings: () -> Void = {}

    let player: PlayerState
    let controller: MusicController
    let lyrics: LyricsStore
    let announcer: TrackAnnouncer
    let equalizer: LiveEqualizer

    init(controller: MusicController, lyrics: LyricsStore, announcer: TrackAnnouncer, equalizer: LiveEqualizer) {
        self.controller = controller
        self.player = controller.state
        self.lyrics = lyrics
        self.announcer = announcer
        self.equalizer = equalizer
    }
}
