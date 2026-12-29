import Combine
import XCTest
@testable import NotchMusic

@MainActor
private final class FakeMusicBridge: MusicBridge {
    var live: Result<LiveSnapshot, MusicBridgeError> = .failure(.failed("unset"))
    var artwork: Data? = TestImages.png(side: 8)
    /// Replies for successive fetchArtwork calls; falls back to `artwork` when empty.
    var artworkQueue: [Data?] = []
    var streamed = false
    var onFetchLive: (() async -> Void)?
    var onFetchArtwork: (() async -> Void)?
    private(set) var calls: [String] = []

    func count(_ name: String) -> Int { calls.filter { $0 == name }.count }

    func fetchLive() async throws -> LiveSnapshot {
        calls.append("fetchLive")
        await onFetchLive?()
        return try live.get()
    }

    func fetchArtwork() async throws -> MusicArtwork {
        calls.append("fetchArtwork")
        let hook = onFetchArtwork
        onFetchArtwork = nil
        await hook?()
        return MusicArtwork(data: artworkQueue.isEmpty ? artwork : artworkQueue.removeFirst(), isStreamed: streamed)
    }

    var onCommand: (() async -> Void)?
    var commandError: MusicBridgeError?

    private func command(_ name: String) async throws {
        calls.append(name)
        await onCommand?()
        if let commandError { throw commandError }
    }

    func playPause() async throws { try await command("playPause") }
    func nextTrack() async throws { try await command("nextTrack") }
    func backTrack() async throws { try await command("backTrack") }
    func setPosition(_ seconds: TimeInterval) async throws { try await command("setPosition(\(Int(seconds)))") }
    func setFavorite(_ favorite: Bool) async throws { try await command("setFavorite(\(favorite))") }
    func revealTrack() async throws { try await command("revealTrack") }
}

@MainActor
private final class FakeSongPages: SongPageProvider {
    var page: URL?
    var failure: Error?
    var onRequest: (() async -> Void)?
    private(set) var requests: [TrackInfo] = []

    func page(for track: TrackInfo) async throws -> URL? {
        requests.append(track)
        let answer = page
        let hook = onRequest
        onRequest = nil
        await hook?()
        if let failure { throw failure }
        return answer
    }
}

@MainActor
private final class FakeArtworkCatalog: ArtworkProvider {
    var artwork: Data?
    var failure: Error?
    var onRequest: (() async -> Void)?
    private(set) var requests: [TrackInfo] = []

    func artwork(for track: TrackInfo) async throws -> Data? {
        requests.append(track)
        let hook = onRequest
        onRequest = nil
        await hook?()
        if let failure { throw failure }
        return artwork
    }
}

@MainActor
final class MusicControllerTests: XCTestCase {
    private var bridge: FakeMusicBridge!
    private var catalog: FakeArtworkCatalog!
    private var pages: FakeSongPages!
    /// What Music was asked to show: nil is just its window.
    private var opened: [URL?] = []
    private var running = true
    private var controller: MusicController!
    private let t0 = Date(timeIntervalSinceReferenceDate: 2_000_000)

    override func setUp() async throws {
        bridge = FakeMusicBridge()
        catalog = FakeArtworkCatalog()
        pages = FakeSongPages()
        opened = []
        running = true
        controller = MusicController(
            bridge: bridge, artworkProvider: catalog,
            songPages: pages, openInMusic: { [unowned self] in self.opened.append($0) },
            isMusicRunning: { [unowned self] in self.running }, now: { [t0] in t0 },
            pollInterval: .milliseconds(20), artworkRetryDelay: .milliseconds(20), settleInterval: .milliseconds(10),
            favoriteSettleInterval: .milliseconds(5)
        )
    }

    private func track(_ title: String = "Song", duration: TimeInterval = 223) -> TrackInfo {
        TrackInfo(title: title, artist: "Band", album: "LP", duration: duration)
    }

    private func setLive(
        _ status: PlaybackStatus, _ track: TrackInfo?, position: TimeInterval = 72, favorite: Bool? = false
    ) {
        bridge.live = .success(LiveSnapshot(
            snapshot: PlayerSnapshot(status: status, track: track), position: position, isFavorite: favorite
        ))
    }

    // MARK: - Opening the song

    private let songPage = URL(string: "music://music.apple.com/us/album/lp/1?i=2")!

    func testOpenSongShowsMusicAtOnceThenTheSongOnItsAlbum() async {
        setLive(.playing, track())
        await controller.refresh()
        pages.page = songPage
        var openedBeforeTheAnswer: [URL?] = []
        pages.onRequest = { [unowned self] in openedBeforeTheAnswer = self.opened }

        await controller.openSong()?.value
        XCTAssertEqual(openedBeforeTheAnswer, [nil])
        XCTAssertEqual(opened, [nil, songPage])
        XCTAssertEqual(pages.requests, [track()])
        XCTAssertEqual(bridge.count("revealTrack"), 0)
    }

