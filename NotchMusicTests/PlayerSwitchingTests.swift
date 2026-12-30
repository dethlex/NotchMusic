import XCTest
@testable import NotchMusic

/// Two players next to each other: which one the panel shows, and that nothing leaks from one to the other.
@MainActor
final class PlayerSwitchingTests: XCTestCase {
    private var music: FakeMusicBridge!
    private var spotify: FakeMusicBridge!
    private var catalog: FakeArtworkCatalog!
    private var pages: FakeSongPages!
    private var running: Set<PlayerSource> = []
    private var opened: [(source: PlayerSource, page: URL?)] = []
    private var defaults: UserDefaults!
    private var controller: MusicController!
    private let suite = "PlayerSwitchingTests"
    private let t0 = Date(timeIntervalSinceReferenceDate: 2_000_000)

    override func setUp() async throws {
        music = FakeMusicBridge()
        spotify = FakeMusicBridge()
        catalog = FakeArtworkCatalog()
        pages = FakeSongPages()
        running = [.music, .spotify]
        opened = []
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        controller = makeController()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func makeController(spotify: FakeMusicBridge? = nil) -> MusicController {
        MusicController(
            bridge: music, spotify: spotify ?? self.spotify, artworkProvider: catalog, songPages: pages,
            open: { [unowned self] source, page in self.opened.append((source, page)) },
            isRunning: { [unowned self] in self.running.contains($0) }, defaults: defaults, now: { [t0] in t0 },
            pollInterval: .milliseconds(20), artworkRetryDelay: .milliseconds(20), settleInterval: .milliseconds(10),
            favoriteSettleInterval: .milliseconds(5)
        )
    }

    private func track(_ title: String) -> TrackInfo {
        TrackInfo(title: title, artist: "Band", album: "LP", duration: 223)
    }

    private func live(
        _ status: PlaybackStatus, _ title: String, favorite: Bool? = nil
    ) -> Result<LiveSnapshot, MusicBridgeError> {
        .success(LiveSnapshot(
            snapshot: PlayerSnapshot(status: status, track: track(title)), position: 10, isFavorite: favorite
        ))
    }

    private func info(_ state: String, _ title: String, from source: PlayerSource) -> [AnyHashable: Any] {
        [
            "Player State": state, "Name": title, "Artist": "Band", "Album": "LP",
            source == .music ? "Total Time" : "Duration": 223_000,
        ]
    }

    /// The app starts next to Music with "Mine" loaded; Spotify is open and has never been talked to.
    private func startWithMusic(_ status: PlaybackStatus = .paused) async {
        music.live = live(status, "Mine", favorite: false)
        await controller.started()
    }

    private func reports(_ source: PlayerSource, _ status: PlaybackStatus, _ title: String) async {
        (source == .music ? music : spotify)?.live = live(status, title, favorite: source == .music ? false : nil)
        await controller.handlePlayerInfo(info(status == .playing ? "Playing" : "Paused", title, from: source), from: source)
    }

    private var shown: PlayerSource { controller.state.source }
    private var title: String? { controller.state.track?.title }

    // MARK: - Taking the panel

    func testSpotifyThatStartsPlayingIsShown() async {
        await startWithMusic()
        XCTAssertEqual(shown, .music)
        await reports(.spotify, .playing, "Theirs")
        XCTAssertEqual(shown, .spotify)
        XCTAssertEqual(title, "Theirs")
        XCTAssertEqual(controller.state.status, .playing)
        XCTAssertEqual(controller.state.clock?.position(at: t0), 10)
    }

    func testSpotifyThatStartsWhileMusicPlaysIsShown() async {
        await startWithMusic(.playing)
        await reports(.spotify, .playing, "Theirs")
        XCTAssertEqual(shown, .spotify)
    }

    func testNextTrackOfTheHiddenPlayerDoesNotTakeThePanelBack() async {
        await startWithMusic(.playing)
        await reports(.spotify, .playing, "Theirs")
        await reports(.music, .playing, "Mine Too")
        XCTAssertEqual(shown, .spotify)
        XCTAssertEqual(title, "Theirs")
    }

    func testPausedSpotifyIsNotAsked() async {
        await startWithMusic()
        await reports(.spotify, .paused, "Theirs")
        XCTAssertEqual(shown, .music)
        XCTAssertTrue(spotify.calls.isEmpty)
    }

    func testCommandsGoToTheShownPlayer() async {
        await startWithMusic()
        await reports(.spotify, .playing, "Theirs")
        let before = music.calls
        await controller.next()
        await controller.seek(toFraction: 0.5)
        XCTAssertEqual(spotify.count("nextTrack"), 1)
        XCTAssertEqual(spotify.count("setPosition(111)"), 1)
        XCTAssertEqual(music.calls, before)
    }

    func testPanelKeepsThePlayerUntilTheCandidateAnswers() async {
        await startWithMusic()
        var seen: [String?] = []
        spotify.onFetchLive = { [unowned self] in
            seen.append(self.title)
            XCTAssertEqual(self.shown, .music)
        }
        await reports(.spotify, .playing, "Theirs")
        XCTAssertEqual(seen, ["Mine"])
        XCTAssertEqual(shown, .spotify)
    }

    func testCandidateThatFailsLeavesThePanelAlone() async {
        await startWithMusic()
        spotify.live = .failure(.failed("timed out"))
        await controller.handlePlayerInfo(info("Playing", "Theirs", from: .spotify), from: .spotify)
        XCTAssertEqual(shown, .music)
        XCTAssertEqual(title, "Mine")
        XCTAssertEqual(controller.state.status, .paused)
        // Its next track asks again.
        await reports(.spotify, .playing, "Theirs Too")
        XCTAssertEqual(spotify.count("fetchLive"), 2)
        XCTAssertEqual(shown, .spotify)
    }

    func testCandidateThatQuitsMeanwhileIsIgnored() async {
        await startWithMusic()
        spotify.live = .failure(.notRunning)
        await controller.handlePlayerInfo(info("Playing", "Theirs", from: .spotify), from: .spotify)
        XCTAssertEqual(shown, .music)
        XCTAssertEqual(title, "Mine")
        XCTAssertEqual(controller.state.status, .paused)
    }

    func testCandidateThatQuitsBeforeItsAnswerArrivesIsNotShown() async {
        await startWithMusic()
        spotify.onFetchLive = { [unowned self] in
            self.running = [.music]
            await self.controller.playerDidTerminate(.spotify)
        }
        await reports(.spotify, .playing, "Theirs")
        XCTAssertEqual(shown, .music)
        XCTAssertEqual(title, "Mine")
    }

    func testSecondStartWhileTheQuestionIsOutAsksOnce() async {
        await startWithMusic()
        spotify.onFetchLive = { [unowned self] in
            self.spotify.onFetchLive = nil
            // Spotify stutters while it is being asked: paused and playing again.
            await self.reports(.spotify, .paused, "Theirs")
            await self.reports(.spotify, .playing, "Theirs")
        }
        await reports(.spotify, .playing, "Theirs")
        XCTAssertEqual(spotify.count("fetchLive"), 1)
        XCTAssertEqual(shown, .spotify)
    }

    func testPlayerIsAskedAgainWhileItsOwnPictureStillLoads() async {
        await startWithMusic()
        spotify.onFetchArtwork = { [unowned self] in
            // The download hangs. Meanwhile the owner goes over to Music and back to Spotify.
            await self.reports(.spotify, .paused, "Theirs")
            await self.reports(.music, .playing, "Mine")
            XCTAssertEqual(self.shown, .music)
            await self.reports(.spotify, .playing, "Theirs")
        }
        await reports(.spotify, .playing, "Theirs")
        XCTAssertEqual(shown, .spotify)
        XCTAssertEqual(title, "Theirs")
    }

    // MARK: - A refused player

    func testRefusedSpotifyIsNotShownWhileMusicRuns() async {
        await startWithMusic()
        spotify.live = .failure(.noAccess)
        await controller.handlePlayerInfo(info("Playing", "Theirs", from: .spotify), from: .spotify)
        XCTAssertEqual(shown, .music)
        XCTAssertEqual(controller.state.status, .paused)
        XCTAssertEqual(title, "Mine")
    }

    func testRefusedSpotifyIsShownWhenMusicIsAbsent() async {
        running = [.spotify]
        await controller.started()
        XCTAssertEqual(shown, .music)
        XCTAssertEqual(controller.state.status, .notRunning)
        XCTAssertTrue(spotify.calls.isEmpty, "a player that only sits open is not asked")

        spotify.live = .failure(.noAccess)
        await controller.handlePlayerInfo(info("Playing", "Theirs", from: .spotify), from: .spotify)
        XCTAssertEqual(shown, .spotify)
        XCTAssertEqual(controller.state.status, .noAccess)
        XCTAssertNil(controller.state.track)
    }

    func testRefusedSpotifyGivesWayWhenMusicLaunches() async {
        await startWithMusic()
        running = [.spotify]
        await controller.playerDidTerminate(.music)
        spotify.live = .failure(.noAccess)
        await controller.handlePlayerInfo(info("Playing", "Theirs", from: .spotify), from: .spotify)
        XCTAssertEqual(controller.state.status, .noAccess)
        XCTAssertEqual(shown, .spotify)

        running = [.music, .spotify]
        await controller.playerDidLaunch(.music)
        XCTAssertEqual(shown, .music)
        XCTAssertEqual(title, "Mine")
        XCTAssertEqual(defaults.stringArray(forKey: MusicController.knownKey), ["music"])
    }

    func testShownPlayerRefusedLaterGivesWayToAKnownOne() async {
        await startWithMusic()
        await reports(.spotify, .playing, "Theirs")
        await reports(.music, .playing, "Mine")
        await reports(.spotify, .paused, "Theirs")
        XCTAssertEqual(shown, .music)

        // The permission to control Music is taken away in System Settings.
        music.live = .failure(.noAccess)
        await controller.refresh()
        XCTAssertEqual(shown, .spotify)
        XCTAssertEqual(title, "Theirs")
        XCTAssertEqual(controller.state.status, .paused)
    }

    func testShownPlayerRefusedLaterStaysNextToAnUnknownOne() async {
        await startWithMusic()
        music.live = .failure(.noAccess)
        await controller.refresh()
        XCTAssertEqual(shown, .music)
        XCTAssertEqual(controller.state.status, .noAccess)
        XCTAssertTrue(spotify.calls.isEmpty)
    }

    // MARK: - Handing over

    func testPauseOnThePanelHandsOverToThePlayerStillPlaying() async {
        await startWithMusic(.playing)
        await reports(.spotify, .playing, "Theirs")
        spotify.onCommand = { [unowned self] in self.spotify.live = self.live(.paused, "Theirs") }
        music.live = live(.playing, "Mine", favorite: false)
        await controller.togglePlayPause()
        XCTAssertEqual(shown, .music)
        XCTAssertEqual(controller.state.status, .playing)
        XCTAssertEqual(title, "Mine")
    }

    func testPausingTheShownPlayerHandsOverToThePlayingOne() async {
        await startWithMusic()
        await reports(.spotify, .playing, "Theirs")
        await reports(.music, .playing, "Mine")
        XCTAssertEqual(shown, .music)
        await reports(.music, .paused, "Mine")
        XCTAssertEqual(shown, .spotify)
        XCTAssertEqual(title, "Theirs")
    }

    func testPausingTheShownPlayerKeepsItWhenTheOtherIsSilent() async {
        await startWithMusic(.playing)
        await reports(.spotify, .playing, "Theirs")
        await reports(.music, .paused, "Mine")
        await reports(.spotify, .paused, "Theirs")
        XCTAssertEqual(shown, .spotify, "both are silent: the one that played last stays")
        XCTAssertEqual(controller.state.status, .paused)
    }

    func testQuittingTheShownPlayerHandsOverToAKnownOne() async {
        await startWithMusic()
        await reports(.spotify, .playing, "Theirs")
        await reports(.music, .playing, "Mine")
        await reports(.spotify, .paused, "Theirs")
        XCTAssertEqual(shown, .music)

        running = [.spotify]
        await controller.playerDidTerminate(.music)
        XCTAssertEqual(shown, .spotify)
        XCTAssertEqual(title, "Theirs")
        XCTAssertEqual(controller.state.status, .paused)
    }

    func testQuittingTheShownPlayerNextToAnUnknownOneSaysNotRunning() async {
        await startWithMusic()
        running = [.spotify]
        await controller.playerDidTerminate(.music)
        XCTAssertEqual(shown, .music)
        XCTAssertEqual(controller.state.status, .notRunning)
        XCTAssertTrue(spotify.calls.isEmpty)
    }

    func testQuittingTheHiddenPlayerChangesNothing() async {
        await startWithMusic()
        running = [.music]
        await controller.playerDidTerminate(.spotify)
        XCTAssertEqual(shown, .music)
        XCTAssertEqual(title, "Mine")
    }

    func testLaunchingAKnownPlayerNextToAnAbsentOneShowsIt() async {
        await startWithMusic()
        await reports(.spotify, .playing, "Theirs")
        running = []
        await controller.playerDidTerminate(.spotify)
        XCTAssertEqual(controller.state.status, .notRunning)
        XCTAssertEqual(shown, .spotify)

        running = [.music]
        await controller.playerDidLaunch(.music)
        XCTAssertEqual(shown, .music)
        XCTAssertEqual(title, "Mine")
    }

    // MARK: - Nothing leaks from one player to the other

    func testLateAnswerOfTheOldPlayerIsIgnored() async {
        await startWithMusic()
        music.onFetchLive = { [unowned self] in
            self.music.onFetchLive = nil
            await self.reports(.spotify, .playing, "Theirs")
        }
        await controller.refresh()
        XCTAssertEqual(shown, .spotify)
        XCTAssertEqual(title, "Theirs")
    }

    func testSameSongInBothPlayersIsReloadedOnASwitch() async {
        music.artwork = TestImages.png(side: 40)
        spotify.artwork = TestImages.png(side: 20)
        music.live = live(.paused, "Song", favorite: true)
        await controller.started()
        XCTAssertEqual(controller.state.artwork?.size.width, 40)
        XCTAssertEqual(controller.state.isFavorite, true)

        await reports(.spotify, .playing, "Song")
        XCTAssertEqual(shown, .spotify)
        XCTAssertEqual(controller.state.artwork?.size.width, 20)
        XCTAssertNil(controller.state.isFavorite)
    }

    func testRetryOfTheOldPlayersPictureStopsAtASwitch() async throws {
        music.artwork = nil
        spotify.artwork = TestImages.png(side: 20)
        music.live = live(.paused, "Song", favorite: false)
        await controller.started()
        XCTAssertNil(controller.state.artwork)

        // Music's retry is still waiting when Spotify takes the panel with the very same song.
        await reports(.spotify, .playing, "Song")
        XCTAssertEqual(controller.state.artwork?.size.width, 20)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(spotify.count("fetchArtwork"), 1)
        XCTAssertTrue(catalog.requests.isEmpty)
    }

    func testLeftOverPictureIsStillRecognisedAfterASpotifyInterlude() async throws {
        music.artwork = TestImages.png(side: 40)
        music.live = live(.playing, "Mine", favorite: false)
        await controller.started()
        XCTAssertEqual(controller.state.artwork?.size.width, 40)
        await reports(.spotify, .playing, "Theirs")

        // Back in Music, on another album, and Music hands out the previous album's picture.
        music.live = .success(LiveSnapshot(
            snapshot: PlayerSnapshot(
                status: .playing, track: TrackInfo(title: "Other", artist: "Band", album: "Second LP", duration: 200)
            ),
            position: 0, isFavorite: false
        ))
        await controller.handlePlayerInfo(
            ["Player State": "Playing", "Name": "Other", "Artist": "Band", "Album": "Second LP", "Total Time": 200_000],
            from: .music
        )
        await reports(.spotify, .paused, "Theirs")
        XCTAssertEqual(shown, .music)
        XCTAssertNil(controller.state.artwork)
    }

    func testStarIsHiddenForSpotify() async {
        await startWithMusic()
        XCTAssertEqual(controller.state.isFavorite, false)
        await reports(.spotify, .playing, "Theirs")
        XCTAssertNil(controller.state.isFavorite)
        await controller.toggleFavorite()
        XCTAssertEqual(spotify.count("setFavorite(true)"), 0)
        XCTAssertEqual(music.count("setFavorite(true)"), 0)
    }

    // MARK: - Remembering

    func testChoiceIsRememberedAcrossLaunches() async {
        await startWithMusic()
        await reports(.spotify, .playing, "Theirs")
        XCTAssertEqual(defaults.string(forKey: MusicController.activeKey), "spotify")
        XCTAssertEqual(defaults.stringArray(forKey: MusicController.knownKey), ["music", "spotify"])

        let asked = spotify.count("fetchLive")
        let second = makeController()
        XCTAssertEqual(second.state.source, .spotify)
        await second.started()
        XCTAssertEqual(second.state.track?.title, "Theirs")
        XCTAssertEqual(spotify.count("fetchLive"), asked + 1)
    }

    func testAtLaunchAKnownPlayingSpotifyIsShown() async {
        defaults.set(["music", "spotify"], forKey: MusicController.knownKey)
        controller = makeController()
        spotify.live = live(.playing, "Theirs")
        await startWithMusic(.paused)
        XCTAssertEqual(shown, .spotify)
        XCTAssertEqual(title, "Theirs")
    }

    func testAtLaunchAPlayingRememberedPlayerKeepsThePanel() async {
        defaults.set(["music", "spotify"], forKey: MusicController.knownKey)
        controller = makeController()
        spotify.live = live(.playing, "Theirs")
        await startWithMusic(.playing)
        XCTAssertEqual(shown, .music)
        XCTAssertTrue(spotify.calls.isEmpty)
    }

    func testAtLaunchAnUnknownSpotifyIsNotAsked() async {
        spotify.live = live(.playing, "Theirs")
        await startWithMusic()
        XCTAssertEqual(shown, .music)
        XCTAssertTrue(spotify.calls.isEmpty)
    }

    func testGarbageInTheDefaultsMeansMusicAndNobodyKnown() async {
        defaults.set("winamp", forKey: MusicController.activeKey)
        defaults.set(["winamp", 7, "spotify "], forKey: MusicController.knownKey)
        controller = makeController()
        spotify.live = live(.playing, "Theirs")
        await startWithMusic()
        XCTAssertEqual(shown, .music)
        XCTAssertTrue(spotify.calls.isEmpty)
    }

    func testRememberedSpotifyIsForgottenWithoutItsBridge() async {
        defaults.set("spotify", forKey: MusicController.activeKey)
        let musicOnly = MusicController(bridge: music, isRunning: { _ in true }, defaults: defaults)
        XCTAssertEqual(musicOnly.state.source, .music)
    }

    func testWithoutASpotifyBridgeItsNotificationsAreIgnored() async {
        let musicOnly = MusicController(bridge: music, isRunning: { _ in true })
        music.live = live(.paused, "Mine", favorite: false)
        await musicOnly.started()
        await musicOnly.handlePlayerInfo(info("Playing", "Theirs", from: .spotify), from: .spotify)
        XCTAssertEqual(musicOnly.state.source, .music)
        XCTAssertEqual(musicOnly.state.track?.title, "Mine")
    }

    // MARK: - Opening

    func testClickOpensTheSpotifyLinkAndSkipsTheCatalogue() async {
        await startWithMusic()
        await reports(.spotify, .playing, "Theirs")
        let link = URL(string: "spotify:track:3DwQ7abc")!
        spotify.link = link
        pages.page = URL(string: "music://music.apple.com/us/album/lp/1?i=2")
        await controller.openSong()?.value
        XCTAssertEqual(opened.map(\.source), [.spotify, .spotify])
        XCTAssertEqual(opened.map(\.page), [nil, link])
        XCTAssertTrue(pages.requests.isEmpty)
    }

    func testClickWithoutALinkOnlyOpensSpotify() async {
        await startWithMusic()
        await reports(.spotify, .playing, "Theirs")
        await controller.openSong()?.value
        XCTAssertEqual(opened.map(\.source), [.spotify])
        XCTAssertEqual(opened.map(\.page), [nil])
        XCTAssertEqual(spotify.count("revealTrack"), 0)
    }

    func testOpenPlayerOpensTheShownOne() async {
        await startWithMusic()
        controller.openPlayer()
        await reports(.spotify, .playing, "Theirs")
        controller.openPlayer()
        XCTAssertEqual(opened.map(\.source), [.music, .spotify])
    }

    // MARK: - Pictures

    func testSpotifyPictureIsShownAndTheCatalogueIsNotAsked() async throws {
        spotify.artwork = TestImages.png(side: 20)
        catalog.artwork = TestImages.png(side: 30)
        await startWithMusic()
        await reports(.spotify, .playing, "Theirs")
        XCTAssertEqual(controller.state.artwork?.size.width, 20)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(catalog.requests.isEmpty)
    }

    func testSpotifyWithoutAPictureFallsBackToTheCatalogue() async throws {
        spotify.artwork = nil
        catalog.artwork = TestImages.png(side: 30)
        await startWithMusic()
        await reports(.spotify, .playing, "Theirs")
        XCTAssertNil(controller.state.artwork)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(controller.state.artwork?.size.width, 30)
        XCTAssertEqual(catalog.requests, [track("Theirs")])
    }

    func testSamePictureUnderAnotherAlbumIsKeptForSpotify() async {
        spotify.artwork = TestImages.png(side: 20)
        await startWithMusic()
        await reports(.spotify, .playing, "Theirs")
        spotify.live = .success(LiveSnapshot(
            snapshot: PlayerSnapshot(
                status: .playing, track: TrackInfo(title: "Next", artist: "Band", album: "LP (Deluxe)", duration: 200)
            ),
            position: 0
        ))
        await controller.refresh()
        XCTAssertEqual(title, "Next")
        XCTAssertEqual(controller.state.artwork?.size.width, 20, "only Music hands out left-over pictures")
    }

    func testSpotifyPictureWaitsForANotchScreen() async throws {
        spotify.artwork = TestImages.png(side: 20)
        await startWithMusic()
        controller.setCatalogSuspended(true)
        await reports(.spotify, .playing, "Theirs")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(shown, .spotify)
        XCTAssertNil(controller.state.artwork)
        XCTAssertEqual(spotify.count("fetchArtwork"), 0)

        await controller.setCatalogSuspended(false)?.value
        XCTAssertEqual(controller.state.artwork?.size.width, 20)
    }
}
