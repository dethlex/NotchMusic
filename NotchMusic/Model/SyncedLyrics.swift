import Foundation

struct LyricLine: Equatable {
    var time: TimeInterval
    var text: String
}

/// The lines around a playback position. `index` is nil before the first line.
struct LyricsWindow: Equatable {
    var index: Int?
    var previous: String?
    var current: String?
    var next: String?
}

struct SyncedLyrics: Equatable {
    let lines: [LyricLine]

    /// Parses LRC text; nil when no line carries a timestamp.
    init?(lrc: String) {
        var parsed: [LyricLine] = []
        for line in lrc.split(whereSeparator: \.isNewline) {
            var rest = line.drop(while: \.isWhitespace)
            var times: [TimeInterval] = []
            // A line may repeat under several timestamps; tags like [ar:…] are not timestamps and end the scan.
            while rest.first == "[", let close = rest.firstIndex(of: "]"),
                  let time = Self.time(rest[rest.index(after: rest.startIndex)..<close]) {
                times.append(time)
                rest = rest[rest.index(after: close)...]
            }
            let text = rest.trimmingCharacters(in: .whitespaces)
            parsed += times.map { LyricLine(time: $0, text: text) }
        }
        guard !parsed.isEmpty else { return nil }
        lines = parsed.sorted { $0.time < $1.time }
    }

    func window(at position: TimeInterval) -> LyricsWindow {
        guard let index = lines.lastIndex(where: { $0.time <= position }) else {
            return LyricsWindow(index: nil, previous: nil, current: nil, next: lines.first?.text)
        }
        return LyricsWindow(
            index: index,
            previous: index > 0 ? lines[index - 1].text : nil,
            current: lines[index].text,
            next: index + 1 < lines.count ? lines[index + 1].text : nil
        )
    }

    /// `mm:ss`, `mm:ss.xx` or `mm:ss.xxx`.
    private static func time(_ tag: Substring) -> TimeInterval? {
        let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let minutes = Int(parts[0]), let seconds = Double(parts[1]),
              minutes >= 0, seconds.isFinite, seconds >= 0 else { return nil }
        return TimeInterval(minutes) * 60 + seconds
    }
}
