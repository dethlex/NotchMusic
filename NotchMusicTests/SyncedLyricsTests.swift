import XCTest
@testable import NotchMusic

final class SyncedLyricsTests: XCTestCase {
    private let lrc = """
    [ar:Artist]
    [00:05.50] first
    [00:10.00] second
    [00:15.25]
    [01:02.375] fourth
    """

    private func lyrics() throws -> SyncedLyrics {
        try XCTUnwrap(SyncedLyrics(lrc: lrc))
    }

    func testParsesTimedLines() throws {
        XCTAssertEqual(try lyrics().lines, [
            LyricLine(time: 5.5, text: "first"),
            LyricLine(time: 10, text: "second"),
            LyricLine(time: 15.25, text: ""),
            LyricLine(time: 62.375, text: "fourth"),
        ])
    }

    func testRepeatedTimestampsMakeSeveralLines() throws {
        let parsed = try XCTUnwrap(SyncedLyrics(lrc: "[00:10.00][00:30.00] chorus\n[00:20.00] verse"))
        XCTAssertEqual(parsed.lines, [
            LyricLine(time: 10, text: "chorus"),
            LyricLine(time: 20, text: "verse"),
            LyricLine(time: 30, text: "chorus"),
        ])
    }

    func testTimestampWithoutFraction() throws {
        let parsed = try XCTUnwrap(SyncedLyrics(lrc: "[01:05] line"))
        XCTAssertEqual(parsed.lines, [LyricLine(time: 65, text: "line")])
    }

    func testWindowsLineEndings() throws {
        let parsed = try XCTUnwrap(SyncedLyrics(lrc: "[00:01.00] a\r\n[00:02.00] b\r\n"))
        XCTAssertEqual(parsed.lines.map(\.text), ["a", "b"])
    }

    func testTextWithoutTimestampsIsNotSyncedLyrics() {
        XCTAssertNil(SyncedLyrics(lrc: "just words\n[ar:Someone]\n[offset:+500]"))
        XCTAssertNil(SyncedLyrics(lrc: ""))
    }

    func testWindowBeforeFirstLine() throws {
        XCTAssertEqual(
            try lyrics().window(at: 0),
            LyricsWindow(index: nil, previous: nil, current: nil, next: "first")
        )
    }

    func testWindowInTheMiddle() throws {
        XCTAssertEqual(
            try lyrics().window(at: 12),
            LyricsWindow(index: 1, previous: "first", current: "second", next: "")
        )
    }

    func testWindowSwitchesExactlyOnTimestamp() throws {
        XCTAssertEqual(try lyrics().window(at: 9.99).index, 0)
        XCTAssertEqual(try lyrics().window(at: 10).index, 1)
    }

    func testWindowAfterLastLine() throws {
        XCTAssertEqual(
            try lyrics().window(at: 500),
            LyricsWindow(index: 3, previous: "", current: "fourth", next: nil)
        )
    }
}
