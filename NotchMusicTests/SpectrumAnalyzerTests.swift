import XCTest
@testable import NotchMusic

enum TestSound {
    static func sine(
        _ frequency: Double, amplitude: Float = 0.5, sampleRate: Double = 48000, seconds: Double = 0.2
    ) -> [Float] {
        (0..<Int(sampleRate * seconds)).map {
            amplitude * Float(sin(2 * Double.pi * frequency * Double($0) / sampleRate))
        }
    }

    static func silence(seconds: Double = 0.2, sampleRate: Double = 48000) -> [Float] {
        [Float](repeating: 0, count: Int(sampleRate * seconds))
    }

    /// Feeds the samples the way a tap delivers them, 512 at a time; calls `each` with every chunk.
    static func chunks(of samples: [Float], _ each: (UnsafeBufferPointer<Float>) -> Void) {
        samples.withUnsafeBufferPointer { all in
            var start = 0
            while start < all.count {
                let end = min(start + 512, all.count)
                each(UnsafeBufferPointer(rebasing: all[start..<end]))
                start = end
            }
        }
    }
}

final class SpectrumAnalyzerTests: XCTestCase {
    @discardableResult
    private func feed(_ samples: [Float], to analyzer: SpectrumAnalyzer) -> [Float] {
        var levels: [Float] = []
        TestSound.chunks(of: samples) { levels = analyzer.process($0) }
        return levels
    }

    func testThereAreFourBands() {
        let analyzer = SpectrumAnalyzer(sampleRate: 48000)
        XCTAssertEqual(feed(TestSound.sine(1000), to: analyzer).count, 4)
        XCTAssertEqual(SpectrumAnalyzer.bandCount, 4)
    }

    func testASineLiftsItsOwnBandHighest() {
        for (band, frequency) in [100.0, 400, 1600, 6000].enumerated() {
            let levels = feed(TestSound.sine(frequency), to: SpectrumAnalyzer(sampleRate: 48000))
            XCTAssertEqual(levels[band], 1, accuracy: 0.05, "\(frequency) Hz")
            for other in levels.indices where other != band {
                XCTAssertLessThan(levels[other], 0.5, "\(frequency) Hz, band \(other)")
            }
        }
    }

    func testBandsFarFromTheSineStayDown() {
        let bass = feed(TestSound.sine(100), to: SpectrumAnalyzer(sampleRate: 48000))
        XCTAssertEqual(bass[2], 0)
        XCTAssertEqual(bass[3], 0)
        let treble = feed(TestSound.sine(6000), to: SpectrumAnalyzer(sampleRate: 48000))
        XCTAssertEqual(treble[0], 0)
        XCTAssertEqual(treble[1], 0)
        XCTAssertEqual(treble[2], 0)
    }

    func testSilenceKeepsEveryBandDown() {
        let analyzer = SpectrumAnalyzer(sampleRate: 48000)
        XCTAssertEqual(feed(TestSound.silence(), to: analyzer), [0, 0, 0, 0])
        XCTAssertFalse(analyzer.heardSound)
    }

    func testAnySoundIsRemembered() {
        let analyzer = SpectrumAnalyzer(sampleRate: 48000)
        feed(TestSound.sine(1000, amplitude: 0.0001, seconds: 0.02), to: analyzer)
        feed(TestSound.silence(), to: analyzer)
        XCTAssertTrue(analyzer.heardSound)
    }

    func testQuietMusicStillFillsTheBar() {
        let quiet = feed(TestSound.sine(1600, amplitude: 0.01), to: SpectrumAnalyzer(sampleRate: 48000))
        let loud = feed(TestSound.sine(1600, amplitude: 0.9), to: SpectrumAnalyzer(sampleRate: 48000))
        XCTAssertEqual(quiet[2], 1, accuracy: 0.05)
        XCTAssertEqual(loud[2], 1, accuracy: 0.05)
    }

