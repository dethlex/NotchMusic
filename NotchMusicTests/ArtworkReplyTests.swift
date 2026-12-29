import XCTest
@testable import NotchMusic

final class ArtworkReplyTests: XCTestCase {
    private func reply(_ streamed: String, _ picture: Data? = nil) -> NSAppleEventDescriptor {
        let list = NSAppleEventDescriptor.list()
        list.insert(NSAppleEventDescriptor(string: streamed), at: 1)
        if let picture {
            list.insert(NSAppleEventDescriptor(descriptorType: 0x74647461 /* 'tdta' */, data: picture) ?? .null(), at: 2)
        }
        return list
    }

    func testStreamedTrackWithAPicture() {
        let picture = TestImages.png(side: 4)
        XCTAssertEqual(ArtworkReply.parse(reply("true", picture)), MusicArtwork(data: picture, isStreamed: true))
    }

    func testLibraryTrackWithAPicture() {
        let picture = TestImages.png(side: 4)
        XCTAssertEqual(ArtworkReply.parse(reply("false", picture)), MusicArtwork(data: picture, isStreamed: false))
    }

    func testTrackWithoutAPicture() {
        XCTAssertEqual(ArtworkReply.parse(reply("true")), MusicArtwork(data: nil, isStreamed: true))
        XCTAssertEqual(ArtworkReply.parse(reply("true", Data())), MusicArtwork(data: nil, isStreamed: true))
    }

    func testMissingValueMeansNoPicture() {
        // Music is not running or did not answer: the script returns `missing value`, a type descriptor.
        let missing = NSAppleEventDescriptor(typeCode: 0x6D736E67 /* 'msng' */)
        XCTAssertEqual(ArtworkReply.parse(missing), MusicArtwork())
    }
}
