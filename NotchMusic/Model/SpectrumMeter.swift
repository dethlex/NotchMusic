import Foundation

/// Sits between the audio queue, which feeds it, and the main thread, which reads the bar heights.
final class SpectrumMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var analyzer: SpectrumAnalyzer?
    private var sampleRate: Double = 0
    private var held = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)
    private var hasNewLevels = false
    private var heardSound = false

    func feed(_ samples: UnsafeBufferPointer<Float>, sampleRate: Double) {
        lock.lock()
        defer { lock.unlock() }
        if analyzer == nil || sampleRate != self.sampleRate {
            analyzer = SpectrumAnalyzer(sampleRate: sampleRate)
            self.sampleRate = sampleRate
        }
        guard let analyzer else { return }
        let levels = analyzer.process(samples)
        // The reader is slower than the feed: keep the tallest value of each band in between.
        held = hasNewLevels ? zip(held, levels).map(max) : levels
        hasNewLevels = true
        heardSound = heardSound || analyzer.heardSound
    }

    /// `nil` until the first sound; after that, silence comes as zeros.
    func take() -> [Float]? {
        lock.lock()
        defer { lock.unlock() }
        guard heardSound else { return nil }
        hasNewLevels = false
        return held
    }
}