    func testSongMissingFromTheCatalogueIsRevealedInTheLibrary() async {
        setLive(.playing, track())
        await controller.refresh()
        await controller.openSong()?.value
        XCTAssertEqual(opened, [nil])
        XCTAssertEqual(bridge.count("revealTrack"), 1)
    }

    func testSongIsRevealedWhenTheCatalogueFails() async {
        setLive(.playing, track())
        await controller.refresh()
        pages.failure = URLError(.notConnectedToInternet)
        await controller.openSong()?.value
        XCTAssertEqual(opened, [nil])
        XCTAssertEqual(bridge.count("revealTrack"), 1)
    }

    func testFailedRevealLeavesThePanelAsItWas() async {
        setLive(.playing, track())
        await controller.refresh()
        bridge.commandError = .failed("not in the library")
        await controller.openSong()?.value
        XCTAssertEqual(bridge.count("revealTrack"), 1)
        XCTAssertEqual(controller.state.status, .playing)
        XCTAssertEqual(controller.state.track, track())
    }

    func testAnotherTrackIsNotRevealedInsteadOfTheClickedOne() async {
        setLive(.playing, track())
        await controller.refresh()
        pages.onRequest = { [unowned self] in
            self.setLive(.playing, self.track("Next"))
            await self.controller.refresh()
        }
        await controller.openSong()?.value
        XCTAssertEqual(pages.requests, [track()])
        XCTAssertEqual(bridge.count("revealTrack"), 0)
    }

    func testMusicThatQuitMeanwhileIsNotLaunchedAgain() async {
        setLive(.playing, track())
        await controller.refresh()
        pages.page = songPage
        pages.onRequest = { [unowned self] in self.running = false }
        await controller.openSong()?.value
        XCTAssertEqual(pages.requests.count, 1)
        XCTAssertEqual(opened, [nil])
        XCTAssertEqual(bridge.count("revealTrack"), 0)
    }

    func testOnlyTheLastClickOpensAPage() async {
        setLive(.playing, track())
        await controller.refresh()
        pages.page = songPage
        let later = URL(string: "music://music.apple.com/us/album/lp/1?i=3")!
        var second: Task<Void, Never>?
        pages.onRequest = { [unowned self] in
            self.pages.page = later
            second = self.controller.openSong()
        }
        await controller.openSong()?.value
        await second?.value
        XCTAssertEqual(opened, [nil, nil, later])
    }

    func testOpenSongWithoutATrackOnlyShowsMusic() async {
        await controller.openSong()?.value
        XCTAssertEqual(opened, [nil])
        XCTAssertEqual(pages.requests, [])
        XCTAssertEqual(bridge.count("revealTrack"), 0)
    }

    // MARK: - Favorite

    private var shownFavorites: [Bool?] = []
    private var favoriteSink: AnyCancellable?

    private func watchShownFavorites() {
        shownFavorites = []
        favoriteSink = controller.state.$isFavorite.dropFirst().sink { [unowned self] in self.shownFavorites.append($0) }
    }

    func testRefreshShowsWhetherTheTrackIsFavorite() async {
        setLive(.paused, track(), favorite: true)
        await controller.refresh()
        XCTAssertEqual(controller.state.isFavorite, true)

        setLive(.paused, track(), favorite: nil)
        await controller.refresh()
        XCTAssertNil(controller.state.isFavorite)
    }

    func testToggleFavoriteIsShownBeforeMusicAnswers() async {
        setLive(.paused, track(), favorite: false)
        await controller.refresh()
        var shownDuringCommand: Bool?
        bridge.onCommand = { [unowned self] in
            shownDuringCommand = self.controller.state.isFavorite
            self.setLive(.paused, self.track(), favorite: true)
        }
        await controller.toggleFavorite()
        XCTAssertEqual(shownDuringCommand, true)
        XCTAssertEqual(bridge.count("setFavorite(true)"), 1)
        XCTAssertEqual(controller.state.isFavorite, true)
    }

    func testToggleRemovesFavorite() async {
        setLive(.playing, track(), favorite: true)
        await controller.refresh()
        bridge.onCommand = { [unowned self] in self.setLive(.playing, self.track(), favorite: false) }
        await controller.toggleFavorite()
        XCTAssertEqual(bridge.count("setFavorite(false)"), 1)
        XCTAssertEqual(controller.state.isFavorite, false)
    }

    func testFavoriteThatMusicShowsLateDoesNotFlickerBack() async {
        setLive(.paused, track(), favorite: false)
        await controller.refresh()
        var answers = 0
        bridge.onFetchLive = { [unowned self] in
            answers += 1
            if answers == 4 { self.setLive(.paused, self.track(), favorite: true) }
        }
        watchShownFavorites()
        await controller.toggleFavorite()
        XCTAssertEqual(Set(shownFavorites), [true])
        XCTAssertEqual(controller.state.isFavorite, true)
        XCTAssertGreaterThanOrEqual(answers, 4)
    }

    func testFavoriteThatMusicRefusesFallsBack() async {
        setLive(.paused, track(), favorite: false)
        await controller.refresh()
        await controller.toggleFavorite()
        XCTAssertEqual(bridge.count("setFavorite(true)"), 1)
        XCTAssertEqual(controller.state.isFavorite, false)
    }

