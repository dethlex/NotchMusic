import AppKit

/// Bars are animated by Core Animation in the render server: a SwiftUI-driven loop costs ~10% CPU while music plays.
/// When not animating they rest as a row of dots at the bottom.
final class EqualizerBarsView: NSView {
    static let size = CGSize(width: 18, height: 14)
    static let animationKey = "bounce"
    private static let restingScale: CGFloat = 3 / size.height
    /// How much of its height a live bar keeps from one update to the next while the sound drops.
    private static let liveFall: CGFloat = 0.75
    private static let liveStep: CFTimeInterval = 0.06

    private(set) var bars: [CALayer] = []
    private var liveHeights: [CGFloat]

    var isAnimating = false {
        didSet { if isAnimating != oldValue { refresh() } }
    }

    /// Heights from the real sound, one per bar in 0...1; `nil` leaves the bars to their own pattern.
    var levels: [Float]? {
        didSet { if levels != oldValue { refresh() } }
    }

    var tint: NSColor = .white {
        didSet { bars.forEach { $0.backgroundColor = Self.barColor(tint) } }
    }

    private static func barColor(_ tint: NSColor) -> CGColor {
        tint.withAlphaComponent(0.9).cgColor
    }

    init() {
        liveHeights = [CGFloat](repeating: 0, count: EqualizerPattern.barCount)
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        layer = CALayer()
        wantsLayer = true
        bars = (0..<EqualizerPattern.barCount).map { index in
            let bar = CALayer()
            bar.backgroundColor = Self.barColor(.white)
            bar.cornerRadius = 1.5
            bar.anchorPoint = CGPoint(x: 0.5, y: 0)
            bar.bounds = CGRect(x: 0, y: 0, width: 3, height: Self.size.height)
            bar.position = CGPoint(x: CGFloat(index) * 5 + 1.5, y: 0)
            bar.transform = CATransform3DMakeScale(1, Self.restingScale, 1)
            layer?.addSublayer(bar)
            return bar
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var intrinsicContentSize: NSSize { Self.size }

    private func refresh() {
        if isAnimating, let levels {
            follow(levels)
        } else {
            rest()
            if isAnimating { runPattern() }
        }
    }

    private func follow(_ levels: [Float]) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(Self.liveStep)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
        for (index, bar) in bars.enumerated() {
            let level = index < levels.count ? CGFloat(min(1, max(0, levels[index]))) : 0
            liveHeights[index] = max(level, liveHeights[index] * Self.liveFall)
            bar.removeAnimation(forKey: Self.animationKey)
            bar.transform = CATransform3DMakeScale(1, Self.scale(for: liveHeights[index]), 1)
        }
        CATransaction.commit()
    }

    private static func scale(for height: CGFloat) -> CGFloat {
        restingScale + height * (1 - restingScale)
    }

    private func rest() {
        for (index, bar) in bars.enumerated() {
            liveHeights[index] = 0
            bar.removeAnimation(forKey: Self.animationKey)
            bar.transform = CATransform3DMakeScale(1, Self.restingScale, 1)
        }
    }

    private func runPattern() {
        for (index, bar) in bars.enumerated() {
            let loop = EqualizerPattern.loop(bar: index)
            let bounce = CAKeyframeAnimation(keyPath: "transform.scale.y")
            bounce.values = loop.values
            bounce.keyTimes = loop.keyTimes.map { NSNumber(value: $0) }
            bounce.timingFunctions = Array(
                repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: loop.values.count - 1
            )
            bounce.duration = loop.duration
            bounce.repeatCount = .infinity
            bounce.isRemovedOnCompletion = false
            bar.add(bounce, forKey: Self.animationKey)
        }
    }
}
