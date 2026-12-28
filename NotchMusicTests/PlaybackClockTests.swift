import XCTest
@testable import NotchMusic

final class PlaybackClockTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)

    private func clock(position: TimeInterval = 10, duration: TimeInterval = 100, isPlaying: Bool = true) -> PlaybackClock {
        PlaybackClock(position: position, measuredAt: t0, duration: duration, isPlaying: isPlaying)
    }

    func testAdvancesWhilePlaying() {
        XCTAssertEqual(clock().position(at: t0.addingTimeInterval(5)), 15)
    }

    func testFrozenWhenPaused() {
        XCTAssertEqual(clock(isPlaying: false).position(at: t0.addingTimeInterval(5)), 10)
    }

    func testClampedToDuration() {
        let later = t0.addingTimeInterval(500)
        XCTAssertEqual(clock().position(at: later), 100)
        XCTAssertEqual(clock().fraction(at: later), 1)
    }

    func testNegativePositionClampedToZero() {
        XCTAssertEqual(clock(position: -3, isPlaying: false).position(at: t0), 0)
    }

    func testZeroDurationFractionIsZero() {
        let unknown = clock(duration: 0)
        XCTAssertEqual(unknown.fraction(at: t0.addingTimeInterval(5)), 0)
        XCTAssertEqual(unknown.position(at: t0.addingTimeInterval(5)), 15)
    }
}
