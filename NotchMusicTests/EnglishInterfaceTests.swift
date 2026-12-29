import XCTest

/// The interface is English only: no source file of the app and no Info.plist text may carry Cyrillic.
final class EnglishInterfaceTests: XCTestCase {
    private let cyrillic = try! NSRegularExpression(pattern: "[\\u0400-\\u04FF]")

    private func hasCyrillic(_ text: String) -> Bool {
        cyrillic.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    func testSourcesCarryNoCyrillic() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("NotchMusic")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
        XCTAssertFalse(files.isEmpty)

        for file in files {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: .newlines)
            for (index, line) in lines.enumerated() where hasCyrillic(line) {
                XCTFail("\(file.lastPathComponent):\(index + 1): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
    }

    func testAutomationPromptIsEnglish() throws {
        let prompt = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "NSAppleEventsUsageDescription") as? String)
        XCTAssertFalse(prompt.isEmpty)
        XCTAssertFalse(hasCyrillic(prompt), prompt)
    }

    func testAudioPromptIsEnglish() throws {
        let prompt = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "NSAudioCaptureUsageDescription") as? String)
        XCTAssertFalse(prompt.isEmpty)
        XCTAssertFalse(hasCyrillic(prompt), prompt)
    }
}