    func testABandIsShownAgainstItsRecentPeak() {
        let analyzer = SpectrumAnalyzer(sampleRate: 48000)
        feed(TestSound.sine(1600, amplitude: 0.5), to: analyzer)
        // 10 dB quieter than the peak just seen.
        let rightAfter = feed(TestSound.sine(1600, amplitude: 0.158), to: analyzer)[2]
        XCTAssertGreaterThan(rightAfter, 0.1)
        XCTAssertLessThan(rightAfter, 0.5)
        let later = feed(TestSound.sine(1600, amplitude: 0.158, seconds: 3), to: analyzer)[2]
        XCTAssertGreaterThan(later, rightAfter + 0.2)
    }

    func testLevelsStayBetweenZeroAndOne() {
        let analyzer = SpectrumAnalyzer(sampleRate: 48000)
        var generator = SystemRandomNumberGenerator()
        let noise = (0..<9600).map { _ in Float.random(in: -1...1, using: &generator) }
        TestSound.chunks(of: noise) { chunk in
            for level in analyzer.process(chunk) {
                XCTAssertGreaterThanOrEqual(level, 0)
                XCTAssertLessThanOrEqual(level, 1)
            }
        }
    }

    func testBandsFollowTheSampleRate() {
        for rate in [44100.0, 96000] {
            let levels = feed(
                TestSound.sine(1600, sampleRate: rate), to: SpectrumAnalyzer(sampleRate: rate)
            )
            XCTAssertEqual(levels[2], 1, accuracy: 0.05, "\(rate)")
            XCTAssertEqual(levels[3], 0, "\(rate)")
        }
    }
}

final class SpectrumMeterTests: XCTestCase {
    private func feed(_ samples: [Float], to meter: SpectrumMeter, sampleRate: Double = 48000) {
        TestSound.chunks(of: samples) { meter.feed($0, sampleRate: sampleRate) }
    }

    func testThereIsNothingBeforeTheFirstSound() {
        let meter = SpectrumMeter()
        XCTAssertNil(meter.take())
        feed(TestSound.silence(), to: meter)
        XCTAssertNil(meter.take())
    }

    func testLevelsComeOnceSoundWasHeard() {
        let meter = SpectrumMeter()
        feed(TestSound.sine(1600), to: meter)
        let levels = meter.take()
        XCTAssertEqual(levels?.count, 4)
        XCTAssertEqual(levels?[2] ?? 0, 1, accuracy: 0.05)
    }

    func testSilenceAfterSoundIsShownAsLowBars() {
        let meter = SpectrumMeter()
        feed(TestSound.sine(1600), to: meter)
        _ = meter.take()
        feed(TestSound.silence(), to: meter)
        _ = meter.take()
        feed(TestSound.silence(), to: meter)
        XCTAssertEqual(meter.take(), [0, 0, 0, 0])
    }

    func testPeaksBetweenTwoReadsAreKept() {
        let meter = SpectrumMeter()
        feed(TestSound.sine(100), to: meter)
        feed(TestSound.sine(6000), to: meter)
        let held = meter.take()
        XCTAssertEqual(held?[0] ?? 0, 1, accuracy: 0.05)
        XCTAssertEqual(held?[3] ?? 0, 1, accuracy: 0.05)

        feed(TestSound.sine(6000), to: meter)
        XCTAssertEqual(meter.take()?[0], 0)
    }

    func testTheLastLevelsRepeatWhenNothingNewCame() {
        let meter = SpectrumMeter()
        feed(TestSound.sine(1600), to: meter)
        let first = meter.take()
        XCTAssertEqual(meter.take(), first)
    }

    func testAChangedSampleRateIsFollowed() {
        let meter = SpectrumMeter()
        feed(TestSound.sine(1600), to: meter)
        _ = meter.take()
        feed(TestSound.sine(1600, sampleRate: 96000), to: meter, sampleRate: 96000)
        // The first read after a switch still holds the splash of the sine starting.
        _ = meter.take()
        feed(TestSound.sine(1600, sampleRate: 96000), to: meter, sampleRate: 96000)
        let levels = meter.take()
        XCTAssertEqual(levels?[2] ?? 0, 1, accuracy: 0.05)
        XCTAssertEqual(levels?[3], 0)
    }
}
