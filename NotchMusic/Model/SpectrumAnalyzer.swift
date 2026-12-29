import Accelerate

/// Turns a stream of mono samples into the heights of the equalizer bars, one frequency band per bar.
final class SpectrumAnalyzer {
    static let bandCount = edges.count - 1

    /// Band edges in Hz.
    private static let edges: [Double] = [40, 200, 800, 3200, 12000]
    private static let size = 1024
    private static let log2Size = vDSP_Length(10)
    /// A bar spans this many dB below its reference, so it moves at any volume.
    private static let range: Float = 14
    /// dB a second; how fast a band forgets its peak.
    private static let peakDecay: Float = 2
    /// A band much quieter than the loudest one is shown against that one, not against its own peak:
    /// otherwise a band with nothing in it would show spectral leakage at full height.
    private static let reach: Float = 30
    /// dBFS; anything below is silence.
    private static let floor: Float = -85

    private(set) var heardSound = false

    private let sampleRate: Double
    private let setup: FFTSetup
    private let bins: [Range<Int>]
    private var window = [Float](repeating: 0, count: size)
    private var ring = [Float](repeating: 0, count: size)
    private var ringIndex = 0
    private var windowed = [Float](repeating: 0, count: size)
    private var real = [Float](repeating: 0, count: size / 2)
    private var imaginary = [Float](repeating: 0, count: size / 2)
    private var powers = [Float](repeating: 0, count: size / 2)
    private var peaks = [Float](repeating: -60, count: bandCount)

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        setup = vDSP_create_fftsetup(Self.log2Size, FFTRadix(kFFTRadix2))!
        vDSP_hann_window(&window, vDSP_Length(Self.size), Int32(vDSP_HANN_DENORM))
        let binWidth = sampleRate / Double(Self.size)
        let half = Self.size / 2
        bins = (0..<Self.bandCount).map { band in
            let low = min(half - 1, max(1, Int((Self.edges[band] / binWidth).rounded(.up))))
            let high = min(half, max(low + 1, Int((Self.edges[band + 1] / binWidth).rounded(.up))))
            return low..<high
        }
    }

    deinit {
        vDSP_destroy_fftsetup(setup)
    }

    /// Takes the next samples of the stream and returns one level in 0...1 per band.
    func process(_ samples: UnsafeBufferPointer<Float>) -> [Float] {
        let size = Self.size
        for sample in samples {
            ring[ringIndex] = sample
            ringIndex = (ringIndex + 1) % size
            if sample != 0 { heardSound = true }
        }
        for index in 0..<size {
            windowed[index] = ring[(ringIndex + index) % size] * window[index]
        }

        real.withUnsafeMutableBufferPointer { realPart in
            imaginary.withUnsafeMutableBufferPointer { imaginaryPart in
                var split = DSPSplitComplex(realp: realPart.baseAddress!, imagp: imaginaryPart.baseAddress!)
                windowed.withUnsafeBufferPointer { input in
                    input.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: size / 2) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(size / 2))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, Self.log2Size, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &powers, 1, vDSP_Length(size / 2))
            }
        }

        // A full-scale sine comes out near 0 dB.
        let scale = Float(size * size) / 4
        let decay = Self.peakDecay * Float(samples.count) / Float(sampleRate)
        var decibels = [Float](repeating: 0, count: Self.bandCount)
        for band in 0..<Self.bandCount {
            var power: Float = 0
            for bin in bins[band] { power += powers[bin] }
            decibels[band] = 10 * log10(power / scale + 1e-12)
            peaks[band] = max(decibels[band], peaks[band] - decay)
        }

        let loudest = peaks.max() ?? 0
        return (0..<Self.bandCount).map { band in
            guard decibels[band] > Self.floor else { return 0 }
            let reference = max(peaks[band], loudest - Self.reach)
            return min(1, max(0, (decibels[band] - (reference - Self.range)) / Self.range))
        }
    }
}
