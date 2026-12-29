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

        let controller = MusicController(
            bridge: AppleScriptMusicBridge(), artworkProvider: ITunesArtworkClient(),
            isMusicRunning: {
                !NSRunningApplication.runningApplications(withBundleIdentifier: MusicController.musicBundleID).isEmpty
            }
        )
        let lyrics = LyricsStore(provider: LRCLIBClient())
        lyrics.follow(controller.state)
        let announcer = TrackAnnouncer()
        announcer.follow(controller.state)
        let windowController = NotchWindowController(
            model: NotchViewModel(controller: controller, lyrics: lyrics, announcer: announcer)
        )
        windowController.start()
        controller.start()

        self.controller = controller
        self.windowController = windowController
    }

    func applicationWillTerminate(_ notification: Notification) {
        windowController?.stop()
        controller?.stop()
    }
}
