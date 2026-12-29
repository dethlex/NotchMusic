import AppKit
import Combine
import notify
import os
import SwiftUI

private final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // AppKit would otherwise push the window below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    // The panel never becomes key, so the first click must already reach the buttons.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class NotchWindowController {
    private static let collapseDelay: TimeInterval = 0.25
    private static let shrinkDelay: TimeInterval = 0.4

    private let model: NotchViewModel
    private var panel: NotchPanel?
    private var geometry: NotchGeometry?
    private var monitors: [Any] = []
    private var screenObserver: NSObjectProtocol?
    private var collapseWork: DispatchWorkItem?
    private var sawPointerEvent = false
    private var lyricsSink: AnyCancellable?
    private let settingsMenu: SettingsMenu
    /// While set, pointer movement neither opens nor closes the panel (a menu is open).
    private var isPinned = false
    private let log = Logger(subsystem: "local.notchmusic.app", category: "notch")

    init(model: NotchViewModel) {
        self.model = model
        settingsMenu = SettingsMenu(lyrics: model.lyrics, announcer: model.announcer, equalizer: model.equalizer)
    }

    func start() {
        model.showSettings = { [weak self] in self?.showSettingsMenu() }
        rebuild()
        // The value is published before it is stored; resizing in between would draw the panel from the old one.
        lyricsSink = model.lyrics.$showsLyrics.receive(on: DispatchQueue.main).sink { [weak self] shows in
            self?.lyricsVisibilityChanged(shows)
        }
        #if DEBUG
        installDebugHooks()
        #endif

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuild() }
        }

        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseUp]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerMoved() }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.pointerMoved() }
            return event
        }) {
            monitors.append(local)
        }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        collapseWork?.cancel()
        collapseWork = nil
        lyricsSink = nil
    }

    private func lyricsVisibilityChanged(_ shows: Bool) {
        guard var geometry, geometry.showsLyrics != shows else { return }
        geometry.showsLyrics = shows
        self.geometry = geometry
        model.expandedSize = geometry.expandedRect.size
        if shows {
            fitPanel()
        } else {
            // Let the panel finish shrinking before the window cuts it off.
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.shrinkDelay) { [weak self] in
                MainActor.assumeIsolated { self?.fitPanel() }
            }
            // The pointer may now be outside the shorter panel without having moved.
            pointerMoved()
        }
    }

    private func fitPanel() {
        guard let geometry else { return }
        panel?.setFrame(geometry.expandedRect, display: true)
    }

    private func rebuild() {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }),
              var geometry = NotchGeometry(metrics: Self.metrics(of: screen)) else {
            self.geometry = nil
            log.info("no screen with a notch, panel hidden")
            model.lyrics.setSuspended(true)
            model.controller.setCatalogSuspended(true)
            model.equalizer.hasNotch = false
            setExpanded(false)
            panel?.orderOut(nil)
            return
        }
        geometry.showsLyrics = model.lyrics.showsLyrics
        self.geometry = geometry
        model.lyrics.setSuspended(false)
        model.controller.setCatalogSuspended(false)
        model.equalizer.hasNotch = true
        model.notchSize = geometry.notchRect.size
        model.expandedSize = geometry.expandedRect.size

        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.setFrame(geometry.expandedRect, display: true)
        panel.orderFrontRegardless()
        log.info("notch \(NSStringFromRect(geometry.notchRect), privacy: .public), panel \(NSStringFromRect(panel.frame), privacy: .public)")
    }

    private static func metrics(of screen: NSScreen) -> ScreenMetrics {
        ScreenMetrics(
            frame: screen.frame,
            safeAreaTop: screen.safeAreaInsets.top,
            auxLeftWidth: screen.auxiliaryTopLeftArea?.width ?? 0,
            auxRightWidth: screen.auxiliaryTopRightArea?.width ?? 0
        )
    }

    private func makePanel() -> NotchPanel {
        let panel = NotchPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

        let hosting = FirstMouseHostingView(rootView: NotchView(
            model: model, player: model.player, lyrics: model.lyrics, announcer: model.announcer
        ))
        hosting.sizingOptions = []
        panel.contentView = hosting
        return panel
    }

    private func pointerMoved() {
        if !sawPointerEvent {
            sawPointerEvent = true
            log.info("pointer events are flowing")
        }
        guard let geometry, !isPinned else { return }
        let cursor = NSEvent.mouseLocation
        let buttonDown = NSEvent.pressedMouseButtons & 1 != 0

        if model.isExpanded {
            // Keep the panel open while the progress bar is being dragged, even outside its bounds.
            if buttonDown || geometry.shouldStayExpanded(cursor: cursor) {
                collapseWork?.cancel()
                collapseWork = nil
            } else if collapseWork == nil {
                let work = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        self?.collapseWork = nil
                        self?.setExpanded(false)
                    }
                }
                collapseWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.collapseDelay, execute: work)
            }
        } else if !buttonDown,
                  geometry.shouldExpand(
                      cursor: cursor, earsVisible: model.player.status.showsEars,
                      isAnnouncing: model.announcer.track != nil
                  ) {
            setExpanded(true)
        }
    }

    private func showSettingsMenu() {
        isPinned = true
        settingsMenu.popUp(at: NSEvent.mouseLocation)
        isPinned = false
        pointerMoved()
    }

    #if DEBUG
    private var debugStatusSink: AnyCancellable?
    private var debugFavoriteSink: AnyCancellable?

    /// Developer hooks, driven from a terminal with `notifyutil -p <name>`: hold the panel open, press play/pause
    /// or the star and dump the panel's real contents to a PNG, so the live app can be checked without screen recording or
    /// moving the pointer.
    private func installDebugHooks() {
        var token: Int32 = 0
        notify_register_dispatch("local.notchmusic.debug.pin", &token, .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isPinned = false
                self.setExpanded(!self.model.isExpanded)
                self.isPinned = self.model.isExpanded
            }
        }
        notify_register_dispatch("local.notchmusic.debug.toggle", &token, .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.model.controller.togglePlayPause() }
            }
        }
        notify_register_dispatch("local.notchmusic.debug.favorite", &token, .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.model.controller.toggleFavorite() }
            }
        }
        debugFavoriteSink = model.player.$isFavorite.sink { [log] favorite in
            log.info("favorite shown: \(String(describing: favorite), privacy: .public)")
        }
        debugStatusSink = model.player.$status.sink { [log] status in
            log.info("status shown: \(String(describing: status), privacy: .public)")
        }
        notify_register_dispatch("local.notchmusic.debug.announce", &token, .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let track = self.model.player.track else { return }
                self.model.announcer.announce(track)
            }
        }
        notify_register_dispatch("local.notchmusic.debug.snapshot", &token, .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.writeDebugSnapshot() }
        }
    }

    private static func bouncingBars(in view: NSView) -> Int {
        let own = (view as? EqualizerBarsView)?.bars.filter { $0.animation(forKey: EqualizerBarsView.animationKey) != nil }
        return view.subviews.reduce(own?.count ?? 0) { $0 + bouncingBars(in: $1) }
    }

    private func writeDebugSnapshot() {
        guard let view = panel?.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds),
              let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        let directory = caches.appendingPathComponent("local.notchmusic.app")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("snapshot.png")
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        log.info("snapshot written, bouncing bars \(Self.bouncingBars(in: view), privacy: .public)")
    }
    #endif

    private func setExpanded(_ expanded: Bool) {
        collapseWork?.cancel()
        collapseWork = nil
        guard model.isExpanded != expanded else { return }
        model.isExpanded = expanded
        log.info("expanded: \(expanded, privacy: .public)")
        panel?.ignoresMouseEvents = !expanded
        model.announcer.isPanelExpanded = expanded
        model.controller.setExpanded(expanded)
    }
}
