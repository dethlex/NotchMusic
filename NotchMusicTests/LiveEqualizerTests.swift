import XCTest
@testable import NotchMusic

final class FakeAudioTap: AudioTap {
    private(set) var isStarted = false
    private(set) var startCount = 0
    private var handler: ((UnsafeBufferPointer<Float>, Double) -> Void)?

    func start(handler: @escaping (UnsafeBufferPointer<Float>, Double) -> Void) {
        isStarted = true
        startCount += 1
        self.handler = handler
    }

    func stop() {
        isStarted = false
    }

    /// Delivers even after `stop`, as a callback already on its way would.
    func send(_ samples: [Float], sampleRate: Double = 48000) {
        TestSound.chunks(of: samples) { handler?($0, sampleRate) }
    }
}

@MainActor
final class LiveEqualizerTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!
    private var taps: [FakeAudioTap] = []
    private var tapped: [PlayerSource] = []
    private var received: [[Float]?] = []

    override func setUp() {
        suite = "LiveEqualizerTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        taps = []
        tapped = []
        received = []
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private func equalizer(enabled: Bool = true, available: Bool = true) -> LiveEqualizer {
        defaults.set(enabled, forKey: LiveEqualizer.enabledKey)
        let makeTap: ((PlayerSource) -> AudioTap)? = available ? { [unowned self] in
            self.tapped.append($0)
            let tap = FakeAudioTap()
            self.taps.append(tap)
            return tap
        } : nil
        let equalizer = LiveEqualizer(defaults: defaults, makeTap: makeTap, frameInterval: 3600)
        equalizer.sink = { [unowned self] in self.received.append($0) }
        return equalizer
    }

    private var runningTaps: Int { taps.filter(\.isStarted).count }

    func testItIsOffUntilTurnedOn() {
        let equalizer = LiveEqualizer(defaults: defaults, makeTap: { _ in FakeAudioTap() }, frameInterval: 3600)
        XCTAssertTrue(equalizer.isAvailable)
        XCTAssertFalse(equalizer.isEnabled)
    }

    func testNothingListensWhileItIsOff() {
        let equalizer = equalizer(enabled: false)
        equalizer.statusChanged(.playing)
        XCTAssertTrue(taps.isEmpty)
    }

    func testItListensWhileMusicPlays() {
        let equalizer = equalizer()
        XCTAssertTrue(taps.isEmpty)
        equalizer.statusChanged(.playing)
        XCTAssertEqual(runningTaps, 1)
    }

    func testTurningItOnWhileMusicPlaysStartsAtOnce() {
        let equalizer = equalizer(enabled: false)
        equalizer.statusChanged(.playing)
        equalizer.setEnabled(true)
        XCTAssertEqual(runningTaps, 1)
    }

    func testItStopsListeningOnPause() {
        let equalizer = equalizer()
        equalizer.statusChanged(.playing)
        equalizer.statusChanged(.paused)
        XCTAssertEqual(runningTaps, 0)
    }

    func testItStopsListeningWhenTurnedOff() {
        let equalizer = equalizer()
        equalizer.statusChanged(.playing)
        equalizer.setEnabled(false)
        XCTAssertEqual(runningTaps, 0)
    }

    func testItDoesNotListenWithoutANotch() {
        let equalizer = equalizer()
        equalizer.hasNotch = false
        equalizer.statusChanged(.playing)
        XCTAssertTrue(taps.isEmpty)

        equalizer.hasNotch = true
        XCTAssertEqual(runningTaps, 1)

        equalizer.hasNotch = false
        XCTAssertEqual(runningTaps, 0)
    }

    func testARepeatedStatusDoesNotRestartTheTap() {
        let equalizer = equalizer()
        equalizer.statusChanged(.playing)
        equalizer.statusChanged(.playing)
        XCTAssertEqual(taps.count, 1)
        XCTAssertEqual(taps[0].startCount, 1)
    }

    func testNothingIsShownBeforeTheFirstSound() {
        let equalizer = equalizer()
        equalizer.statusChanged(.playing)
        taps[0].send(TestSound.silence())
        equalizer.tick()
        XCTAssertEqual(received.count, 1)
        XCTAssertNil(received[0])
    }

    func testSoundReachesTheBars() throws {
        let equalizer = equalizer()
        equalizer.statusChanged(.playing)
        taps[0].send(TestSound.sine(1600))
        equalizer.tick()
        let levels = try XCTUnwrap(received.last ?? nil)
        XCTAssertEqual(levels.count, 4)
        XCTAssertEqual(levels[2], 1, accuracy: 0.05)
    }

    func testTheBarsAreReleasedWhenListeningStops() {
        let equalizer = equalizer()
        equalizer.statusChanged(.playing)
        taps[0].send(TestSound.sine(1600))
        equalizer.tick()
        equalizer.statusChanged(.paused)
        XCTAssertEqual(received.count, 2)
        XCTAssertNil(received[1])
    }

    func testNothingIsShownOnceStopped() {
        let equalizer = equalizer()
        equalizer.statusChanged(.playing)
        taps[0].send(TestSound.sine(1600))
        equalizer.statusChanged(.paused)
        received = []
        equalizer.tick()
        XCTAssertTrue(received.isEmpty)
    }

    func testEveryRunStartsUnheard() {
        let equalizer = equalizer()
        equalizer.statusChanged(.playing)
        taps[0].send(TestSound.sine(1600))
        equalizer.statusChanged(.paused)
        equalizer.statusChanged(.playing)
        XCTAssertEqual(taps.count, 2)

        // A callback of the stopped tap that was already on its way.
        taps[0].send(TestSound.sine(1600))
        received = []
        equalizer.tick()
        XCTAssertEqual(received.count, 1)
        XCTAssertNil(received[0])
    }

    func testTheChoiceIsRemembered() {
        let first = equalizer(enabled: false)
        first.setEnabled(true)
        XCTAssertTrue(first.isEnabled)
        let second = LiveEqualizer(defaults: defaults, makeTap: { _ in FakeAudioTap() }, frameInterval: 3600)
        XCTAssertTrue(second.isEnabled)
    }

    func testItCannotBeTurnedOnWhereTapsAreMissing() {
        let equalizer = equalizer(enabled: true, available: false)
        XCTAssertFalse(equalizer.isAvailable)
        XCTAssertFalse(equalizer.isEnabled)
        equalizer.setEnabled(true)
        XCTAssertFalse(equalizer.isEnabled)
        equalizer.statusChanged(.playing)
        XCTAssertTrue(taps.isEmpty)
    }

    func testItFollowsThePlayer() {
        let equalizer = equalizer()
        let player = PlayerState()
        equalizer.follow(player)
        player.status = .playing
        XCTAssertEqual(runningTaps, 1)
        player.status = .stopped
        XCTAssertEqual(runningTaps, 0)
    }

    // MARK: - Two players

    func testItListensToTheShownPlayer() {
        let equalizer = equalizer()
        equalizer.sourceChanged(.spotify)
        XCTAssertTrue(taps.isEmpty)
        equalizer.statusChanged(.playing)
        XCTAssertEqual(tapped, [.spotify])
    }

    func testAnotherPlayerTakingThePanelMovesTheTap() {
        let equalizer = equalizer()
        equalizer.statusChanged(.playing)
        received = []
        equalizer.sourceChanged(.spotify)
        XCTAssertEqual(tapped, [.music, .spotify])
        XCTAssertFalse(taps[0].isStarted)
        XCTAssertTrue(taps[1].isStarted)
        XCTAssertEqual(received.count, 1, "the bars are released until the new player is heard")
        XCTAssertNil(received[0])
    }

    func testTheOldPlayersSoundDoesNotReachTheBarsAfterASwitch() throws {
        let equalizer = equalizer()
        equalizer.statusChanged(.playing)
        equalizer.sourceChanged(.spotify)
        received = []
        taps[0].send(TestSound.sine(1600))
        equalizer.tick()
        XCTAssertEqual(received.count, 1)
        XCTAssertNil(received[0])
    }

    func testTheSamePlayerAgainDoesNotRestartTheTap() {
        let equalizer = equalizer()
        equalizer.statusChanged(.playing)
        equalizer.sourceChanged(.music)
        XCTAssertEqual(taps.count, 1)
        XCTAssertEqual(taps[0].startCount, 1)
    }

    func testAPlayerSwitchWhileNothingPlaysStartsNothing() {
        let equalizer = equalizer()
        equalizer.statusChanged(.paused)
        equalizer.sourceChanged(.spotify)
        XCTAssertTrue(taps.isEmpty)
    }

    func testItFollowsThePlayersSource() {
        let equalizer = equalizer()
        let player = PlayerState()
        equalizer.follow(player)
        player.status = .playing
        player.source = .spotify
        XCTAssertEqual(tapped, [.music, .spotify])
        XCTAssertEqual(runningTaps, 1)
    }
}
