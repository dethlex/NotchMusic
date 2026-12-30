import SwiftUI
import XCTest
@testable import NotchMusic

private struct SilentBridge: MusicBridge {
    func fetchLive() async throws -> LiveSnapshot { throw MusicBridgeError.notRunning }
    func fetchArtwork() async throws -> MusicArtwork { MusicArtwork() }
    func playPause() async throws {}
    func nextTrack() async throws {}
    func backTrack() async throws {}
    func setPosition(_ seconds: TimeInterval) async throws {}
    func setFavorite(_ favorite: Bool) async throws {}
    func revealTrack() async throws {}
    func trackLink() async throws -> URL? { nil }
}

private struct FixedLyrics: LyricsProvider {
    let lyrics: SyncedLyrics?
    func syncedLyrics(for track: TrackInfo) async throws -> SyncedLyrics? { lyrics }
}

/// Renders every panel state to build/render/*.png so the layout can be inspected without a screen capture.
@MainActor
final class NotchViewRenderTests: XCTestCase {
    private let outputDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("build/render")

    private func render(
        _ name: String, expanded: Bool, lyrics: SyncedLyrics? = nil, isShowcase: Bool = false,
        announcing: Bool = false, configure: (PlayerState) -> Void
    ) async throws {
        let controller = MusicController(bridge: SilentBridge(), isRunning: { _ in false })
        configure(controller.state)
        let suite = "NotchViewRenderTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LyricsStore(provider: FixedLyrics(lyrics: lyrics), defaults: defaults, requestDelay: .zero)
        await store.trackChanged(controller.state.track)?.value
        XCTAssertEqual(store.showsLyrics, lyrics != nil)

        let height = 142 + (store.showsLyrics ? NotchGeometry.lyricsHeight : 0)
        let announcer = TrackAnnouncer(defaults: defaults, duration: .seconds(60))
        if announcing, let track = controller.state.track { announcer.announce(track) }
        defer { announcer.dismiss() }
        let model = NotchViewModel(
            controller: controller, lyrics: store, announcer: announcer,
            equalizer: LiveEqualizer(defaults: defaults, makeTap: nil)
        )
        model.isExpanded = expanded
        model.notchSize = CGSize(width: 185, height: 32)
        model.expandedSize = CGSize(width: 380, height: height)

        let view = NotchView(model: model, player: controller.state, lyrics: store, announcer: announcer)
            .frame(width: 380, height: height)
            .background(isShowcase ? Color.clear : Color(white: 0.55))
            // Stand-in for the hardware notch, to see what it would cover; the showcase paints it as it looks.
            .overlay(alignment: .top) {
                (isShowcase ? Color.black : Color(red: 0.25, green: 0.1, blue: 0.1)).frame(width: 185, height: 32)
            }
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.nsImage)
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        let png = try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))

        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        try png.write(to: outputDirectory.appendingPathComponent("\(name).png"))
    }

    private func playing(_ state: PlayerState) {
        state.status = .playing
        state.track = TrackInfo(
            title: "A very long track title that does not fit on a single line",
            artist: "Artist", album: "Album", duration: 223
        )
        state.clock = PlaybackClock(position: 72, measuredAt: Date(), duration: 223, isPlaying: false)
        state.isFavorite = false
        state.artwork = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
            NSColor.systemOrange.setFill()
            rect.fill()
            return true
        }
    }

    /// The picture for the README: an invented track on a transparent backdrop.
    func testRendersShowcase() async throws {
        let lyrics = SyncedLyrics(lrc: """
        [01:05.00] Streetlights fade behind the rain
        [01:10.00] We keep on driving through the night
        [01:20.00] Until the morning finds us
        """)
        try await render("showcase", expanded: true, lyrics: XCTUnwrap(lyrics), isShowcase: true) { state in
            state.status = .playing
            state.track = TrackInfo(title: "Midnight Drive", artist: "Harbor Lanes", album: "First Light", duration: 223)
            state.clock = PlaybackClock(position: 72, measuredAt: Date(), duration: 223, isPlaying: false)
            state.isFavorite = true
            state.artwork = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
                NSGradient(colors: [.systemIndigo, .systemPink, .systemOrange])?.draw(in: rect, angle: -60)
                return true
            }
        }
    }

    func testRendersEveryState() async throws {
        try await render("collapsed-idle", expanded: false) { _ in }
        try await render("collapsed-playing", expanded: false, configure: playing)
        try await render("collapsed-announcement-long", expanded: false, announcing: true, configure: playing)
        try await render("collapsed-announcement", expanded: false, announcing: true) { state in
            self.playing(state)
            state.track = TrackInfo(title: "Midnight Drive", artist: "Harbor Lanes", album: "First Light", duration: 223)
        }
        try await render("collapsed-announcement-stopped", expanded: false, announcing: true) { state in
            self.playing(state)
            state.status = .stopped
        }
        try await render("expanded-playing", expanded: true, configure: playing)
        try await render("expanded-favorite", expanded: true) { state in
            self.playing(state)
            state.isFavorite = true
        }
        let lyrics = SyncedLyrics(lrc: """
        [01:05.00] The previous line of the lyrics
        [01:10.00] The current line, the one being sung right now, and it is wider than the panel
        [01:20.00] The next line
        """)
        try await render("expanded-lyrics", expanded: true, lyrics: XCTUnwrap(lyrics), configure: playing)
        let endless = SyncedLyrics(lrc: "[01:10.00] This line does not fit even when scaled down, because it simply goes on for far too long to be shown")
        try await render("expanded-lyrics-endless", expanded: true, lyrics: XCTUnwrap(endless), configure: playing)
        try await render("expanded-lyrics-intro", expanded: true, lyrics: SyncedLyrics(lrc: "[02:00.00] The first line"), configure: playing)
        try await render("expanded-radio", expanded: true) { state in
            state.status = .paused
            state.track = TrackInfo(title: "Radio", artist: "", album: "", duration: 0)
            state.clock = PlaybackClock(position: 15, measuredAt: Date(), duration: 0, isPlaying: false)
        }
        try await render("expanded-stopped", expanded: true) { $0.status = .stopped }
        try await render("expanded-not-running", expanded: true) { $0.status = .notRunning }
        try await render("expanded-no-access", expanded: true) { $0.status = .noAccess }
    }

    func testRendersSpotifyStates() async throws {
        try await render("spotify-not-running", expanded: true) { state in
            state.source = .spotify
            state.status = .notRunning
        }
        try await render("spotify-no-access", expanded: true) { state in
            state.source = .spotify
            state.status = .noAccess
        }
        try await render("spotify-playing", expanded: true) { state in
            self.playing(state)
            state.source = .spotify
            state.isFavorite = nil
        }
    }
}
