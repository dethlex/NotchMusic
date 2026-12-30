import AppKit

@main
enum NotchMusicMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: MusicController?
    private var windowController: NotchWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Unit tests are hosted by the app; they must not create the panel or touch Music.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }

        let catalogue = ITunesArtworkClient()
        let controller = MusicController(
            bridge: AppleScriptMusicBridge(), spotify: SpotifyBridge(isRunning: { Self.isRunning(.spotify) }),
            artworkProvider: catalogue, songPages: catalogue, isRunning: Self.isRunning, defaults: .standard
        )
        let lyrics = LyricsStore(provider: LRCLIBClient())
        lyrics.follow(controller.state)
        let announcer = TrackAnnouncer()
        announcer.follow(controller.state)
        let equalizer = LiveEqualizer(makeTap: Self.audioTapFactory())
        equalizer.follow(controller.state)
        let windowController = NotchWindowController(
            model: NotchViewModel(controller: controller, lyrics: lyrics, announcer: announcer, equalizer: equalizer)
        )
        windowController.start()
        controller.start()

        self.controller = controller
        self.windowController = windowController
    }

    nonisolated private static func isRunning(_ source: PlayerSource) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: source.bundleID).isEmpty
    }

    private static func audioTapFactory() -> ((PlayerSource) -> AudioTap)? {
        guard #available(macOS 14.2, *) else { return nil }
        return { PlayerAudioTap(bundleID: $0.bundleID) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        windowController?.stop()
        controller?.stop()
    }
}
