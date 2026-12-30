import AppKit
import os

@MainActor
final class MusicController {
    static let activeKey = "activePlayer"
    static let knownKey = "knownPlayers"

    let state = PlayerState()

    private let music: MusicBridge
    private let spotify: MusicBridge?
    private let isRunning: (PlayerSource) -> Bool
    private let defaults: UserDefaults?
    /// Which player the panel shows. It changes hands in `consider` only.
    private var selector: SourceSelector
    /// Players that are being asked whether they should take the panel.
    private var asked: Set<PlayerSource> = []
    /// How many times the panel has changed hands. Whatever was started for an earlier count is out of date,
    /// even when the same player, or the same song in the other one, is shown again.
    private var handovers = 0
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
    /// Brings a player to the front, at the given page if there is one.
    private let openApp: (PlayerSource, URL?) -> Void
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

    /// Without `spotify` only Music is ever looked at. Without `defaults` the shown player is not remembered.
    init(
        bridge: MusicBridge,
        spotify: MusicBridge? = nil,
        artworkProvider: ArtworkProvider? = nil,
        songPages: SongPageProvider? = nil,
        open: @escaping (PlayerSource, URL?) -> Void = MusicController.show,
        isRunning: @escaping (PlayerSource) -> Bool,
        defaults: UserDefaults? = nil,
        now: @escaping () -> Date = Date.init,
        pollInterval: Duration = .seconds(1),
        artworkRetryDelay: Duration = .milliseconds(1500),
        settleInterval: Duration = .milliseconds(120),
        favoriteSettleInterval: Duration = .milliseconds(500)
    ) {
        music = bridge
        self.spotify = spotify
        self.artworkProvider = artworkProvider
        self.songPages = songPages
        openApp = open
        self.isRunning = isRunning
        self.defaults = defaults
        self.now = now
        self.pollInterval = pollInterval
        self.artworkRetryDelay = artworkRetryDelay
        self.settleInterval = settleInterval
        self.favoriteSettleInterval = favoriteSettleInterval
        let remembered = defaults?.string(forKey: Self.activeKey).flatMap(PlayerSource.init) ?? .music
        let known = (defaults?.stringArray(forKey: Self.knownKey) ?? []).compactMap(PlayerSource.init)
        selector = SourceSelector(active: spotify == nil ? .music : remembered, known: Set(known))
        state.source = selector.active
    }

    private var active: PlayerSource { selector.active }
    private var bridge: MusicBridge { bridge(of: active) ?? music }
    private var sources: [PlayerSource] { spotify == nil ? [.music] : PlayerSource.allCases }

    private func bridge(of source: PlayerSource) -> MusicBridge? {
        source == .music ? music : spotify
    }

    private func isPlayerRunning() -> Bool { isRunning(active) }

