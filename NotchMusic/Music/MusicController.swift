import AppKit
import os

@MainActor
final class MusicController {
    nonisolated static let musicBundleID = "com.apple.Music"

    let state = PlayerState()

    private let bridge: MusicBridge
    private let isMusicRunning: () -> Bool
    private let now: () -> Date
    private let pollInterval: Duration
    private let artworkRetryDelay: Duration
    private let settleInterval: Duration
    private let favoriteSettleInterval: Duration
    private var isExpanded = false
    private var pollTask: Task<Void, Never>?
    private var artworkTrack: TrackInfo?
    /// The last picture Music gave and the track it was for. For a streamed track Music can go on answering
    /// with the picture of an album played earlier; the same bytes under another album name are that left-over.
    private var lastArtwork: (data: Data, track: TrackInfo)?
    private let artworkProvider: ArtworkProvider?
    private let songPages: SongPageProvider?
    /// Brings Music to the front, at the given page if there is one.
    private let openInMusic: (URL?) -> Void
    private var songPageTask: Task<Void, Never>?
    /// What the catalogue said about an album, a missing picture included, so it is asked once per album.
    private var catalogAnswers: [AlbumKey: NSImage?] = [:]
    private var isCatalogSuspended = false
    private var catalogWaiting: TrackInfo?
    /// The status shown ahead of Music after play/pause. For a moment after the command Music still reports the
    /// old state; such answers are ignored until it catches up or `confirmExpectedStatus` gives up.
    private var expectedStatus: PlaybackStatus?
    private static let settleAttempts = 8
    /// The favorite flag shown ahead of Music. For a streamed track Music takes seconds to report a new favorite;
    /// answers that still carry the old flag are ignored until it catches up or `toggleFavorite` gives up.
    private var expectedFavorite: (value: Bool, track: TrackInfo, token: Int)?
    private var favoriteToken = 0
    private static let favoriteSettleAttempts = 12
    /// Music's answer is a moment old when it arrives; a step back smaller than this is that delay, not a seek.
    private static let readingLag: TimeInterval = 0.3
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var playerInfoObserver: PlayerInfoObserver?
    private let log = Logger(subsystem: "local.notchmusic.app", category: "music")

    var isPolling: Bool { pollTask != nil }

    init(
        bridge: MusicBridge,
        artworkProvider: ArtworkProvider? = nil,
        songPages: SongPageProvider? = nil,
        openInMusic: @escaping (URL?) -> Void = MusicController.showMusic,
        isMusicRunning: @escaping () -> Bool,
        now: @escaping () -> Date = Date.init,
        pollInterval: Duration = .seconds(1),
        artworkRetryDelay: Duration = .milliseconds(1500),
        settleInterval: Duration = .milliseconds(120),
        favoriteSettleInterval: Duration = .milliseconds(500)
    ) {
        self.bridge = bridge
        self.artworkProvider = artworkProvider
        self.songPages = songPages
        self.openInMusic = openInMusic
        self.isMusicRunning = isMusicRunning
        self.now = now
        self.pollInterval = pollInterval
        self.artworkRetryDelay = artworkRetryDelay
        self.settleInterval = settleInterval
        self.favoriteSettleInterval = favoriteSettleInterval
    }