    func testFailedFavoriteCommandShowsWhatMusicReports() async {
        setLive(.paused, track(), favorite: false)
        await controller.refresh()
        bridge.commandError = .failed("x")
        await controller.toggleFavorite()
        XCTAssertEqual(controller.state.isFavorite, false)
    }

    func testFavoriteCannotBeToggledWhileUnknown() async {
        setLive(.paused, track(), favorite: nil)
        await controller.refresh()
        await controller.toggleFavorite()
        XCTAssertEqual(bridge.count("setFavorite(true)") + bridge.count("setFavorite(false)"), 0)
        XCTAssertNil(controller.state.isFavorite)
    }

    func testAnotherTrackForgetsTheFavoriteFlag() async {
        setLive(.playing, track(), favorite: true)
        await controller.refresh()
        await controller.handlePlayerInfo([
            "Player State": "Playing", "Name": "Next", "Artist": "Band", "Album": "LP", "Total Time": 200_000,
        ])
        XCTAssertNil(controller.state.isFavorite)
    }

    func testNotificationForTheSameTrackKeepsTheFavoriteFlag() async {
        setLive(.playing, track(), favorite: true)
        await controller.refresh()
        await controller.handlePlayerInfo([
            "Player State": "Paused", "Name": "Song", "Artist": "Band", "Album": "LP", "Total Time": 223_000,
        ])
        XCTAssertEqual(controller.state.isFavorite, true)
    }

    func testFavoriteOfThePreviousTrackIsNotCarriedOver() async {
        setLive(.playing, track(), favorite: false)
        await controller.refresh()
        bridge.onCommand = { [unowned self] in self.setLive(.playing, self.track("Next"), favorite: false) }
        await controller.toggleFavorite()
        XCTAssertEqual(controller.state.track?.title, "Next")
        XCTAssertEqual(controller.state.isFavorite, false)
    }

    func testQuittingMusicHidesTheStar() async {
        setLive(.playing, track(), favorite: true)
        await controller.refresh()
        controller.musicDidTerminate()
        XCTAssertNil(controller.state.isFavorite)
    }

    func testReadingLagDoesNotMoveThePositionBack() async {
        var date = t0
        let ticking = MusicController(bridge: bridge, isMusicRunning: { true }, now: { date })
        setLive(.playing, track(), position: 10)
        await ticking.refresh()

        // A second later Music reports a position read a few milliseconds earlier.
        date = t0.addingTimeInterval(1)
        setLive(.playing, track(), position: 10.97)
        await ticking.refresh()
        XCTAssertEqual(ticking.state.clock?.position(at: date) ?? 0, 11, accuracy: 0.001)

        setLive(.playing, track(), position: 11.2)
        await ticking.refresh()
        XCTAssertEqual(ticking.state.clock?.position(at: date) ?? 0, 11.2, accuracy: 0.001)
    }

    func testSeekingBackInMusicIsFollowed() async {
        var date = t0
        let ticking = MusicController(bridge: bridge, isMusicRunning: { true }, now: { date })
        setLive(.playing, track(), position: 10)
        await ticking.refresh()

        date = t0.addingTimeInterval(1)
        setLive(.playing, track(), position: 10.5)
        await ticking.refresh()
        XCTAssertEqual(ticking.state.clock?.position(at: date) ?? 0, 10.5, accuracy: 0.001)
    }

    func testNotRunningNeverTouchesBridge() async {
        running = false
        await controller.refresh()
        await controller.togglePlayPause()
        await controller.next()
        await controller.previous()
        await controller.seek(toFraction: 0.5)
        await controller.setExpanded(true)?.value
        XCTAssertEqual(bridge.calls, [])
        XCTAssertEqual(controller.state.status, .notRunning)
    }

    func testRefreshFillsState() async {
        setLive(.playing, track())
        await controller.refresh()
        XCTAssertEqual(controller.state.status, .playing)
        XCTAssertEqual(controller.state.track, track())
        XCTAssertEqual(controller.state.clock, PlaybackClock(position: 72, measuredAt: t0, duration: 223, isPlaying: true))
        XCTAssertEqual(bridge.count("fetchArtwork"), 1)
    }

    func testArtworkFetchedOncePerTrack() async {
        setLive(.playing, track())
        await controller.refresh()
        await controller.refresh()
        XCTAssertEqual(bridge.count("fetchArtwork"), 1)
        setLive(.playing, track("Other"))
        await controller.refresh()
        XCTAssertEqual(bridge.count("fetchArtwork"), 2)
    }

    func testNoAccessThenRecovery() async {
        bridge.live = .failure(.noAccess)
        await controller.refresh()
        XCTAssertEqual(controller.state.status, .noAccess)
        setLive(.playing, track())
        await controller.refresh()
        XCTAssertEqual(controller.state.status, .playing)
    }

