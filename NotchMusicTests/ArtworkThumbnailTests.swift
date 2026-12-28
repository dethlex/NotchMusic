import XCTest
@testable import NotchMusic

final class ArtworkThumbnailTests: XCTestCase {
    private func png(width: Int, height: Int) throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    private func pixelSize(_ image: NSImage) throws -> CGSize {
        let cgImage = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        return CGSize(width: cgImage.width, height: cgImage.height)
    }

    func testLargeArtworkIsDownscaled() throws {
        let image = try XCTUnwrap(ArtworkThumbnail.make(from: png(width: 1200, height: 1200), maxPixel: 256))
        XCTAssertEqual(try pixelSize(image), CGSize(width: 256, height: 256))
    }

    func testAspectRatioIsKept() throws {
        let image = try XCTUnwrap(ArtworkThumbnail.make(from: png(width: 1000, height: 500), maxPixel: 256))
        XCTAssertEqual(try pixelSize(image), CGSize(width: 256, height: 128))
    }

    func testSmallArtworkIsNotUpscaled() throws {
        let image = try XCTUnwrap(ArtworkThumbnail.make(from: png(width: 100, height: 100), maxPixel: 256))
        XCTAssertEqual(try pixelSize(image), CGSize(width: 100, height: 100))
    }

    func testGarbageDataGivesNil() {
        XCTAssertNil(ArtworkThumbnail.make(from: Data([1, 2, 3]), maxPixel: 256))
        XCTAssertNil(ArtworkThumbnail.make(from: Data(), maxPixel: 256))
    }
}
