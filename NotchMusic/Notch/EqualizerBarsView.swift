import AppKit

/// Bars are animated by Core Animation in the render server: a SwiftUI-driven loop costs ~10% CPU while music plays.
/// When not animating they rest as a row of dots at the bottom.
final class EqualizerBarsView: NSView {
    static let size = CGSize(width: 18, height: 14)
    static let animationKey = "bounce"
    private static let durations: [CFTimeInterval] = [0.45, 0.6, 0.5, 0.7]
    private static let restingScale: CGFloat = 3 / size.height

    private(set) var bars: [CALayer] = []

    var isAnimating = false {
        didSet { if isAnimating != oldValue { updateAnimations() } }
    }

    var tint: NSColor = .white {
        didSet { bars.forEach { $0.backgroundColor = Self.barColor(tint) } }
    }

    private static func barColor(_ tint: NSColor) -> CGColor {
        tint.withAlphaComponent(0.9).cgColor
    }

    init() {
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        layer = CALayer()
        wantsLayer = true
        bars = Self.durations.indices.map { index in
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

    private func updateAnimations() {
        for (bar, duration) in zip(bars, Self.durations) {
            guard isAnimating else {
                bar.removeAnimation(forKey: Self.animationKey)
                continue
            }
            let bounce = CABasicAnimation(keyPath: "transform.scale.y")
            bounce.fromValue = 0.3
            bounce.toValue = 1.0
            bounce.duration = duration
            bounce.autoreverses = true
            bounce.repeatCount = .infinity
            bounce.isRemovedOnCompletion = false
            bounce.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            bar.add(bounce, forKey: Self.animationKey)
        }
    }
}