    func testFailedKeepsState() async {
        setLive(.playing, track())
        await controller.refresh()
        bridge.live = .failure(.failed("x"))
        await controller.refresh()
        XCTAssertEqual(controller.state.status, .playing)
        XCTAssertEqual(controller.state.track, track())
    }

    func testTerminateResetsAndStopsCalls() async {
        setLive(.playing, track())
        await controller.refresh()
        XCTAssertNotNil(controller.state.artwork)
        await controller.setExpanded(true)?.value
        running = false
        controller.musicDidTerminate()
        XCTAssertEqual(controller.state.status, .notRunning)
        XCTAssertNil(controller.state.track)
        XCTAssertNil(controller.state.clock)
        XCTAssertNil(controller.state.artwork)
        XCTAssertFalse(controller.isPolling)
        let before = bridge.calls.count
        await controller.refresh()
        XCTAssertEqual(bridge.calls.count, before)
    }

    func testPlayerInfoUpdatesWithoutBridgeWhenCollapsed() async {
        await controller.handlePlayerInfo([
            "Player State": "Paused", "Name": "Song", "Artist": "Band", "Album": "LP", "Total Time": 223_000,
        ])
        XCTAssertEqual(controller.state.status, .paused)
        XCTAssertEqual(controller.state.track, track())
        XCTAssertEqual(bridge.count("fetchLive"), 0)
        XCTAssertEqual(bridge.count("fetchArtwork"), 1)
    }

    func testPlayerInfoWhileNotRunningIgnored() async {
        running = false
        await controller.handlePlayerInfo(["Player State": "Playing", "Name": "Song"])
        XCTAssertEqual(controller.state.status, .notRunning)
        XCTAssertEqual(bridge.calls, [])
    }

    func testCommandsCallBridgeThenRefresh() async {
        setLive(.playing, track())
        await controller.togglePlayPause()
        await controller.next()
        await controller.previous()
        XCTAssertEqual(bridge.count("playPause"), 1)
        XCTAssertEqual(bridge.count("nextTrack"), 1)
        XCTAssertEqual(bridge.count("backTrack"), 1)
        XCTAssertEqual(bridge.count("fetchLive"), 3)
    }

    func testSeek() async {
        setLive(.playing, track(duration: 200))
        await controller.refresh()
        await controller.seek(toFraction: 0.25)
        await controller.seek(toFraction: 1.7)
        await controller.seek(toFraction: -1)
        XCTAssertEqual(bridge.calls.filter { $0.hasPrefix("setPosition") }, ["setPosition(50)", "setPosition(200)", "setPosition(0)"])
    }

    func testSeekWithUnknownDurationDoesNothing() async {
        setLive(.playing, track(duration: 0))
        await controller.refresh()
        await controller.seek(toFraction: 0.5)
        XCTAssertEqual(bridge.calls.filter { $0.hasPrefix("setPosition") }, [])
    }

    func testDurationJitterBetweenSourcesKeepsArtworkAndPosition() async {
        setLive(.playing, track(duration: 223.456), position: 72)
        await controller.refresh()
        await controller.handlePlayerInfo([
            "Player State": "Paused", "Name": "Song", "Artist": "Band", "Album": "LP", "Total Time": 223_000,
        ])
        XCTAssertEqual(bridge.count("fetchArtwork"), 1)
        XCTAssertEqual(controller.state.clock?.position, 72)
        XCTAssertEqual(controller.state.status, .paused)
    }

    func testPollingOnlyWhileExpandedAndPlaying() async {
        setLive(.playing, track())
        await controller.refresh()
        XCTAssertFalse(controller.isPolling)
        await controller.setExpanded(true)?.value
        XCTAssertTrue(controller.isPolling)
        setLive(.paused, track())
        await controller.refresh()
        XCTAssertFalse(controller.isPolling)
        setLive(.playing, track())
        await controller.refresh()
        XCTAssertTrue(controller.isPolling)
        controller.setExpanded(false)
        XCTAssertFalse(controller.isPolling)
    }

    private let pausedInfo: [AnyHashable: Any] = [
        "Player State": "Paused", "Name": "Song", "Artist": "Band", "Album": "LP", "Total Time": 223_000,
    ]

    func testTerminateDuringFetchIsNotApplied() async {
        setLive(.playing, track())
        bridge.onFetchLive = { [unowned self] in self.running = false }
        await controller.refresh()
        XCTAssertEqual(controller.state.status, .notRunning)
        XCTAssertNil(controller.state.track)
        XCTAssertEqual(bridge.count("fetchArtwork"), 0)
    }

    func testBridgeNotRunningErrorResets() async {
        setLive(.playing, track())
        await controller.refresh()
        bridge.live = .failure(.notRunning)
        await controller.refresh()
        XCTAssertEqual(controller.state.status, .notRunning)
        XCTAssertNil(controller.state.track)
        XCTAssertNil(controller.state.artwork)
    }

    func testNoAccessRecoversOnNotification() async {
        bridge.live = .failure(.noAccess)
        await controller.refresh()
        setLive(.paused, track())
        await controller.handlePlayerInfo(pausedInfo)
        XCTAssertEqual(controller.state.status, .paused)
        XCTAssertEqual(bridge.count("fetchLive"), 2)
    }

