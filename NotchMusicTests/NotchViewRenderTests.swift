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
}

/// Renders every panel state to build/render/*.png so the layout can be inspected without a screen capture.
@MainActor
final class NotchViewRenderTests: XCTestCase {
    private let outputDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("build/render")

    private func render(_ name: String, expanded: Bool, configure: (PlayerState) -> Void) throws {
        let controller = MusicController(bridge: SilentBridge(), isMusicRunning: { false })
        configure(controller.state)
        let model = NotchViewModel(controller: controller)
        model.isExpanded = expanded
        model.notchSize = CGSize(width: 185, height: 32)
        model.expandedSize = CGSize(width: 380, height: 142)

        let view = NotchView(model: model, player: controller.state)
            .frame(width: 380, height: 142)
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
        state.artwork = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
            NSColor.systemOrange.setFill()
            rect.fill()
            return true
        }
    }

    func testRendersEveryState() throws {
        try render("collapsed-idle", expanded: false) { _ in }
        try render("collapsed-playing", expanded: false, configure: playing)
        try render("expanded-playing", expanded: true, configure: playing)
        try render("expanded-radio", expanded: true) { state in
            state.status = .paused
            state.track = TrackInfo(title: "Radio", artist: "", album: "", duration: 0)
            state.clock = PlaybackClock(position: 15, measuredAt: Date(), duration: 0, isPlaying: false)
        }
        try render("expanded-stopped", expanded: true) { $0.status = .stopped }
        try render("expanded-not-running", expanded: true) { $0.status = .notRunning }
        try render("expanded-no-access", expanded: true) { $0.status = .noAccess }
    }
}
