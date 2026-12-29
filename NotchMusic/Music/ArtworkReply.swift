import Foundation

/// Decodes the list returned by the artwork AppleScript: {streamed, picture}, the picture only when there is one.
enum ArtworkReply {
    static func parse(_ reply: NSAppleEventDescriptor) -> MusicArtwork {
        // `missing value` (Music is not running or did not answer) is a type descriptor, not a list.
        guard reply.descriptorType == typeAEList else { return MusicArtwork() }
        let picture = reply.atIndex(2)?.data
        return MusicArtwork(
            data: picture?.isEmpty == false ? picture : nil,
            isStreamed: reply.atIndex(1)?.stringValue == "true"
        )
    }
}
