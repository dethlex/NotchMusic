import AppKit

enum TestImages {
    static func png(side: Int) -> Data {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        return rep.representation(using: .png, properties: [:])!
    }

    static func image(side: Int = 32, _ draw: @escaping (NSRect) -> Void) -> NSImage {
        NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            draw(rect)
            return true
        }
    }

    static func image(side: Int = 32, color: NSColor) -> NSImage {
        image(side: side) { rect in
            color.setFill()
            rect.fill()
        }
    }

    static func png(side: Int, color: NSColor) -> Data {
        let tiff = image(side: side, color: color).tiffRepresentation!
        return NSBitmapImageRep(data: tiff)!.representation(using: .png, properties: [:])!
    }
}
