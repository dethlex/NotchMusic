import AppKit
import ServiceManagement

/// The menu behind the gear in the expanded panel.
@MainActor
final class SettingsMenu: NSObject {
    private let menu = NSMenu()
    private let lyrics: LyricsStore
    private let lyricsItem = NSMenuItem(title: "Показывать текст песни", action: #selector(toggleLyrics), keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Запускать при входе", action: #selector(toggleLogin), keyEquivalent: "")

    init(lyrics: LyricsStore) {
        self.lyrics = lyrics
        super.init()
        lyricsItem.target = self
        menu.addItem(lyricsItem)
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Выйти", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        quit.target = NSApp
        menu.addItem(quit)
    }

    /// Blocks until the menu is dismissed.
    func popUp(at point: NSPoint) {
        lyricsItem.state = lyrics.isEnabled ? .on : .off
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.popUp(positioning: nil, at: point, in: nil)
    }

    @objc private func toggleLyrics() {
        lyrics.setEnabled(!lyrics.isEnabled)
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
