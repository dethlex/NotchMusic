import Foundation

/// Checks the addresses Spotify hands out before the app uses them.
enum SpotifyAddress {
    private static let pictureHosts = [".scdn.co", ".spotifycdn.com"]
    private static let trackPrefix = "spotify:track:"

    /// A picture is fetched only over https and only from Spotify's own image servers.
    static func picture(_ text: String?) -> URL? {
        guard let text, let url = URL(string: text), url.scheme == "https", url.user == nil,
              let host = url.host?.lowercased(), pictureHosts.contains(where: host.hasSuffix)
        else { return nil }
        return url
    }

    /// The link of a catalogue track. A local file or an episode has no such page to open.
    static func track(_ text: String?) -> URL? {
        guard let text, text.hasPrefix(trackPrefix) else { return nil }
        let id = text.dropFirst(trackPrefix.count)
        guard !id.isEmpty, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return URL(string: text)
    }

    /// A redirect may lead only to another address that would have been accepted in the first place.
    static func allowsRedirect(to url: URL?) -> Bool {
        picture(url?.absoluteString) != nil
    }
}