    func testArtworkRetriedWhenNotReady() async throws {
        bridge.artworkQueue = [nil, TestImages.png(side: 40)]
        setLive(.playing, track())
        await controller.refresh()
        XCTAssertNil(controller.state.artwork)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(controller.state.artwork?.size.width, 40)
        XCTAssertEqual(bridge.count("fetchArtwork"), 2)
    }

    func testArtworkRetriesAreBounded() async throws {
        bridge.artwork = nil
        setLive(.playing, track())
        await controller.refresh()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertNil(controller.state.artwork)
        XCTAssertEqual(bridge.count("fetchArtwork"), 3)
    }

    func testStaleArtworkIsDiscarded() async {
        // The nested fetch for the newer track answers first, then the older request returns.
        bridge.artworkQueue = [TestImages.png(side: 40), TestImages.png(side: 10)]
        bridge.onFetchArtwork = { [unowned self] in
            var newer = self.pausedInfo
            newer["Name"] = "Newer"
            await self.controller.handlePlayerInfo(newer)
        }
        await controller.handlePlayerInfo(pausedInfo)
        XCTAssertEqual(controller.state.track?.title, "Newer")
        XCTAssertEqual(controller.state.artwork?.size.width, 40)
    }

    // MARK: - Artwork left over from another album

    private func track(album: String) -> TrackInfo {
        TrackInfo(title: "Song of \(album)", artist: "Band", album: album, duration: 200)
    }

    func testArtworkLeftOverFromAnotherAlbumIsNotShown() async throws {
        bridge.artwork = TestImages.png(side: 40)
        setLive(.playing, track())
        await controller.refresh()
        XCTAssertEqual(controller.state.artwork?.size.width, 40)

        // For a streamed track Music can keep answering with the picture of the album played before.
        setLive(.playing, track(album: "EP"))
        await controller.refresh()
        XCTAssertNil(controller.state.artwork)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertNil(controller.state.artwork)
    }

    func testArtworkArrivingAfterALeftOverOneIsShown() async throws {
        bridge.artworkQueue = [TestImages.png(side: 40), TestImages.png(side: 40), TestImages.png(side: 10)]
        setLive(.playing, track())
        await controller.refresh()
        setLive(.playing, track(album: "EP"))
        await controller.refresh()
        XCTAssertNil(controller.state.artwork)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(controller.state.artwork?.size.width, 10)
    }

    func testLeftOverArtworkIsRecognisedAfterATrackWithoutArtwork() async throws {
        bridge.artworkQueue = [TestImages.png(side: 40), nil, nil, nil]
        setLive(.playing, track())
        await controller.refresh()
        setLive(.playing, track(album: "EP"))
        await controller.refresh()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertNil(controller.state.artwork)

        bridge.artwork = TestImages.png(side: 40)
        setLive(.playing, track(album: "Third"))
        await controller.refresh()
        XCTAssertNil(controller.state.artwork)
    }

    func testTracksOfOneAlbumShareTheirArtwork() async {
        bridge.artwork = TestImages.png(side: 40)
        setLive(.playing, track("One"))
        await controller.refresh()
        setLive(.playing, track("Two"))
        await controller.refresh()
        XCTAssertEqual(controller.state.artwork?.size.width, 40)
    }

    // MARK: - Artwork from the catalogue

    func testCatalogueIsAskedOnceMusicHasNoArtwork() async throws {
        bridge.artwork = nil
        catalog.artwork = TestImages.png(side: 30)
        setLive(.playing, track())
        await controller.refresh()
        XCTAssertTrue(catalog.requests.isEmpty)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(controller.state.artwork?.size.width, 30)
        XCTAssertEqual(bridge.count("fetchArtwork"), 3)
        XCTAssertEqual(catalog.requests, [track()])
    }

    func testCatalogueIsNotAskedWhenMusicHasArtwork() async throws {
        catalog.artwork = TestImages.png(side: 30)
        setLive(.playing, track())
        await controller.refresh()
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(controller.state.artwork?.size.width, 8)
        XCTAssertTrue(catalog.requests.isEmpty)
    }

    func testCatalogueReplacesArtworkLeftOverFromAnotherAlbum() async throws {
        bridge.artwork = TestImages.png(side: 40)
        catalog.artwork = TestImages.png(side: 30)
        setLive(.playing, track())
        await controller.refresh()
        setLive(.playing, track(album: "EP"))
        await controller.refresh()
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(controller.state.artwork?.size.width, 30)
        XCTAssertEqual(catalog.requests, [track(album: "EP")])
    }

    func testCatalogueAnswerIsReusedWithinAnAlbum() async throws {
        bridge.artwork = nil
        catalog.artwork = TestImages.png(side: 30)
        setLive(.playing, track("One"))
        await controller.refresh()
        try await Task.sleep(for: .milliseconds(250))

        setLive(.playing, track("Two"))
        await controller.refresh()
        XCTAssertEqual(controller.state.artwork?.size.width, 30)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(catalog.requests.count, 1)
    }

