// Draws the app icon at every size macOS asks for.
//
//   swift scripts/make-icon.swift
//
// Writes NotchMusic/Assets.xcassets/AppIcon.appiconset. Coordinates are on the 1024 pt macOS icon grid, y down.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [
        CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, alpha,
    ])!
}

func gradient(_ stops: [(CGFloat, UInt32)]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: stops.map { color($0.1) } as CFArray, locations: stops.map(\.0))!
}

func draw(pixels: Int) -> CGImage {
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    let scale = CGFloat(pixels) / 1024
    context.translateBy(x: 0, y: CGFloat(pixels))
    context.scaleBy(x: scale, y: -scale)

    let body = CGPath(
        roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil
    )

    context.saveGState()
    // Shadow offsets ignore the transform: negative y is down on screen.
    context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 20 * scale, color: color(0x000000, alpha: 0.3))
    context.addPath(body)
    context.setFillColor(color(0x17171A))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(body)
    context.clip()
    context.drawLinearGradient(
        gradient([(0, 0x3A3A40), (1, 0x17171A)]),
        start: CGPoint(x: 0, y: 100), end: CGPoint(x: 0, y: 924), options: []
    )
    context.restoreGState()

    let notch = CGMutablePath()
    notch.move(to: CGPoint(x: 322, y: 100))
    notch.addLine(to: CGPoint(x: 702, y: 100))
    notch.addArc(tangent1End: CGPoint(x: 702, y: 196), tangent2End: CGPoint(x: 322, y: 196), radius: 34)
    notch.addArc(tangent1End: CGPoint(x: 322, y: 196), tangent2End: CGPoint(x: 322, y: 100), radius: 34)
    notch.closeSubpath()
    context.addPath(notch)
    context.setFillColor(color(0x000000))
    context.fillPath()

    // Thin bars turn to mush below 64 px, so the small sizes get three wide ones.
    let bars: [CGRect] = pixels >= 64
        ? [(245, 200), (361, 340), (477, 260), (593, 420), (709, 230)].map {
            CGRect(x: $0.0, y: 760 - $0.1, width: 70, height: $0.1)
        }
        : [(262, 260), (447, 440), (632, 330)].map {
            CGRect(x: $0.0, y: 780 - $0.1, width: 130, height: $0.1)
        }
    context.saveGState()
    for bar in bars {
        context.addPath(CGPath(
            roundedRect: bar, cornerWidth: bar.width / 2, cornerHeight: bar.width / 2, transform: nil
        ))
    }
    context.clip()
    context.drawLinearGradient(
        gradient([(0, 0x7D7AFF), (0.55, 0xFF375F), (1, 0xFF9F0A)]),
        start: CGPoint(x: 245, y: 340), end: CGPoint(x: 779, y: 760),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    context.restoreGState()

    return context.makeImage()!
}

let iconset = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("NotchMusic/Assets.xcassets/AppIcon.appiconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let name = "icon_\(points)x\(points)\(factor == 2 ? "@2x" : "").png"
        let destination = CGImageDestinationCreateWithURL(
            iconset.appendingPathComponent(name) as CFURL, UTType.png.identifier as CFString, 1, nil
        )!
        CGImageDestinationAddImage(destination, draw(pixels: points * factor), nil)
        guard CGImageDestinationFinalize(destination) else { fatalError("cannot write \(name)") }
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(factor)x", "filename": name])
    }
}

let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: iconset.appendingPathComponent("Contents.json"))

let catalog = iconset.deletingLastPathComponent().appendingPathComponent("Contents.json")
if !FileManager.default.fileExists(atPath: catalog.path) {
    try JSONSerialization.data(withJSONObject: ["info": ["author": "xcode", "version": 1]], options: [.prettyPrinted, .sortedKeys])
        .write(to: catalog)
}
print("Wrote \(images.count) images to \(iconset.path)")
