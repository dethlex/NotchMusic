import XCTest
@testable import NotchMusic

final class ArtworkTintTests: XCTestCase {
    private func srgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }

    private func tint(_ image: NSImage) throws -> (hue: CGFloat, saturation: CGFloat, brightness: CGFloat) {
        let color = try XCTUnwrap(ArtworkTint.color(of: image)?.usingColorSpace(.sRGB))
        return (color.hueComponent, color.saturationComponent, color.brightnessComponent)
    }

    /// Left part in one colour, the rest in another.
    private func split(_ left: NSColor, _ right: NSColor, leftShare: CGFloat) -> NSImage {
        TestImages.image { rect in
            right.setFill()
            rect.fill()
            left.setFill()
            NSRect(x: 0, y: 0, width: rect.width * leftShare, height: rect.height).fill()
        }
    }

    func testVividPictureKeepsItsHue() throws {
        let tint = try tint(TestImages.image(color: srgb(0.1, 0.8, 0.2)))
        XCTAssertEqual(tint.hue, 0.36, accuracy: 0.04)
    }

    func testDarkPictureIsBrightened() throws {
        let tint = try tint(TestImages.image(color: srgb(0, 0, 0.3)))
        XCTAssertEqual(tint.hue, 0.667, accuracy: 0.04)
        XCTAssertGreaterThanOrEqual(tint.brightness, 0.85)
    }

    func testVeryVividColourIsSoftened() throws {
        let tint = try tint(TestImages.image(color: srgb(1, 0, 0)))
        XCTAssertLessThanOrEqual(tint.saturation, 0.9)
        XCTAssertGreaterThanOrEqual(tint.saturation, 0.35)
    }

    func testPictureWithoutColourHasNoTint() {
        XCTAssertNil(ArtworkTint.color(of: TestImages.image(color: NSColor(white: 0.5, alpha: 1))))
        XCTAssertNil(ArtworkTint.color(of: TestImages.image(color: .black)))
        XCTAssertNil(ArtworkTint.color(of: TestImages.image(color: .white)))
    }

    func testLargerColourWins() throws {
        let tint = try tint(split(srgb(0.9, 0.1, 0.1), srgb(0.1, 0.2, 0.9), leftShare: 0.25))
        XCTAssertEqual(tint.hue, 0.65, accuracy: 0.05)
    }

    func testColourWinsOverAGreyBackground() throws {
        let tint = try tint(split(srgb(0.9, 0.5, 0.1), NSColor(white: 0.3, alpha: 1), leftShare: 0.25))
        XCTAssertEqual(tint.hue, 0.083, accuracy: 0.04)
    }

    func testShadesOfRedCountAsOneColour() throws {
        // Red sits where the hue circle wraps around; its shades on both sides must add up.
        let image = TestImages.image { rect in
            self.srgb(0.1, 0.2, 0.9).setFill()
            rect.fill()
            self.srgb(0.9, 0.1, 0.15).setFill()
            NSRect(x: 0, y: 0, width: rect.width * 0.3, height: rect.height).fill()
            self.srgb(0.9, 0.15, 0.1).setFill()
            NSRect(x: rect.width * 0.3, y: 0, width: rect.width * 0.3, height: rect.height).fill()
        }
        let hue = try tint(image).hue
        XCTAssertTrue(hue < 0.05 || hue > 0.95, "hue \(hue)")
    }

    func testEmptyImageHasNoTint() {
        XCTAssertNil(ArtworkTint.color(of: NSImage(size: .zero)))
    }
}