    func start() {
        let playerInfo = PlayerInfoObserver { [weak self] snapshot in
            Task { @MainActor in
                self?.log.info("playerInfo notification: \(String(describing: snapshot.status), privacy: .public)")
                await self?.handle(snapshot)
            }
        }
        playerInfo.start()
        playerInfoObserver = playerInfo

        let workspace = NSWorkspace.shared.notificationCenter
        let launched = workspace.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard Self.isMusic(note) else { return }
            Task { @MainActor in await self?.musicDidLaunch() }
        }
        let terminated = workspace.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard Self.isMusic(note) else { return }
            Task { @MainActor in self?.musicDidTerminate() }
        }
        observers.append((workspace, launched))
        observers.append((workspace, terminated))

        Task { await musicDidLaunch() }
    }

    func handlePlayerInfo(_ userInfo: [AnyHashable: Any]?) async {
        await handle(PlayerInfoParser.parse(userInfo))
    }

    func musicDidLaunch() async {
        guard isMusicRunning() else { return reset() }
        if state.status == .notRunning { state.status = .stopped }
        await refresh()
    }

    func musicDidTerminate() {
        reset()
    }

    func refresh() async {
        guard isMusicRunning() else { return reset() }
        do {
            let live = try await bridge.fetchLive()
            guard isMusicRunning() else { return reset() }
            log.debug("live: \(String(describing: live.snapshot.status), privacy: .public) position \(live.position, privacy: .public)")
            await apply(live.snapshot, position: live.position, isFavorite: live.isFavorite)
        } catch {
            handle(error)
        }
    }

    /// The flag changes at once, so a quick open-and-close can never leave polling on.
    /// Returns the refresh started by expanding, if any.
    @discardableResult
    func setExpanded(_ expanded: Bool) -> Task<Void, Never>? {
        isExpanded = expanded
        updatePolling()
        guard expanded else { return nil }
        return Task { await refresh() }
    }

    func stop() {
        playerInfoObserver?.stop()
        playerInfoObserver = nil
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        isExpanded = false
        updatePolling()
    }

    /// While suspended nothing is asked of the catalogue: there is no panel to show the picture in.
    @discardableResult
    func setCatalogSuspended(_ suspended: Bool) -> Task<Void, Never>? {
        isCatalogSuspended = suspended
        guard !suspended, let track = catalogWaiting else { return nil }
        catalogWaiting = nil
        guard track.isSameTrack(as: artworkTrack) else { return nil }
        return Task { await loadCatalogArtwork(for: track) }
    }

    func togglePlayPause() async {
        guard isMusicRunning() else { return reset() }
        showToggledPlayback()
        await command { try await $0.playPause() }
        await confirmExpectedStatus()
    }

    func toggleFavorite() async {
        guard isMusicRunning() else { return reset() }
        guard let track = state.track, let isFavorite = state.isFavorite else { return }
        favoriteToken += 1
        let token = favoriteToken
        expectedFavorite = (!isFavorite, track, token)
        state.isFavorite = !isFavorite
        await command { try await $0.setFavorite(!isFavorite) }

        // A later click owns the expectation from then on.
        for _ in 0..<Self.favoriteSettleAttempts where expectedFavorite?.token == token {
            try? await Task.sleep(for: favoriteSettleInterval)
            await refresh()
        }
        // Music never showed the change: show what it reports.
        if expectedFavorite?.token == token {
            expectedFavorite = nil
            await refresh()
        }
    }

    func next() async { await command { try await $0.nextTrack() } }
    func previous() async { await command { try await $0.backTrack() } }

    func seek(toFraction fraction: Double) async {
        guard let duration = state.track?.duration, duration > 0 else { return }
        let target = min(max(fraction, 0), 1) * duration
        if isMusicRunning(), let clock = state.clock {
            state.clock = PlaybackClock(position: target, measuredAt: now(), duration: clock.duration, isPlaying: clock.isPlaying)
        }
        await command { try await $0.setPosition(target) }
    }

    func openMusic() { openInMusic(nil) }

    /// Music comes to the front at once; the song on its album page follows when the catalogue answers.
    @discardableResult
    func openSong() -> Task<Void, Never>? {
        openMusic()
        songPageTask?.cancel()
        songPageTask = nil
        guard let track = state.track else { return nil }
        let task = Task { await showInMusic(track) }
        songPageTask = task
        return task
    }

    private func showInMusic(_ track: TrackInfo) async {
        var page: URL?
        do {
            page = try await songPages?.page(for: track)
        } catch {
            let failure = error as NSError
            log.error("song page failed: \(failure.domain, privacy: .public) \(failure.code, privacy: .public)")
        }
        // Music may have quit meanwhile, and a link would launch it again.
        guard !Task.isCancelled, isMusicRunning() else { return }
        if let page {
            log.info("song page opened")
            return openInMusic(page)
        }
        guard track.isSameTrack(as: state.track) else { return }
        do {
            try await bridge.revealTrack()
            log.info("song revealed")
        } catch {
            log.error("song not revealed: \(String(describing: error), privacy: .public)")
        }
    }

    nonisolated private static func showMusic(at page: URL?) {
        guard let music = NSWorkspace.shared.urlForApplication(withBundleIdentifier: musicBundleID) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        if let page {
            NSWorkspace.shared.open([page], withApplicationAt: music, configuration: configuration)
        } else {
            NSWorkspace.shared.openApplication(at: music, configuration: configuration)
        }
    }

    func openAutomationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Private

    nonisolated private static func isMusic(_ note: Notification) -> Bool {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        return app?.bundleIdentifier == musicBundleID
    }

    private func handle(_ snapshot: PlayerSnapshot) async {
        guard isMusicRunning() else { return reset() }
        // The notification carries no position and says nothing about access, so ask Music when it matters.
        if isExpanded || state.status == .noAccess {
            await refresh()
        } else {
            await apply(snapshot, position: nil)
        }
    }

    private func command(_ body: (MusicBridge) async throws -> Void) async {
        guard isMusicRunning() else { return reset() }
        do {
            try await body(bridge)
        } catch {
            expectedStatus = nil
            expectedFavorite = nil
            handle(error)
            // What the panel already shows may be wrong now: ask Music what is really going on.
            if case .failed = error as? MusicBridgeError { await refresh() }
            return
        }
        await refresh()
    }

    /// Shows the result of play/pause right away; the refresh after the command confirms or corrects it.
    private func showToggledPlayback() {
        guard let clock = state.clock, state.status == .playing || state.status == .paused else { return }
        let willPlay = state.status != .playing
        expectedStatus = willPlay ? .playing : .paused
        state.status = willPlay ? .playing : .paused
        state.clock = PlaybackClock(
            position: clock.position(at: now()), measuredAt: now(), duration: clock.duration, isPlaying: willPlay
        )
        updatePolling()
    }

    private func confirmExpectedStatus() async {
        for _ in 0..<Self.settleAttempts where expectedStatus != nil {
            try? await Task.sleep(for: settleInterval)
            await refresh()
        }
        // The command changed nothing: show what Music reports.
        if expectedStatus != nil {
            expectedStatus = nil
            await refresh()
        }
    }

    private func apply(_ snapshot: PlayerSnapshot, position: TimeInterval?, isFavorite: Bool? = nil) async {
        if let expected = expectedStatus {
            let isStale = snapshot.status != expected && (snapshot.status == .playing || snapshot.status == .paused)
            if isStale { return }
            // Only an answer fetched from Music settles it: an answer read before the change can still arrive
            // after the notification that announced the change.
            if position != nil || snapshot.status != expected { expectedStatus = nil }
        }
        let previousTrack = state.track
        state.status = snapshot.status
        state.track = snapshot.track

        if let track = snapshot.track {
            let sameTrack = track.isSameTrack(as: previousTrack)
            let carried = sameTrack ? state.clock?.position(at: now()) : nil
            var current = position ?? carried ?? 0
            if let carried, state.clock?.isPlaying == true, snapshot.status == .playing,
               current < carried, carried - current < Self.readingLag {
                current = carried
            }
            state.clock = PlaybackClock(
                position: current,
                measuredAt: now(),
                duration: track.duration,
                isPlaying: snapshot.status == .playing
            )
            if position != nil {
                showFavorite(isFavorite, for: track)
            } else if !sameTrack {
                // The notification says nothing about favorites.
                forgetFavorite()
            }
        } else {
            state.clock = nil
            state.artwork = nil
            state.tint = nil
            artworkTrack = nil
            forgetFavorite()
        }
        updatePolling()

        if let track = snapshot.track, !track.isSameTrack(as: artworkTrack) {
            artworkTrack = track
            state.artwork = nil
            await loadArtwork(for: track, attempt: 1)
        }
    }

    private func showFavorite(_ reported: Bool?, for track: TrackInfo) {
        if let expected = expectedFavorite {
            let isStale = track.isSameTrack(as: expected.track) && reported == !expected.value
            if isStale { return }
            expectedFavorite = nil
        }
        if state.isFavorite != reported { state.isFavorite = reported }
    }

    private func forgetFavorite() {
        expectedFavorite = nil
        if state.isFavorite != nil { state.isFavorite = nil }
    }

    private static let artworkAttempts = 3

    private func loadArtwork(for track: TrackInfo, attempt: Int) async {
        let reply = try? await bridge.fetchArtwork()
        var data = reply?.data
        // Another track may have started while Music was answering.
        guard track.isSameTrack(as: artworkTrack) else { return }
        if let fetched = data {
            if let last = lastArtwork, fetched == last.data, track.album != last.track.album {
                log.info("artwork: left over from another album")
                data = nil
            } else {
                lastArtwork = (fetched, track)
            }
        }
        let isStreamed = reply?.isStreamed == true
        // Music's picture of a streamed track may be the one of an album played before, even one it never
        // handed out, so nothing tells it apart. No picture is better than a wrong one; only a track the
        // catalogue cannot be asked about, such as a radio station, keeps Music's.
        let isInCatalog = isStreamed && artworkProvider != nil && !track.artist.isEmpty && !track.album.isEmpty
        let own = isInCatalog ? nil : data.flatMap { ArtworkThumbnail.make(from: $0, maxPixel: 256) }
        log.info("""
            artwork: \(data?.count ?? 0, privacy: .public) bytes, attempt \(attempt, privacy: .public)\
            \(isStreamed ? ", streamed" : "", privacy: .public)
            """)

        if isStreamed, attempt == 1, artworkProvider != nil, catalogAnswers[AlbumKey(track)] == nil {
            Task { [weak self] in
                await self?.loadCatalogArtwork(for: track)
                guard let self, track.isSameTrack(as: self.artworkTrack), self.state.artwork == nil else { return }
                await self.show(own, isStreamed: true, for: track, attempt: attempt)
            }
            return
        }
        await show(own, isStreamed: isStreamed, for: track, attempt: attempt)
    }

    private func show(_ own: NSImage?, isStreamed: Bool, for track: TrackInfo, attempt: Int) async {
        let known = catalogAnswers[AlbumKey(track)] ?? nil
        state.artwork = isStreamed ? known ?? own : own ?? known
        guard state.artwork == nil else { return }
        // Right after a track change Music may not have the streamed artwork yet.
        guard attempt < Self.artworkAttempts else {
            await loadCatalogArtwork(for: track)
            // No picture anywhere: the colour of the previous track must not stay.
            if track.isSameTrack(as: artworkTrack), state.artwork == nil { state.tint = nil }
            return
        }
        let delay = artworkRetryDelay
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, track.isSameTrack(as: self.artworkTrack), self.isMusicRunning() else { return }
            await self.loadArtwork(for: track, attempt: attempt + 1)
        }
    }

    private struct AlbumKey: Hashable {
        let artist: String
        let album: String

        init(_ track: TrackInfo) {
            artist = track.artist
            album = track.album
        }
    }

    private static let catalogAnswerLimit = 32

    /// Asked once per album; its picture replaces whatever is shown for the track.
    private func loadCatalogArtwork(for track: TrackInfo) async {
        let key = AlbumKey(track)
        guard let artworkProvider, catalogAnswers[key] == nil else { return }
        guard !isCatalogSuspended else {
            catalogWaiting = track
            return
        }
        do {
            let data = try await artworkProvider.artwork(for: track)
            let image = data.flatMap { ArtworkThumbnail.make(from: $0, maxPixel: 256) }
            if catalogAnswers.count >= Self.catalogAnswerLimit { catalogAnswers.removeAll() }
            catalogAnswers.updateValue(image, forKey: key)
            log.info("catalogue artwork: \(data?.count ?? 0, privacy: .public) bytes")
            guard track.isSameTrack(as: artworkTrack), let image else { return }
            state.artwork = image
        } catch {
            // Only the code: the full description carries the request address, artist and album included.
            let failure = error as NSError
            log.info(
                "catalogue artwork failed: \(failure.domain, privacy: .public) \(failure.code, privacy: .public)"
            )
        }
    }

    private func handle(_ error: Error) {
        log.error("bridge error: \(String(describing: error), privacy: .public)")
        switch error as? MusicBridgeError {
        case .noAccess:
            reset()
            state.status = .noAccess
        case .notRunning:
            reset()
        default:
            break
        }
    }

    private func reset() {
        expectedStatus = nil
        state.status = .notRunning
        state.track = nil
        state.clock = nil
        state.artwork = nil
        state.tint = nil
        artworkTrack = nil
        forgetFavorite()
        updatePolling()
    }

    private func updatePolling() {
        let shouldPoll = isExpanded && state.status == .playing
        if shouldPoll, pollTask == nil {
            let interval = pollInterval
            pollTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: interval)
                    guard !Task.isCancelled else { return }
                    await self?.refresh()
                }
            }
        } else if !shouldPoll, let task = pollTask {
            task.cancel()
            pollTask = nil
        }
    }
}

private final class PlayerInfoObserver: NSObject {
    private let handler: (PlayerSnapshot) -> Void

    init(handler: @escaping (PlayerSnapshot) -> Void) {
        self.handler = handler
    }

    func start() {
        // By default AppKit holds distributed notifications back once the app has been deactivated.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(received(_:)), name: Notification.Name("com.apple.Music.playerInfo"),
            object: nil, suspensionBehavior: .deliverImmediately
        )
    }

    func stop() {
        DistributedNotificationCenter.default().removeObserver(self)
    }

    @objc private func received(_ note: Notification) {
        handler(PlayerInfoParser.parse(note.userInfo))
    }
}
