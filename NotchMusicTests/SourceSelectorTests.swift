import XCTest
@testable import NotchMusic

final class SourceSelectorTests: XCTestCase {
    private var running: Set<PlayerSource> = [.music, .spotify]
    private var isRunning: SourceSelector.Running { { [running] in running.contains($0) } }

    // MARK: - A hidden player

    func testAPlayerThatStartsPlayingIsTheCandidate() {
        var selector = SourceSelector()
        XCTAssertEqual(selector.reported(.playing, by: .spotify, isRunning: isRunning), .spotify)
        XCTAssertEqual(selector.active, .music, "it is only asked: nothing is shown before it answers")
    }

    func testTrackChangeOfTheHiddenPlayerDoesNotSwitch() {
        var selector = SourceSelector()
        _ = selector.reported(.playing, by: .music, isRunning: isRunning)
        _ = selector.reported(.playing, by: .spotify, isRunning: isRunning)
        XCTAssertTrue(selector.answered(.spotify, status: .playing, isRunning: isRunning))
        // Music is still playing and goes on to its next track.
        XCTAssertNil(selector.reported(.playing, by: .music, isRunning: isRunning))
        XCTAssertEqual(selector.active, .spotify)
    }

    func testPausedHiddenPlayerIsNotACandidate() {
        var selector = SourceSelector()
        XCTAssertNil(selector.reported(.paused, by: .spotify, isRunning: isRunning))
        XCTAssertNil(selector.reported(.stopped, by: .spotify, isRunning: isRunning))
    }

    func testHiddenPlayerThatStartsAgainIsACandidateAgain() {
        var selector = SourceSelector()
        _ = selector.reported(.playing, by: .spotify, isRunning: isRunning)
        _ = selector.reported(.paused, by: .spotify, isRunning: isRunning)
        XCTAssertEqual(selector.reported(.playing, by: .spotify, isRunning: isRunning), .spotify)
    }

    // MARK: - The shown player

    func testActivePlayerPausingHandsOverToAPlayingOne() {
        var selector = SourceSelector(active: .spotify, known: [.spotify])
        _ = selector.reported(.playing, by: .spotify, isRunning: isRunning)
        // Music starts later and takes the panel; Spotify goes on playing.
        XCTAssertEqual(selector.reported(.playing, by: .music, isRunning: isRunning), .music)
        XCTAssertTrue(selector.answered(.music, status: .playing, isRunning: isRunning))
        XCTAssertEqual(selector.reported(.paused, by: .music, isRunning: isRunning), .spotify)
    }

    func testActivePlayerPausingKeepsThePanelWhenTheOtherIsSilent() {
        var selector = SourceSelector(known: [.spotify])
        _ = selector.reported(.playing, by: .music, isRunning: isRunning)
        _ = selector.reported(.paused, by: .spotify, isRunning: isRunning)
        XCTAssertNil(selector.reported(.paused, by: .music, isRunning: isRunning))
        XCTAssertNil(selector.reported(.stopped, by: .music, isRunning: isRunning))
    }

    func testActivePlayerPausingIgnoresAPlayerThatQuitWhilePlaying() {
        var selector = SourceSelector()
        _ = selector.reported(.playing, by: .spotify, isRunning: isRunning)
        running = [.music]
        _ = selector.terminated(.spotify, isRunning: isRunning)
        XCTAssertNil(selector.reported(.paused, by: .music, isRunning: isRunning))
    }

    // MARK: - Launching and quitting

    func testKnownPlayerTakesOverWhenTheActiveOneQuits() {
        var selector = SourceSelector(known: [.spotify])
        running = [.spotify]
        XCTAssertEqual(selector.terminated(.music, isRunning: isRunning), .spotify)
    }

    func testUnknownPlayerThatOnlySitsOpenIsLeftAlone() {
        var selector = SourceSelector()
        running = [.spotify]
        XCTAssertNil(selector.terminated(.music, isRunning: isRunning))
        XCTAssertNil(selector.launched(.spotify, isRunning: isRunning))
        XCTAssertNil(selector.candidateAtLaunch(isRunning: isRunning))
    }

