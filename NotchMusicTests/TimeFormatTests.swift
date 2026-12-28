import XCTest
@testable import NotchMusic

final class TimeFormatTests: XCTestCase {
    func testClock() {
        XCTAssertEqual(TimeFormat.clock(72), "1:12")
        XCTAssertEqual(TimeFormat.clock(0), "0:00")
        XCTAssertEqual(TimeFormat.clock(3723), "1:02:03")
        XCTAssertEqual(TimeFormat.clock(59.9), "0:59")
    }

    func testClockWithInvalidInput() {
        XCTAssertEqual(TimeFormat.clock(-5), "0:00")
        XCTAssertEqual(TimeFormat.clock(.nan), "0:00")
        XCTAssertEqual(TimeFormat.clock(.infinity), "0:00")
    }

    func testRemaining() {
        XCTAssertEqual(TimeFormat.remaining(position: 72, duration: 223), "-2:31")
        XCTAssertEqual(TimeFormat.remaining(position: 300, duration: 223), "-0:00")
        XCTAssertEqual(TimeFormat.remaining(position: 10, duration: 0), "-0:00")
    }
}
