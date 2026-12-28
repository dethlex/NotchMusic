import SwiftUI
import XCTest
@testable import NotchMusic

private struct SilentBridge: MusicBridge {
    func fetchLive() async throws -> LiveSnapshot { throw MusicBridgeError.notRunning }
    func fetchArtwork() async throws -> Data? { nil }
    func playPause() async throws {}
    func nextTrack() async throws {}
    func backTrack() async throws {}
    func setPosition(_ seconds: TimeInterval) async throws {}
    func setFavorite(_ favorite: Bool) async throws {}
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
        _ name: String, expanded: Bool, lyrics: SyncedLyrics? = nil, configure: (PlayerState) -> Void
    ) async throws {
        let controller = MusicController(bridge: SilentBridge(), isMusicRunning: { false })
        configure(controller.state)
        let suite = "NotchViewRenderTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LyricsStore(provider: FixedLyrics(lyrics: lyrics), defaults: defaults, requestDelay: .zero)
        await store.trackChanged(controller.state.track)?.value
        XCTAssertEqual(store.showsLyrics, lyrics != nil)

        let height = 142 + (store.showsLyrics ? NotchGeometry.lyricsHeight : 0)
        let model = NotchViewModel(controller: controller, lyrics: store)
        model.isExpanded = expanded
        model.notchSize = CGSize(width: 185, height: 32)
        model.expandedSize = CGSize(width: 380, height: height)

        let view = NotchView(model: model, player: controller.state, lyrics: store)
            .frame(width: 380, height: height)
            .background(Color(white: 0.55))
            // Stand-in for the hardware notch, to see what it would cover.
            .overlay(alignment: .top) { Color(red: 0.25, green: 0.1, blue: 0.1).frame(width: 185, height: 32) }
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
            title: "Очень длинное название трека, которое не помещается в одну строку",
            artist: "Исполнитель", album: "Альбом", duration: 223
        )
        state.clock = PlaybackClock(position: 72, measuredAt: Date(), duration: 223, isPlaying: false)
        state.isFavorite = false
        state.artwork = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
            NSColor.systemOrange.setFill()
            rect.fill()
            return true
        }
    }

    func testRendersEveryState() async throws {
        try await render("collapsed-idle", expanded: false) { _ in }
        try await render("collapsed-playing", expanded: false, configure: playing)
        try await render("expanded-playing", expanded: true, configure: playing)
        try await render("expanded-favorite", expanded: true) { state in
            self.playing(state)
            state.isFavorite = true
        }
        let lyrics = SyncedLyrics(lrc: """
        [01:05.00] Предыдущая строка текста
        [01:10.00] Текущая строка, которую сейчас поют, и она длиннее панели
        [01:20.00] Следующая строка
        """)
        try await render("expanded-lyrics", expanded: true, lyrics: XCTUnwrap(lyrics), configure: playing)
        let endless = SyncedLyrics(lrc: "[01:10.00] Эта строка не помещается даже в уменьшенном виде, потому что она слишком длинная")
        try await render("expanded-lyrics-endless", expanded: true, lyrics: XCTUnwrap(endless), configure: playing)
        try await render("expanded-lyrics-intro", expanded: true, lyrics: SyncedLyrics(lrc: "[02:00.00] Первая строка"), configure: playing)
        try await render("expanded-radio", expanded: true) { state in
            state.status = .paused
            state.track = TrackInfo(title: "Radio", artist: "", album: "", duration: 0)
            state.clock = PlaybackClock(position: 15, measuredAt: Date(), duration: 0, isPlaying: false)
        }
        try await render("expanded-stopped", expanded: true) { $0.status = .stopped }
        try await render("expanded-not-running", expanded: true) { $0.status = .notRunning }
        try await render("expanded-no-access", expanded: true) { $0.status = .noAccess }
    }
}