    func testMissingCatalogueArtworkIsNotAskedForAgain() async throws {
        bridge.artwork = nil
        setLive(.playing, track("One"))
        await controller.refresh()
        try await Task.sleep(for: .milliseconds(250))
        setLive(.playing, track("Two"))
        await controller.refresh()
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertNil(controller.state.artwork)
        XCTAssertEqual(catalog.requests.count, 1)
    }

    func testFailedCatalogueRequestIsRepeatedForTheNextTrack() async throws {
        bridge.artwork = nil
        catalog.failure = MusicBridgeError.failed("offline")
        setLive(.playing, track("One"))
        await controller.refresh()
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertNil(controller.state.artwork)

        catalog.failure = nil
        catalog.artwork = TestImages.png(side: 30)
        setLive(.playing, track("Two"))
        await controller.refresh()
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(controller.state.artwork?.size.width, 30)
        XCTAssertEqual(catalog.requests.count, 2)
    }

    func testCatalogueAnswerForAnEarlierTrackIsNotShown() async throws {
        bridge.artwork = nil
        catalog.artwork = TestImages.png(side: 30)
        catalog.onRequest = { [unowned self] in
            self.catalog.artwork = nil
            self.setLive(.playing, self.track(album: "EP"))
            await self.controller.refresh()
        }
        setLive(.playing, track())
        await controller.refresh()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(controller.state.track?.album, "EP")
        XCTAssertNil(controller.state.artwork)
    }

    func testCatalogueIsNotAskedWhileSuspended() async throws {
        bridge.artwork = nil
        catalog.artwork = TestImages.png(side: 30)
        controller.setCatalogSuspended(true)
        setLive(.playing, track())
        await controller.refresh()
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertTrue(catalog.requests.isEmpty)
        XCTAssertNil(controller.state.artwork)

        await controller.setCatalogSuspended(false)?.value
        XCTAssertEqual(controller.state.artwork?.size.width, 30)
    }

    // MARK: - Streamed tracks: Music's own picture may belong to an album played before

    private func playStreamed(_ track: TrackInfo, music: Data?, catalogue: Data?) async {
        bridge.streamed = true
        bridge.artwork = music
        catalog.artwork = catalogue
        setLive(.playing, track)
        await controller.refresh()
    }

    func testStreamedTrackShowsTheCataloguePictureNotMusics() async throws {
        await playStreamed(track(), music: TestImages.png(side: 40), catalogue: TestImages.png(side: 30))
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(controller.state.artwork?.size.width, 30)
        XCTAssertEqual(catalog.requests, [track()])
        XCTAssertEqual(bridge.count("fetchArtwork"), 1)
    }

    func testStreamedTrackShowsNothingUntilTheCatalogueAnswers() async throws {
        var shownMeanwhile: NSImage?
        catalog.onRequest = { [unowned self] in
            try? await Task.sleep(for: .milliseconds(60))
            shownMeanwhile = self.controller.state.artwork
        }
        await playStreamed(track(), music: TestImages.png(side: 40), catalogue: TestImages.png(side: 30))
        XCTAssertNil(controller.state.artwork)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertNil(shownMeanwhile)
        XCTAssertEqual(controller.state.artwork?.size.width, 30)
    }

    func testStreamedTrackShowsNoPictureWhenTheCatalogueHasNone() async throws {
        await playStreamed(track(), music: TestImages.png(side: 40), catalogue: nil)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertNil(controller.state.artwork)
        XCTAssertEqual(catalog.requests.count, 1)
    }

    func testStreamedTrackShowsNoPictureWhenTheCatalogueFails() async throws {
        catalog.failure = URLError(.notConnectedToInternet)
        await playStreamed(track(), music: TestImages.png(side: 40), catalogue: TestImages.png(side: 30))
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertNil(controller.state.artwork)
    }

    /// The catalogue cannot be asked about a radio station, so Music's picture is all there is.
    func testStreamWithoutAnAlbumShowsMusicsPicture() async throws {
        let station = TrackInfo(title: "Station", artist: "", album: "", duration: 0)
        await playStreamed(station, music: TestImages.png(side: 40), catalogue: nil)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(controller.state.artwork?.size.width, 40)
    }

    func testStreamedTracksOfOneAlbumAskTheCatalogueOnce() async throws {
        await playStreamed(track("One"), music: TestImages.png(side: 40), catalogue: TestImages.png(side: 30))
        try await Task.sleep(for: .milliseconds(250))
        setLive(.playing, track("Two"))
        await controller.refresh()
        XCTAssertEqual(controller.state.artwork?.size.width, 30)
        XCTAssertEqual(catalog.requests, [track("One")])
    }

    func testStreamedTrackWithoutAnyPictureKeepsAskingMusic() async throws {
        await playStreamed(track(), music: nil, catalogue: nil)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertNil(controller.state.artwork)
        XCTAssertEqual(bridge.count("fetchArtwork"), 3)
        XCTAssertEqual(catalog.requests.count, 1)
    }

