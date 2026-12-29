import XCTest
@testable import NotchMusic

@MainActor
final class EqualizerBarsViewTests: XCTestCase {
    private func bouncing(_ view: EqualizerBarsView) -> Int {
        view.bars.filter { $0.animation(forKey: EqualizerBarsView.animationKey) != nil }.count
    }

    func testBarsRestAsLowDotsByDefault() {
        let view = EqualizerBarsView()
        XCTAssertEqual(view.bars.count, 4)
        XCTAssertEqual(bouncing(view), 0)
        for bar in view.bars {
            XCTAssertEqual(bar.transform.m22, 3.0 / 14.0, accuracy: 0.001)
            XCTAssertEqual(bar.frame.minY, 0, accuracy: 0.001)
        }
    }

    func testBarsAreWhiteByDefault() {
        let view = EqualizerBarsView()
        for bar in view.bars {
            XCTAssertEqual(bar.backgroundColor, NSColor.white.withAlphaComponent(0.9).cgColor)
        }
    }

    func testBarsTakeTheTint() {
        let view = EqualizerBarsView()
        let tint = NSColor(srgbRed: 1, green: 0.4, blue: 0.2, alpha: 1)
        view.tint = tint
        for bar in view.bars {
            XCTAssertEqual(bar.backgroundColor, tint.withAlphaComponent(0.9).cgColor)
        }
        view.tint = .white
        XCTAssertEqual(view.bars.first?.backgroundColor, NSColor.white.withAlphaComponent(0.9).cgColor)
    }

    func testBarsBounceWhilePlaying() {
        let view = EqualizerBarsView()
        view.isAnimating = true
        XCTAssertEqual(bouncing(view), 4)
    }

    func testBarsStopOnPause() {
        let view = EqualizerBarsView()
        view.isAnimating = true
        view.isAnimating = false
        XCTAssertEqual(bouncing(view), 0)
    }

    func testBarsBounceAgainAfterResume() {
        let view = EqualizerBarsView()
        view.isAnimating = true
        view.isAnimating = false
        view.isAnimating = true
        XCTAssertEqual(bouncing(view), 4)
    }
}
