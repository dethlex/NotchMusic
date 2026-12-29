import XCTest
@testable import NotchMusic

final class EqualizerPatternTests: XCTestCase {
    private let loops = (0..<4).map(EqualizerPattern.loop(bar:))

    func testEveryLoopHasManySteps() {
        for loop in loops {
            XCTAssertGreaterThanOrEqual(loop.values.count, 12)
            XCTAssertEqual(loop.values.count, loop.keyTimes.count)
        }
    }

    func testLoopsAreSeamless() {
        for loop in loops {
            XCTAssertEqual(loop.values.first, loop.values.last)
        }
    }

    func testHeightsStayInsideTheBar() {
        for value in loops.flatMap(\.values) {
            XCTAssertGreaterThanOrEqual(value, 0.2)
            XCTAssertLessThanOrEqual(value, 1.0)
        }
    }

    func testNeighbouringHeightsDiffer() {
        for loop in loops {
            for (previous, next) in zip(loop.values, loop.values.dropFirst()) {
                XCTAssertGreaterThanOrEqual(abs(next - previous), 0.15)
            }
        }
    }

    func testKeyTimesRunFromZeroToOne() {
        for loop in loops {
            XCTAssertEqual(loop.keyTimes.first, 0)
            XCTAssertEqual(loop.keyTimes.last, 1)
            for (previous, next) in zip(loop.keyTimes, loop.keyTimes.dropFirst()) {
                XCTAssertGreaterThan(next, previous)
            }
        }
    }

    func testStepsAreUneven() {
        for loop in loops {
            let steps = zip(loop.keyTimes, loop.keyTimes.dropFirst()).map { $1 - $0 }
            XCTAssertGreaterThan(steps.max()! / steps.min()!, 1.3)
        }
    }

    func testBarsDoNotShareALoop() {
        XCTAssertEqual(Set(loops.map(\.duration)).count, 4)
        XCTAssertEqual(Set(loops.map(\.values)).count, 4)
        for loop in loops {
            XCTAssertGreaterThanOrEqual(loop.duration, 2.5)
            XCTAssertLessThanOrEqual(loop.duration, 5)
        }
    }

    func testLoopsAreTheSameOnEveryCall() {
        XCTAssertEqual(EqualizerPattern.loop(bar: 2).values, EqualizerPattern.loop(bar: 2).values)
        XCTAssertEqual(EqualizerPattern.loop(bar: 2).keyTimes, EqualizerPattern.loop(bar: 2).keyTimes)
    }
}
