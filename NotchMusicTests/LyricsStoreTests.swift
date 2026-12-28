import XCTest
@testable import NotchMusic

@MainActor
private final class Gate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var isOpen = false

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func open() {
        isOpen = true
        continuation?.resume()
        continuation = nil
    }
}

@MainActor
private final class FakeProvider: LyricsProvider {
    struct Failure: Error {}

    var replies: [String: Result<SyncedLyrics?, Failure>] = [:]
    var gates: [String: Gate] = [:]
    private(set) var requested: [String] = []

    func syncedLyrics(for track: TrackInfo) async throws -> SyncedLyrics? {
        requested.append(track.title)
        await gates[track.title]?.wait()
        return try (replies[track.title] ?? .success(nil)).get()
    }
}

@MainActor
final class LyricsStoreTests: XCTestCase {
    private var provider: FakeProvider!
    private var defaults: UserDefaults!
    private var suiteName: String!
    private var store: LyricsStore!
    private let lyricsA = SyncedLyrics(lrc: "[00:01.00] a")!

    override func setUp() async throws {
        provider = FakeProvider()
        suiteName = "LyricsStoreTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        store = LyricsStore(provider: provider, defaults: defaults, requestDelay: .zero, durationGrace: .milliseconds(20))
        provider.replies["A"] = .success(lyricsA)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func track(_ title: String, duration: TimeInterval = 200) -> TrackInfo {
        TrackInfo(title: title, artist: "Artist", album: "Album", duration: duration)
    }

    func testLoadsLyricsForNewTrack() async {
        await store.trackChanged(track("A"))?.value
        XCTAssertEqual(store.lyrics, lyricsA)
        XCTAssertTrue(store.showsLyrics)
    }

    func testTrackWithoutLyricsShowsNothing() async {
        await store.trackChanged(track("B"))?.value
        XCTAssertNil(store.lyrics)
        XCTAssertFalse(store.showsLyrics)
    }

    func testSameTrackIsNotRequestedAgain() async {
        await store.trackChanged(track("A"))?.value
        await store.trackChanged(track("A"))?.value
        XCTAssertEqual(provider.requested, ["A"])
        XCTAssertEqual(store.lyrics, lyricsA)
    }

    func testKnownTrackIsServedFromMemory() async {
        await store.trackChanged(track("A"))?.value
        await store.trackChanged(track("B"))?.value
        XCTAssertNil(store.trackChanged(track("A")))
        XCTAssertEqual(store.lyrics, lyricsA)
        XCTAssertTrue(store.showsLyrics)
        XCTAssertEqual(provider.requested, ["A", "B"])
    }

    func testMissingLyricsAreRememberedToo() async {
        await store.trackChanged(track("B"))?.value
        await store.trackChanged(track("A"))?.value
        XCTAssertNil(store.trackChanged(track("B")))
        XCTAssertEqual(provider.requested, ["B", "A"])
        XCTAssertFalse(store.showsLyrics)
    }

    func testKeepsRoomWhileNextTrackLoads() async {
        await store.trackChanged(track("A"))?.value
        let gate = Gate()
        provider.gates["B"] = gate

        let loading = store.trackChanged(track("B"))
        XCTAssertNil(store.lyrics)
        XCTAssertTrue(store.showsLyrics)

        gate.open()
        await loading?.value
        XCTAssertFalse(store.showsLyrics)
    }

    func testLateAnswerForPreviousTrackIsDropped() async {
        let gate = Gate()
        provider.gates["A"] = gate

        let first = store.trackChanged(track("A"))
        await store.trackChanged(track("B"))?.value
        gate.open()
        await first?.value

        XCTAssertNil(store.lyrics)
        XCTAssertFalse(store.showsLyrics)
    }

    func testSkippedTrackIsNotRequested() async {
        let patient = LyricsStore(
            provider: provider, defaults: defaults, requestDelay: .milliseconds(50), durationGrace: .milliseconds(20)
        )
        let skipped = patient.trackChanged(track("B"))
        let kept = patient.trackChanged(track("A"))
        await skipped?.value
        await kept?.value
        XCTAssertEqual(provider.requested, ["A"])
        XCTAssertEqual(patient.lyrics, lyricsA)
    }

    func testKeepsRoomBrieflyForTrackWithoutDuration() async {
        await store.trackChanged(track("A"))?.value
        let waiting = store.trackChanged(track("", duration: 0))
        XCTAssertNil(store.lyrics)
        XCTAssertTrue(store.showsLyrics)

        await waiting?.value
        XCTAssertFalse(store.showsLyrics)
    }

    func testPassingTrackWithoutDurationDoesNotShrinkThePanel() async throws {
        provider.replies["C"] = .success(lyricsA)
        await store.trackChanged(track("A"))?.value
        var shown: [Bool] = []
        let sink = store.$showsLyrics.sink { shown.append($0) }
        defer { sink.cancel() }

        store.trackChanged(track("", duration: 0))
        await store.trackChanged(track("C"))?.value
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertFalse(shown.contains(false), "\(shown)")
        XCTAssertEqual(store.lyrics, lyricsA)
    }

    func testSuspendedSendsNothing() async {
        store.setSuspended(true)
        await store.trackChanged(track("A"))?.value
        XCTAssertTrue(provider.requested.isEmpty)
        XCTAssertFalse(store.showsLyrics)
    }

    func testResumingLoadsTheCurrentTrack() async {
        store.setSuspended(true)
        store.trackChanged(track("A"))
        await store.setSuspended(false)?.value
        XCTAssertEqual(store.lyrics, lyricsA)
        XCTAssertTrue(store.showsLyrics)
    }

    func testClearsWhenNothingIsLoaded() async {
        await store.trackChanged(track("A"))?.value
        store.trackChanged(nil)
        XCTAssertNil(store.lyrics)
        XCTAssertFalse(store.showsLyrics)
    }

    func testRadioIsNotRequested() async {
        await store.trackChanged(track("A", duration: 0))?.value
        XCTAssertTrue(provider.requested.isEmpty)
        XCTAssertFalse(store.showsLyrics)
    }

    func testLoadsOnceTheDurationIsKnown() async {
        await store.trackChanged(track("A", duration: 0))?.value
        await store.trackChanged(track("A", duration: 200))?.value
        XCTAssertEqual(provider.requested, ["A"])
        XCTAssertEqual(store.lyrics, lyricsA)
    }

    func testFailureIsNotRemembered() async {
        provider.replies["A"] = .failure(FakeProvider.Failure())
        await store.trackChanged(track("A"))?.value
        XCTAssertFalse(store.showsLyrics)

        await store.trackChanged(track("B"))?.value
        provider.replies["A"] = .success(lyricsA)
        await store.trackChanged(track("A"))?.value
        XCTAssertEqual(provider.requested, ["A", "B", "A"])
        XCTAssertEqual(store.lyrics, lyricsA)
    }

    func testEnabledByDefault() {
        XCTAssertTrue(store.isEnabled)
    }

    func testDisabledSendsNothing() async {
        store.setEnabled(false)
        await store.trackChanged(track("A"))?.value
        XCTAssertTrue(provider.requested.isEmpty)
        XCTAssertNil(store.lyrics)
        XCTAssertFalse(store.showsLyrics)
    }

    func testEnablingLoadsTheCurrentTrack() async {
        store.setEnabled(false)
        store.trackChanged(track("A"))
        await store.setEnabled(true)?.value
        XCTAssertEqual(store.lyrics, lyricsA)
        XCTAssertTrue(store.showsLyrics)
    }

    func testDisablingClears() async {
        await store.trackChanged(track("A"))?.value
        store.setEnabled(false)
        XCTAssertNil(store.lyrics)
        XCTAssertFalse(store.showsLyrics)
    }

    func testSettingIsRemembered() {
        store.setEnabled(false)
        XCTAssertFalse(LyricsStore(provider: provider, defaults: defaults).isEnabled)
    }

    func testFollowsThePlayerTrack() async throws {
        let player = PlayerState()
        store.follow(player)
        player.track = track("A")
        for _ in 0..<100 where store.lyrics == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(store.lyrics, lyricsA)

        player.track = nil
        XCTAssertNil(store.lyrics)
        XCTAssertFalse(store.showsLyrics)
    }
}