    func testCataloguePictureOfAnEarlierStreamedTrackIsNotShown() async throws {
        catalog.onRequest = { [unowned self] in
            self.bridge.streamed = false
            self.bridge.artwork = TestImages.png(side: 8)
            self.setLive(.playing, self.track(album: "EP"))
            await self.controller.refresh()
        }
        await playStreamed(track(), music: TestImages.png(side: 40), catalogue: TestImages.png(side: 30))
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(controller.state.artwork?.size.width, 8)
    }

    func testStreamedTrackGetsTheCataloguePictureOnceItIsNoLongerSuspended() async throws {
        controller.setCatalogSuspended(true)
        await playStreamed(track(), music: TestImages.png(side: 40), catalogue: TestImages.png(side: 30))
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertTrue(catalog.requests.isEmpty)
        XCTAssertNil(controller.state.artwork)

        await controller.setCatalogSuspended(false)?.value
        XCTAssertEqual(controller.state.artwork?.size.width, 30)
    }

    func testPollingTicksOnlyWhileExpanded() async throws {
        setLive(.playing, track())
        await controller.setExpanded(true)?.value
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertGreaterThanOrEqual(bridge.count("fetchLive"), 3)
        controller.setExpanded(false)
        let afterCollapse = bridge.count("fetchLive")
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(bridge.count("fetchLive"), afterCollapse)
    }

    // MARK: - Immediate feedback

    private var seenStatus: PlaybackStatus?
    private var seenClock: PlaybackClock?

    private func recordStateWhenCommandArrives() {
        bridge.onCommand = { [unowned self] in
            self.seenStatus = self.controller.state.status
            self.seenClock = self.controller.state.clock
        }
    }

    func testPauseIsShownBeforeMusicAnswers() async {
        setLive(.playing, track())
        await controller.refresh()
        recordStateWhenCommandArrives()
        setLive(.paused, track())
        await controller.togglePlayPause()
        XCTAssertEqual(seenStatus, .paused)
        XCTAssertEqual(seenClock, PlaybackClock(position: 72, measuredAt: t0, duration: 223, isPlaying: false))
        XCTAssertEqual(controller.state.status, .paused)
    }

    func testResumeIsShownBeforeMusicAnswers() async {
        setLive(.paused, track())
        await controller.refresh()
        recordStateWhenCommandArrives()
        setLive(.playing, track())
        await controller.togglePlayPause()
        XCTAssertEqual(seenStatus, .playing)
        XCTAssertEqual(seenClock?.isPlaying, true)
    }

    func testToggleWhileStoppedIsNotGuessed() async {
        setLive(.stopped, nil)
        await controller.refresh()
        recordStateWhenCommandArrives()
        await controller.togglePlayPause()
        XCTAssertEqual(seenStatus, .stopped)
    }

    func testSeekIsShownBeforeMusicAnswers() async {
        setLive(.playing, track(duration: 200))
        await controller.refresh()
        recordStateWhenCommandArrives()
        await controller.seek(toFraction: 0.25)
        XCTAssertEqual(seenClock, PlaybackClock(position: 50, measuredAt: t0, duration: 200, isPlaying: true))
    }

    func testFailedCommandResyncsWithMusic() async {
        setLive(.playing, track())
        await controller.refresh()
        bridge.commandError = .failed("x")
        await controller.togglePlayPause()
        XCTAssertEqual(controller.state.status, .playing)
        XCTAssertEqual(bridge.count("fetchLive"), 2)
    }

    // MARK: - Expansion order and shutdown

    func testQuickExpandThenCollapseLeavesPollingOff() async {
        setLive(.playing, track())
        let pending = controller.setExpanded(true)
        controller.setExpanded(false)
        await pending?.value
        XCTAssertEqual(controller.state.status, .playing)
        XCTAssertFalse(controller.isPolling)
    }

    func testStopEndsPolling() async {
        setLive(.playing, track())
        await controller.setExpanded(true)?.value
        XCTAssertTrue(controller.isPolling)
        controller.stop()
        XCTAssertFalse(controller.isPolling)
    }

    // MARK: - Music lags behind its own commands

    private var shownStatuses: [PlaybackStatus] = []
    private var statusSink: AnyCancellable?

    private func watchShownStatuses() {
        shownStatuses = []
        statusSink = controller.state.$status.dropFirst().sink { [unowned self] in self.shownStatuses.append($0) }
    }

    /// Music answers with the state from before the command until its third reply.
    private func lagBehind(then status: PlaybackStatus) {
        bridge.onFetchLive = { [unowned self] in
            if self.bridge.count("fetchLive") >= 3 { self.setLive(status, self.track()) }
        }
    }

    func testStaleAnswerRightAfterPauseIsNotShown() async {
        setLive(.playing, track())
        await controller.refresh()
        lagBehind(then: .paused)
        watchShownStatuses()
        await controller.togglePlayPause()
        XCTAssertEqual(Set(shownStatuses), [.paused])
        XCTAssertEqual(controller.state.clock?.isPlaying, false)
        XCTAssertEqual(bridge.count("fetchLive"), 3)
    }