    func testQuittingHiddenPlayerChangesNothing() {
        var selector = SourceSelector(known: [.spotify])
        running = [.music]
        XCTAssertNil(selector.terminated(.spotify, isRunning: isRunning))
        XCTAssertEqual(selector.active, .music)
    }

    func testLaunchedKnownPlayerTakesOverAnAbsentOne() {
        let selector = SourceSelector(known: [.spotify])
        running = [.spotify]
        XCTAssertEqual(selector.launched(.spotify, isRunning: isRunning), .spotify)
    }

    func testLaunchedPlayerDoesNotTakeOverARunningOne() {
        let selector = SourceSelector(known: [.spotify])
        XCTAssertNil(selector.launched(.spotify, isRunning: isRunning))
        XCTAssertNil(selector.launched(.music, isRunning: isRunning))
    }

    // MARK: - The answer of the asked player

    func testAnswerOfAPlayingCandidateSwitches() {
        var selector = SourceSelector()
        _ = selector.reported(.playing, by: .music, isRunning: isRunning)
        XCTAssertTrue(selector.answered(.spotify, status: .playing, isRunning: isRunning))
        XCTAssertEqual(selector.active, .spotify)
    }

    func testAnswerOfAPausedCandidateSwitchesOnlyFromAnAbsentPlayer() {
        var selector = SourceSelector()
        XCTAssertFalse(selector.answered(.spotify, status: .paused, isRunning: isRunning))
        XCTAssertEqual(selector.active, .music)
        running = [.spotify]
        XCTAssertTrue(selector.answered(.spotify, status: .paused, isRunning: isRunning))
        XCTAssertEqual(selector.active, .spotify)
    }

    func testAnswerMakesThePlayerKnown() {
        var selector = SourceSelector()
        _ = selector.answered(.spotify, status: .paused, isRunning: isRunning)
        _ = selector.answered(.music, status: .paused, isRunning: isRunning)
        XCTAssertEqual(selector.known, [.music, .spotify])
        XCTAssertEqual(selector.active, .music)
    }

    func testAFailedAskIsRepeatedOnTheNextStart() {
        var selector = SourceSelector()
        XCTAssertEqual(selector.reported(.playing, by: .spotify, isRunning: isRunning), .spotify)
        XCTAssertFalse(selector.failed(.spotify, noAccess: false, isRunning: isRunning))
        XCTAssertEqual(selector.active, .music)
        XCTAssertTrue(selector.known.isEmpty)
        // The next track of the player that could not be asked.
        XCTAssertEqual(selector.reported(.playing, by: .spotify, isRunning: isRunning), .spotify)
    }

    func testRefusedPlayerIsShownOnlyWhenTheOtherIsAbsent() {
        var selector = SourceSelector()
        XCTAssertFalse(selector.failed(.spotify, noAccess: true, isRunning: isRunning))
        XCTAssertEqual(selector.active, .music)
        running = [.spotify]
        XCTAssertFalse(selector.failed(.spotify, noAccess: false, isRunning: isRunning), "only a refusal is worth showing")
        XCTAssertTrue(selector.failed(.spotify, noAccess: true, isRunning: isRunning))
        XCTAssertEqual(selector.active, .spotify)
    }

    // MARK: - At launch

    func testAtLaunchAKnownPlayerIsAskedWhileTheActiveOneIsSilent() {
        var selector = SourceSelector(active: .music, known: [.music, .spotify])
        XCTAssertEqual(selector.candidateAtLaunch(isRunning: isRunning), .spotify)
        _ = selector.answered(.music, status: .paused, isRunning: isRunning)
        XCTAssertEqual(selector.candidateAtLaunch(isRunning: isRunning), .spotify)
        _ = selector.answered(.music, status: .playing, isRunning: isRunning)
        XCTAssertNil(selector.candidateAtLaunch(isRunning: isRunning), "the remembered player is playing")
    }

