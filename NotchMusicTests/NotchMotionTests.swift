import SwiftUI
import XCTest
@testable import NotchMusic

final class NotchMotionTests: XCTestCase {
    /// The largest distance the spring travels past its target on the way from `distance` away.
    private func overshoot(of spring: Spring, distance: Double) -> Double {
        stride(from: 0.0, through: 3.0, by: 0.002)
            .map { spring.value(target: distance, initialVelocity: 0, time: $0) - distance }
            .max() ?? 0
    }

    func testShrinkingNeverPassesTheTarget() {
        // Expanded with lyrics down to the notch: 168 pt.
        XCTAssertLessThan(overshoot(of: NotchMotion.shrink, distance: 168), 0.05)
    }

    func testShrinkingSettlesAsFastAsGrowing() {
        let left = abs(NotchMotion.shrink.value(target: 168.0, initialVelocity: 0, time: 0.5) - 168)
        XCTAssertLessThan(left, 1)
    }

    func testGrowingKeepsItsBounce() {
        XCTAssertGreaterThan(overshoot(of: NotchMotion.grow, distance: 168), 1)
    }
}