    func testStaleAnswerRightAfterResumeIsNotShown() async {
        setLive(.paused, track())
        await controller.refresh()
        lagBehind(then: .playing)
        watchShownStatuses()
        await controller.togglePlayPause()
        XCTAssertEqual(Set(shownStatuses), [.playing])
        XCTAssertEqual(controller.state.clock?.isPlaying, true)
    }

    func testStaleAnswerOvertakenByNotificationIsNotShown() async {
        setLive(.playing, track())
        await controller.refresh()
        // Music announces the pause while an answer read before it is still on its way.
        bridge.onFetchLive = { [unowned self] in
            switch self.bridge.count("fetchLive") {
            case 2:
                await self.controller.handlePlayerInfo([
                    "Player State": "Paused", "Name": "Song", "Artist": "Band", "Album": "LP", "Total Time": 223_000,
                ])
            case 3...:
                self.setLive(.paused, self.track())
            default:
                break
            }
        }
        watchShownStatuses()
        await controller.togglePlayPause()
        XCTAssertEqual(Set(shownStatuses), [.paused])
        XCTAssertEqual(controller.state.clock?.isPlaying, false)
    }

    func testCommandWithoutEffectEndsWithWhatMusicReports() async {
        setLive(.playing, track())
        await controller.refresh()
        await controller.togglePlayPause()
        XCTAssertEqual(controller.state.status, .playing)
        XCTAssertEqual(controller.state.clock?.isPlaying, true)
    }

    func testMusicQuittingWhileWaitingIsShownAtOnce() async {
        setLive(.playing, track())
        await controller.refresh()
        bridge.onFetchLive = { [unowned self] in self.bridge.live = .failure(.notRunning) }
        await controller.togglePlayPause()
        XCTAssertEqual(controller.state.status, .notRunning)
        XCTAssertEqual(bridge.count("fetchLive"), 2)
    }

    // MARK: - Tint

    private let orange = TestImages.png(side: 16, color: NSColor(srgbRed: 0.9, green: 0.5, blue: 0.1, alpha: 1))
    private let blue = TestImages.png(side: 16, color: NSColor(srgbRed: 0.1, green: 0.2, blue: 0.9, alpha: 1))

    private func hue(_ color: NSColor?) -> CGFloat? {
        color?.usingColorSpace(.sRGB)?.hueComponent
    }

    func testTintComesFromTheArtwork() async throws {
        bridge.artwork = blue
        setLive(.playing, track())
        await controller.refresh()
        XCTAssertEqual(try XCTUnwrap(hue(controller.state.tint)), 0.65, accuracy: 0.05)
    }

    func testTintStaysWhileTheNextArtworkLoads() async throws {
        bridge.artwork = orange
        setLive(.playing, track())
        await controller.refresh()
        XCTAssertNotNil(controller.state.tint)

        var whileLoading: (artwork: NSImage?, tint: NSColor?)?
        bridge.onFetchArtwork = { [unowned self] in
            whileLoading = (self.controller.state.artwork, self.controller.state.tint)
        }
        bridge.artwork = blue
        setLive(.playing, track(album: "EP"))
        await controller.refresh()
        let seen = try XCTUnwrap(whileLoading)
        XCTAssertNil(seen.artwork)
        XCTAssertEqual(try XCTUnwrap(hue(seen.tint)), 0.083, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(hue(controller.state.tint)), 0.65, accuracy: 0.05)
    }

    func testTintIsDroppedWhenTheNextTrackHasNoPicture() async throws {
        bridge.artwork = orange
        setLive(.playing, track())
        await controller.refresh()
        XCTAssertNotNil(controller.state.tint)

        bridge.artwork = nil
        catalog.artwork = nil
        setLive(.playing, track(album: "EP"))
        await controller.refresh()
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertNil(controller.state.artwork)
        XCTAssertNil(controller.state.tint)
    }

    func testTintIsDroppedWhenTheNextArtworkHasNoColour() async throws {
        bridge.artwork = orange
        setLive(.playing, track())
        await controller.refresh()

        bridge.artwork = TestImages.png(side: 16, color: NSColor(white: 0.5, alpha: 1))
        setLive(.playing, track(album: "EP"))
        await controller.refresh()
        XCTAssertNotNil(controller.state.artwork)
        XCTAssertNil(controller.state.tint)
    }

    func testTintIsDroppedWhenNothingPlays() async throws {
        bridge.artwork = orange
        setLive(.playing, track())
        await controller.refresh()
        XCTAssertNotNil(controller.state.tint)

        setLive(.stopped, nil)
        await controller.refresh()
        XCTAssertNil(controller.state.tint)
    }

    func testTintIsDroppedWhenMusicQuits() async throws {
        bridge.artwork = orange
        setLive(.playing, track())
        await controller.refresh()

        bridge.live = .failure(.notRunning)
        await controller.refresh()
        XCTAssertNil(controller.state.tint)
    }
}