    func testAtLaunchAnUnknownPlayerIsNotAsked() {
        XCTAssertNil(SourceSelector(active: .music, known: [.music]).candidateAtLaunch(isRunning: isRunning))
    }

    func testAtLaunchAPlayerThatIsNotRunningIsNotAsked() {
        running = [.music]
        XCTAssertNil(SourceSelector(known: [.spotify]).candidateAtLaunch(isRunning: isRunning))
    }

    func testRememberedPlayerIsRestored() {
        XCTAssertEqual(SourceSelector(active: .spotify, known: [.spotify]).active, .spotify)
    }

    // MARK: - A refused player next to a running one

    private func refusedSpotifyNextToAbsentMusic() -> SourceSelector {
        var selector = SourceSelector(known: [.music])
        running = [.spotify]
        _ = selector.reported(.playing, by: .spotify, isRunning: isRunning)
        XCTAssertTrue(selector.failed(.spotify, noAccess: true, isRunning: isRunning))
        return selector
    }

    func testRefusedActivePlayerGivesWayToALaunchedKnownOne() {
        var selector = refusedSpotifyNextToAbsentMusic()
        running = [.music, .spotify]
        XCTAssertEqual(selector.launched(.music, isRunning: isRunning), .music)
        XCTAssertTrue(selector.answered(.music, status: .stopped, isRunning: isRunning))
        XCTAssertEqual(selector.active, .music)
    }

    func testRefusedActivePlayerGivesWayAtLaunch() {
        var selector = refusedSpotifyNextToAbsentMusic()
        running = [.music, .spotify]
        XCTAssertEqual(selector.candidateAtLaunch(isRunning: isRunning), .music)
        XCTAssertTrue(selector.answered(.music, status: .paused, isRunning: isRunning))
    }

    func testRefusedPlayerIsNoLongerKnown() {
        var selector = SourceSelector(known: [.music, .spotify])
        _ = selector.reported(.playing, by: .spotify, isRunning: isRunning)
        XCTAssertFalse(selector.failed(.spotify, noAccess: true, isRunning: isRunning))
        XCTAssertEqual(selector.known, [.music], "it must not be asked again while it only sits open")
    }

    func testAPlayerThatOnlyFailedStaysKnown() {
        var selector = SourceSelector(known: [.music, .spotify])
        _ = selector.failed(.spotify, noAccess: false, isRunning: isRunning)
        XCTAssertEqual(selector.known, [.music, .spotify])
    }

    func testActivePlayerRefusedLaterNamesTheKnownOne() {
        var selector = SourceSelector(known: [.music, .spotify])
        XCTAssertEqual(selector.denied(.music, isRunning: isRunning), .spotify)
        XCTAssertEqual(selector.active, .music, "it is only asked")
        XCTAssertTrue(selector.answered(.spotify, status: .paused, isRunning: isRunning))
        XCTAssertEqual(selector.active, .spotify)
    }

    func testActivePlayerRefusedLaterKeepsThePanelNextToAnUnknownOne() {
        var selector = SourceSelector(known: [.music])
        XCTAssertNil(selector.denied(.music, isRunning: isRunning))
    }

    func testAnAnswerEndsTheRefusal() {
        var selector = SourceSelector(known: [.music, .spotify])
        _ = selector.denied(.music, isRunning: isRunning)
        XCTAssertFalse(selector.answered(.music, status: .paused, isRunning: isRunning))
        // Music answers again, so a paused Spotify has no reason to take the panel.
        XCTAssertFalse(selector.answered(.spotify, status: .paused, isRunning: isRunning))
        XCTAssertEqual(selector.active, .music)
    }

    func testTwoRefusedPlayersChangeNothing() {
        var selector = SourceSelector(known: [.music, .spotify])
        _ = selector.denied(.music, isRunning: isRunning)
        XCTAssertFalse(selector.failed(.spotify, noAccess: true, isRunning: isRunning))
        XCTAssertEqual(selector.active, .music)
    }
}
