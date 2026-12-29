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

    func testEveryBarRunsItsOwnPattern() throws {
        let view = EqualizerBarsView()
        view.isAnimating = true
        for (index, bar) in view.bars.enumerated() {
            let animation = try XCTUnwrap(bar.animation(forKey: EqualizerBarsView.animationKey) as? CAKeyframeAnimation)
            let loop = EqualizerPattern.loop(bar: index)
            XCTAssertEqual(animation.keyPath, "transform.scale.y")
            XCTAssertEqual(animation.values as? [CGFloat], loop.values)
            XCTAssertEqual(animation.keyTimes?.map(\.doubleValue), loop.keyTimes)
            XCTAssertEqual(animation.duration, loop.duration)
            XCTAssertEqual(animation.repeatCount, .infinity)
        }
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

    // MARK: - Live levels

    private let resting = 3.0 / 14.0

    private func height(_ level: Double) -> Double {
        resting + level * (1 - resting)
    }

    func testLiveLevelsSetTheBarHeights() {
        let view = EqualizerBarsView()
        view.isAnimating = true
        view.levels = [1, 0.5, 0, 0.25]
        XCTAssertEqual(bouncing(view), 0)
        for (bar, level) in zip(view.bars, [1, 0.5, 0, 0.25]) {
            XCTAssertEqual(bar.transform.m22, height(level), accuracy: 0.001)
        }
    }

    func testLiveBarsFallGradually() {
        let view = EqualizerBarsView()
        view.isAnimating = true
        view.levels = [1, 1, 1, 1]
        view.levels = [0, 0, 0, 1]
        XCTAssertEqual(view.bars[0].transform.m22, height(0.75), accuracy: 0.001)
        XCTAssertEqual(view.bars[3].transform.m22, height(1), accuracy: 0.001)
        view.levels = [0.9, 0, 0, 0]
        XCTAssertEqual(view.bars[0].transform.m22, height(0.9), accuracy: 0.001)
        XCTAssertEqual(view.bars[1].transform.m22, height(0.5625), accuracy: 0.001)
    }

    func testBarsReturnToThePatternWithoutLiveLevels() {
        let view = EqualizerBarsView()
        view.isAnimating = true
        view.levels = [1, 1, 1, 1]
        view.levels = nil
        XCTAssertEqual(bouncing(view), 4)
        for bar in view.bars {
            XCTAssertEqual(bar.transform.m22, resting, accuracy: 0.001)
        }
    }

    func testLiveLevelsDoNotLiftPausedBars() {
        let view = EqualizerBarsView()
        view.levels = [1, 1, 1, 1]
        XCTAssertEqual(bouncing(view), 0)
        for bar in view.bars {
            XCTAssertEqual(bar.transform.m22, resting, accuracy: 0.001)
        }
    }

    func testPausingDropsLiveBars() {
        let view = EqualizerBarsView()
        view.isAnimating = true
        view.levels = [1, 1, 1, 1]
        view.isAnimating = false
        XCTAssertEqual(bouncing(view), 0)
        for bar in view.bars {
            XCTAssertEqual(bar.transform.m22, resting, accuracy: 0.001)
        }
    }

    func testResumingWithLiveLevelsSkipsThePattern() {
        let view = EqualizerBarsView()
        view.levels = [0.5, 0.5, 0.5, 0.5]
        view.isAnimating = true
        XCTAssertEqual(bouncing(view), 0)
        XCTAssertEqual(view.bars[0].transform.m22, height(0.5), accuracy: 0.001)
    }

    func testAfterAPauseLiveBarsStartFromTheBottom() {
        let view = EqualizerBarsView()
        view.isAnimating = true
        view.levels = [1, 1, 1, 1]
        view.isAnimating = false
        view.levels = [0, 0, 0, 0]
        view.isAnimating = true
        XCTAssertEqual(view.bars[0].transform.m22, resting, accuracy: 0.001)
    }

    func testOddLevelListsAreHarmless() {
        let view = EqualizerBarsView()
        view.isAnimating = true
        view.levels = [2, -1]
        XCTAssertEqual(view.bars[0].transform.m22, 1, accuracy: 0.001)
        XCTAssertEqual(view.bars[1].transform.m22, resting, accuracy: 0.001)
        XCTAssertEqual(view.bars[3].transform.m22, resting, accuracy: 0.001)
    }
}
