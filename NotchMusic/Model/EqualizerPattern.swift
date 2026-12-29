import CoreGraphics
import QuartzCore

/// The heights an equalizer bar runs through while there is no live sound to follow.
enum EqualizerPattern {
    struct Loop {
        let values: [CGFloat]
        let keyTimes: [Double]
        let duration: CFTimeInterval
    }

    static let barCount = durations.count
    /// Different lengths, so the four bars together do not visibly repeat.
    private static let durations: [CFTimeInterval] = [2.9, 3.7, 3.1, 4.3]
    private static let minimumStep: CGFloat = 0.15

    /// The same loop on every call: the heights come from a fixed pseudo-random sequence per bar.
    static func loop(bar: Int) -> Loop {
        var state = UInt64(bar + 1) &* 0x9E37_79B9_7F4A_7C15
        func random() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 11) / Double(1 << 53)
        }
        func height() -> CGFloat {
            CGFloat((20 + 80 * random()).rounded() / 100)
        }

        let steps = 12 + bar
        var values = [height()]
        while values.count < steps {
            let candidate = height()
            let closesTheLoop = values.count == steps - 1
            guard abs(candidate - values[values.count - 1]) >= minimumStep,
                  !closesTheLoop || abs(candidate - values[0]) >= minimumStep else { continue }
            values.append(candidate)
        }
        values.append(values[0])

        let weights = (0..<steps).map { _ in 0.6 + 0.8 * random() }
        let total = weights.reduce(0, +)
        var elapsed = 0.0
        var keyTimes = [0.0]
        for weight in weights.dropLast() {
            elapsed += weight
            keyTimes.append(elapsed / total)
        }
        keyTimes.append(1)

        return Loop(values: values, keyTimes: keyTimes, duration: durations[bar % durations.count])
    }
}
