import AppKit

/// The accent colour of an artwork, made bright enough to read on black.
enum ArtworkTint {
    private static let side = 16
    private static let hueBins = 12
    /// Mean colourfulness below which a picture counts as black and white.
    private static let colourless = 0.08

    static func color(of image: NSImage) -> NSColor? {
        guard let pixels = pixels(of: image) else { return nil }
        var weights = [Double](repeating: 0, count: hueBins)
        var sums = [(red: Double, green: Double, blue: Double)](repeating: (0, 0, 0), count: hueBins)
        var total = 0.0

        for offset in stride(from: 0, to: pixels.count, by: 4) {
            let red = Double(pixels[offset]) / 255
            let green = Double(pixels[offset + 1]) / 255
            let blue = Double(pixels[offset + 2]) / 255
            let high = max(red, green, blue)
            let low = min(red, green, blue)
            guard high > low else { continue }
            // Saturation times brightness: grey and near-black pixels say nothing about the colour.
            let weight = high - low
            // Shifted by half a bin so that red, where the circle wraps around, is not cut in two.
            let bin = Int(hue(red, green, blue, high: high, low: low) * Double(hueBins) + 0.5) % hueBins
            weights[bin] += weight
            sums[bin].red += red * weight
            sums[bin].green += green * weight
            sums[bin].blue += blue * weight
            total += weight
        }

        guard total / Double(side * side) >= colourless,
              let best = weights.indices.max(by: { weights[$0] < weights[$1] }) else { return nil }
        let sum = sums[best]
        let mean = NSColor(
            srgbRed: sum.red / weights[best], green: sum.green / weights[best], blue: sum.blue / weights[best], alpha: 1
        )
        return NSColor(
            colorSpace: .sRGB,
            hue: mean.hueComponent,
            saturation: min(max(mean.saturationComponent, 0.35), 0.9),
            brightness: max(mean.brightnessComponent, 0.85),
            alpha: 1
        )
    }

    private static func hue(_ red: Double, _ green: Double, _ blue: Double, high: Double, low: Double) -> Double {
        let range = high - low
        let sector: Double
        if high == red {
            sector = ((green - blue) / range).truncatingRemainder(dividingBy: 6)
        } else if high == green {
            sector = (blue - red) / range + 2
        } else {
            sector = (red - green) / range + 4
        }
        let hue = sector / 6
        return hue < 0 ? hue + 1 : hue
    }

    /// RGBA bytes of the picture scaled down to a small square.
    private static func pixels(of image: NSImage) -> [UInt8]? {
        guard image.size.width > 0, image.size.height > 0,
              let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .low
            context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? pixels : nil
    }
}