    func start() {
        let sources = sources
        let playerInfo = PlayerInfoObserver { [weak self] source, snapshot in
            Task { @MainActor in
                self?.log.info("""
                    \(source.rawValue, privacy: .public) notification: \
                    \(String(describing: snapshot.status), privacy: .public)
                    """)
                await self?.handle(snapshot, from: source)
            }
        }
        playerInfo.start(sources)
        playerInfoObserver = playerInfo
        let workspace = NSWorkspace.shared.notificationCenter
        let launched = workspace.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let source = Self.player(in: note, among: sources) else { return }
            Task { @MainActor in await self?.playerDidLaunch(source) }
        }
        let terminated = workspace.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let source = Self.player(in: note, among: sources) else { return }
            Task { @MainActor in await self?.playerDidTerminate(source) }
        }
        observers.append((workspace, launched))
        observers.append((workspace, terminated))
        Task { await started() }
    }

    /// The remembered player is asked first. The other one is asked only if it has answered before, so a
    /// player that merely sits open gets no Apple event and macOS asks for no permission.
    func started() async {
        await playerDidLaunch(active)
        if let candidate = selector.candidateAtLaunch(isRunning: isRunning) { await consider(candidate) }
    }

    func handlePlayerInfo(_ userInfo: [AnyHashable: Any]?, from source: PlayerSource = .music) async {
        await handle(PlayerInfoParser.parse(userInfo, from: source), from: source)
    }

    func playerDidLaunch(_ source: PlayerSource = .music) async {
        guard source == active else {
            if let candidate = selector.launched(source, isRunning: isRunning) { await consider(candidate) }
            return
        }
        guard isPlayerRunning() else { return reset() }
        if state.status == .notRunning { state.status = .stopped }
        await refresh()
    }

    func playerDidTerminate(_ source: PlayerSource = .music) async {
        if source == active { reset() }
        if let candidate = select({ $0.terminated(source, isRunning: isRunning) }) { await consider(candidate) }
    }

    func refresh() async {
        guard isPlayerRunning() else { return reset() }
        let source = active
        let handovers = handovers
        do {
            let live = try await bridge.fetchLive()
            // The other player may have taken the panel while this one was answering.
            guard handovers == self.handovers else { return }
            guard isPlayerRunning() else { return reset() }
            log.debug("live: \(String(describing: live.snapshot.status), privacy: .public) position \(live.position, privacy: .public)")
            _ = select { $0.answered(source, status: live.snapshot.status, isRunning: isRunning) }
            await apply(live.snapshot, position: live.position, isFavorite: live.isFavorite)
        } catch {
            guard handovers == self.handovers else { return }
            await handle(error)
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
        return Task {
            if active == .spotify {
                await loadArtwork(for: track, attempt: 1)
            } else {
                await loadCatalogArtwork(for: track)
            }
        }
    }

    func togglePlayPause() async {
        guard isPlayerRunning() else { return reset() }
        showToggledPlayback()
        await command { try await $0.playPause() }
        await confirmExpectedStatus()
    }

    func toggleFavorite() async {
        guard isPlayerRunning() else { return reset() }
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
        if isPlayerRunning(), let clock = state.clock {
            state.clock = PlaybackClock(position: target, measuredAt: now(), duration: clock.duration, isPlaying: clock.isPlaying)
        }
        await command { try await $0.setPosition(target) }
    }

    func openPlayer() { openApp(active, nil) }

    /// The player comes to the front at once; the song's page in it follows when its address is known.
    @discardableResult
    func openSong() -> Task<Void, Never>? {
        openPlayer()
        songPageTask?.cancel()
        songPageTask = nil
        guard let track = state.track else { return nil }
        let task = Task { await showInPlayer(track) }
        songPageTask = task
        return task
    }

    private func showInPlayer(_ track: TrackInfo) async {
        let source = active
        let handovers = handovers
        var page: URL?
        do {
            // Music's page comes from the catalogue; Spotify names the link of its track itself.
            page = try await source == .music ? songPages?.page(for: track) : bridge.trackLink()
        } catch {
            let failure = error as NSError
            log.error("song page failed: \(failure.domain, privacy: .public) \(failure.code, privacy: .public)")
        }
        // The player may have quit meanwhile, and a link would launch it again.
        guard !Task.isCancelled, handovers == self.handovers, isPlayerRunning() else { return }
        if let page {
            log.info("song page opened")
            return openApp(source, page)
        }
        guard source == .music, track.isSameTrack(as: state.track) else { return }
        do {
            try await bridge.revealTrack()
            log.info("song revealed")
        } catch {
            log.error("song not revealed: \(String(describing: error), privacy: .public)")
        }
    }

    nonisolated private static func show(_ source: PlayerSource, at page: URL?) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.bundleID) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        if let page {
            NSWorkspace.shared.open([page], withApplicationAt: app, configuration: configuration)
        } else {
            NSWorkspace.shared.openApplication(at: app, configuration: configuration)
        }
    }

    func openAutomationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Private

    nonisolated private static func player(in note: Notification, among sources: [PlayerSource]) -> PlayerSource? {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        return sources.first { $0.bundleID == app?.bundleIdentifier }
    }

    private func handle(_ snapshot: PlayerSnapshot, from source: PlayerSource) async {
        guard sources.contains(source) else { return }
        guard source == active else {
            if let candidate = select({ $0.reported(snapshot.status, by: source, isRunning: isRunning) }) {
                await consider(candidate)
            }
            return
        }
        guard isPlayerRunning() else { return reset() }
        // The notification carries no position and says nothing about access, so ask the player when it matters.
        if isExpanded || state.status == .noAccess {
            await refresh()
        } else {
            await apply(snapshot, position: nil)
        }
    }

    /// Asks a player that may have to take the panel. The panel changes only with its answer in hand, so
    /// nothing flickers while the question is out, which can be as long as a permission prompt stays open.
    private func consider(_ candidate: PlayerSource) async {
        guard let bridge = bridge(of: candidate), candidate != active, isRunning(candidate),
              asked.insert(candidate).inserted
        else { return }
        var answer: Result<LiveSnapshot, Error>
        do {
            answer = .success(try await bridge.fetchLive())
        } catch {
            answer = .failure(error)
        }
        // Released before anything is shown: the picture of its track may take long to load, and the next
        // question to this player must not wait for it.
        asked.remove(candidate)
        // It may have quit while it was answering, and nothing will say so a second time.
        if !isRunning(candidate) { answer = .failure(MusicBridgeError.notRunning) }
        switch answer {
        case .success(let live):
            let status = live.snapshot.status
            guard select({ $0.answered(candidate, status: status, isRunning: isRunning) }) else { return }
            activate()
            await apply(live.snapshot, position: live.position, isFavorite: live.isFavorite)
        case .failure(let error):
            let isRefused = error as? MusicBridgeError == .noAccess
            log.info("\(candidate.rawValue, privacy: .public) not shown: \(isRefused ? "no access" : "no answer", privacy: .public)")
            guard select({ $0.failed(candidate, noAccess: isRefused, isRunning: isRunning) }) else { return }
            activate()
            reset()
            state.status = .noAccess
        }
    }

    /// The panel has changed hands: nothing known about the previous player's track applies any more, even if
    /// the new player has the very same song loaded.
    private func activate() {
        log.info("active player: \(self.active.rawValue, privacy: .public)")
        handovers += 1
        state.source = active
        state.clock = nil
        expectedStatus = nil
        forgetFavorite()
        artworkTrack = nil
        catalogWaiting = nil
        songPageTask?.cancel()
        songPageTask = nil
    }

    /// Every change of the selector goes through here, so that what must outlive the app is saved.
    private func select<T>(_ change: (inout SourceSelector) -> T) -> T {
        let before = selector
        let result = change(&selector)
        if let defaults, before.active != selector.active || before.known != selector.known {
            defaults.set(selector.active.rawValue, forKey: Self.activeKey)
            defaults.set(selector.known.map(\.rawValue).sorted(), forKey: Self.knownKey)
        }
        return result
    }

    private func command(_ body: (MusicBridge) async throws -> Void) async {
        guard isPlayerRunning() else { return reset() }
        let handovers = handovers
        do {
            try await body(bridge)
        } catch {
            guard handovers == self.handovers else { return }
            expectedStatus = nil
            expectedFavorite = nil
            await handle(error)
            // What the panel already shows may be wrong now: ask the player what is really going on.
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

        var newTrack: TrackInfo?
        if let track = snapshot.track, !track.isSameTrack(as: artworkTrack) {
            artworkTrack = track
            state.artwork = nil
            newTrack = track
        }
        // The shown player went quiet: one that is playing takes the panel.
        let source = active
        let handovers = handovers
        if let candidate = select({ $0.reported(snapshot.status, by: source, isRunning: isRunning) }) {
            await consider(candidate)
            guard handovers == self.handovers else { return }
        }
        if let newTrack { await loadArtwork(for: newTrack, attempt: 1) }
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
        let source = active
        let handovers = handovers
        // Spotify's picture comes from the network, and without a notch screen there is no panel to show it in.
        if source == .spotify, isCatalogSuspended {
            catalogWaiting = track
            return
        }
        let reply = try? await bridge.fetchArtwork()
        var data = reply?.data
        // Another track may have started, or the other player taken the panel, while this one was answering.
        guard handovers == self.handovers, track.isSameTrack(as: artworkTrack) else { return }
        if source == .music, let fetched = data {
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
                guard let self, handovers == self.handovers, track.isSameTrack(as: self.artworkTrack),
                      self.state.artwork == nil
                else { return }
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
        let handovers = handovers
        guard attempt < Self.artworkAttempts else {
            await loadCatalogArtwork(for: track)
            // No picture anywhere: the colour of the previous track must not stay.
            if handovers == self.handovers, track.isSameTrack(as: artworkTrack), state.artwork == nil {
                state.tint = nil
            }
            return
        }
        let delay = artworkRetryDelay
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, handovers == self.handovers, track.isSameTrack(as: self.artworkTrack),
                  self.isPlayerRunning()
            else { return }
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
        let handovers = handovers
        do {
            let data = try await artworkProvider.artwork(for: track)
            let image = data.flatMap { ArtworkThumbnail.make(from: $0, maxPixel: 256) }
            if catalogAnswers.count >= Self.catalogAnswerLimit { catalogAnswers.removeAll() }
            catalogAnswers.updateValue(image, forKey: key)
            log.info("catalogue artwork: \(data?.count ?? 0, privacy: .public) bytes")
            guard handovers == self.handovers, track.isSameTrack(as: artworkTrack), let image else { return }
            state.artwork = image
        } catch {
            // Only the code: the full description carries the request address, artist and album included.
            let failure = error as NSError
            log.info(
                "catalogue artwork failed: \(failure.domain, privacy: .public) \(failure.code, privacy: .public)"
            )
        }
    }

    private func handle(_ error: Error) async {
        log.error("bridge error: \(String(describing: error), privacy: .public)")
        switch error as? MusicBridgeError {
        case .noAccess:
            reset()
            state.status = .noAccess
            // A refused player holds the panel only while there is no other one to show.
            let source = active
            if let candidate = select({ $0.denied(source, isRunning: isRunning) }) { await consider(candidate) }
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
    private let handler: (PlayerSource, PlayerSnapshot) -> Void

    init(handler: @escaping (PlayerSource, PlayerSnapshot) -> Void) {
        self.handler = handler
    }

    func start(_ sources: [PlayerSource]) {
        for source in sources {
            // By default AppKit holds distributed notifications back once the app has been deactivated.
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(received(_:)), name: source.notification,
                object: nil, suspensionBehavior: .deliverImmediately
            )
        }
    }

    func stop() {
        DistributedNotificationCenter.default().removeObserver(self)
    }

    @objc private func received(_ note: Notification) {
        guard let source = PlayerSource.allCases.first(where: { $0.notification == note.name }) else { return }
        handler(source, PlayerInfoParser.parse(note.userInfo, from: source))
    }
}
