import AppKit
import ServiceManagement

/// The menu behind the gear in the expanded panel.
@MainActor
final class SettingsMenu: NSObject {
    private let menu = NSMenu()
    private let lyrics: LyricsStore
    private let announcer: TrackAnnouncer
    private let equalizer: LiveEqualizer
    private let announceItem = NSMenuItem(
        title: "Announce Track Changes", action: #selector(toggleAnnouncements), keyEquivalent: ""
    )
    private let equalizerItem = NSMenuItem(
        title: "Live Equalizer", action: #selector(toggleEqualizer), keyEquivalent: ""
    )
    private let lyricsItem = NSMenuItem(title: "Show Lyrics", action: #selector(toggleLyrics), keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")

    init(lyrics: LyricsStore, announcer: TrackAnnouncer, equalizer: LiveEqualizer) {
        self.lyrics = lyrics
        self.announcer = announcer
        self.equalizer = equalizer
        super.init()
        lyricsItem.target = self
        menu.addItem(lyricsItem)
        announceItem.target = self
        menu.addItem(announceItem)
        if equalizer.isAvailable {
            equalizerItem.target = self
            menu.addItem(equalizerItem)
        }
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        quit.target = NSApp
        menu.addItem(quit)
    }

    /// Blocks until the menu is dismissed.
    func popUp(at point: NSPoint) {
        lyricsItem.state = lyrics.isEnabled ? .on : .off
        announceItem.state = announcer.isEnabled ? .on : .off
        equalizerItem.state = equalizer.isEnabled ? .on : .off
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.popUp(positioning: nil, at: point, in: nil)
    }

    @objc private func toggleLyrics() {
        lyrics.setEnabled(!lyrics.isEnabled)
    }

    @objc private func toggleAnnouncements() {
        announcer.setEnabled(!announcer.isEnabled)
    }

    @objc private func toggleEqualizer() {
        equalizer.setEnabled(!equalizer.isEnabled)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            NSAlert(error: error).runModal()
        }
    }
}
