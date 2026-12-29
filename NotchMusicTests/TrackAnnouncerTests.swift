import XCTest
@testable import NotchMusic

@MainActor
final class TrackAnnouncerTests: XCTestCase {
    private let first = TrackInfo(title: "First", artist: "Artist", album: "Album", duration: 200)
    private let second = TrackInfo(title: "Second", artist: "Artist", album: "Album", duration: 180)
    private let third = TrackInfo(title: "Third", artist: "Artist", album: "Album", duration: 190)
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suite = "TrackAnnouncerTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private func announcer(duration: Duration = .seconds(60)) -> TrackAnnouncer {
        TrackAnnouncer(defaults: defaults, duration: duration)
    }

    func testAnnouncesATrackThatStartsAfterAnother() {
        let announcer = announcer()
        announcer.playerChanged(track: first, status: .playing)
        announcer.playerChanged(track: second, status: .playing)
        XCTAssertEqual(announcer.track, second)
    }

    func testFirstTrackIsNotAnnounced() {
        let announcer = announcer()
        announcer.playerChanged(track: first, status: .playing)
        XCTAssertNil(announcer.track)
    }

    func testPauseAndResumeAreNotAnnounced() {
        let announcer = announcer()
        announcer.playerChanged(track: first, status: .playing)
        announcer.playerChanged(track: first, status: .paused)
        announcer.playerChanged(track: first, status: .playing)
        XCTAssertNil(announcer.track)
    }

    func testSameTrackSeenWithItsDurationIsNotAnnounced() {
        let announcer = announcer()
        var withoutDuration = first
        withoutDuration.duration = 0
        announcer.playerChanged(track: withoutDuration, status: .playing)
        announcer.playerChanged(track: first, status: .playing)
        XCTAssertNil(announcer.track)
    }

    func testTrackChangedOnPauseIsAnnouncedOnceItPlays() {
        let announcer = announcer()
        announcer.playerChanged(track: first, status: .playing)
        announcer.playerChanged(track: second, status: .paused)
        XCTAssertNil(announcer.track)
        announcer.playerChanged(track: second, status: .playing)
        XCTAssertEqual(announcer.track, second)
    }

    func testTrackAfterAStopIsAnnounced() {
        let announcer = announcer()
        announcer.playerChanged(track: first, status: .playing)
        announcer.playerChanged(track: nil, status: .stopped)
        announcer.playerChanged(track: second, status: .playing)
        XCTAssertEqual(announcer.track, second)
    }

    func testAnnouncementEndsAfterItsDuration() async throws {
        let announcer = announcer(duration: .milliseconds(20))
        announcer.playerChanged(track: first, status: .playing)
        let hiding = try XCTUnwrap(announcer.playerChanged(track: second, status: .playing))
        XCTAssertEqual(announcer.track, second)
        await hiding.value
        XCTAssertNil(announcer.track)
    }

    func testNextChangeRestartsTheAnnouncement() async throws {
        let announcer = announcer(duration: .milliseconds(150))
        announcer.playerChanged(track: first, status: .playing)
        let hidingSecond = try XCTUnwrap(announcer.playerChanged(track: second, status: .playing))
        let hidingThird = try XCTUnwrap(announcer.playerChanged(track: third, status: .playing))
        await hidingSecond.value
        XCTAssertEqual(announcer.track, third)
        await hidingThird.value
        XCTAssertNil(announcer.track)
    }

    func testNothingIsAnnouncedWhileThePanelIsExpanded() {
        let announcer = announcer()
        announcer.playerChanged(track: first, status: .playing)
        announcer.isPanelExpanded = true
        announcer.playerChanged(track: second, status: .playing)
        XCTAssertNil(announcer.track)
        // The panel showed it; collapsing must not bring it up late.
        announcer.isPanelExpanded = false
        announcer.playerChanged(track: second, status: .playing)
        XCTAssertNil(announcer.track)
    }

    func testExpandingThePanelEndsTheAnnouncement() {
        let announcer = announcer()
        announcer.playerChanged(track: first, status: .playing)
        announcer.playerChanged(track: second, status: .playing)
        announcer.isPanelExpanded = true
        XCTAssertNil(announcer.track)
    }

    func testIsEnabledByDefaultAndRemembersTheChoice() {
        XCTAssertTrue(announcer().isEnabled)
        announcer().setEnabled(false)
        XCTAssertFalse(announcer().isEnabled)
        XCTAssertEqual(defaults.object(forKey: TrackAnnouncer.enabledKey) as? Bool, false)
    }

    func testDisabledAnnouncesNothing() {
        let announcer = announcer()
        announcer.setEnabled(false)
        announcer.playerChanged(track: first, status: .playing)
        announcer.playerChanged(track: second, status: .playing)
        XCTAssertNil(announcer.track)
    }

    func testDisablingEndsTheAnnouncement() {
        let announcer = announcer()
        announcer.playerChanged(track: first, status: .playing)
        announcer.playerChanged(track: second, status: .playing)
        announcer.setEnabled(false)
        XCTAssertNil(announcer.track)
    }

    func testFollowsThePlayerState() {
        let announcer = announcer()
        let player = PlayerState()
        announcer.follow(player)
        player.status = .playing
        player.track = first
        XCTAssertNil(announcer.track)
        // The controller writes the status before the track.
        player.status = .playing
        player.track = second
        XCTAssertEqual(announcer.track, second)
    }
}
