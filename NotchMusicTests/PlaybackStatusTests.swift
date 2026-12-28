import XCTest
@testable import NotchMusic

final class PlaybackStatusTests: XCTestCase {
    func testEarsAreShownWhileThereIsATrack() {
        XCTAssertTrue(PlaybackStatus.playing.showsEars)
        XCTAssertTrue(PlaybackStatus.paused.showsEars)
    }

    func testEarsAreHiddenWithoutPlayback() {
        XCTAssertFalse(PlaybackStatus.stopped.showsEars)
        XCTAssertFalse(PlaybackStatus.notRunning.showsEars)
        XCTAssertFalse(PlaybackStatus.noAccess.showsEars)
    }
}
