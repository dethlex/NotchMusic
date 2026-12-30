import Foundation

/// Compiles and runs AppleScript sources for one application.
final class AppleScriptRunner: @unchecked Sendable {
    // NSAppleScript is not thread-safe: every script is compiled and executed on this one thread.
    private let thread: SerialThread
    private var compiled: [String: NSAppleScript] = [:]

    init(threadName: String) {
        thread = SerialThread(name: threadName)
    }

    func run<T>(
        _ source: String,
        cache: Bool = true,
        _ transform: @escaping (NSAppleEventDescriptor) throws -> T
    ) async throws -> T {
        try await thread.perform { try transform(self.execute(source, cache: cache)) }
    }

    private func execute(_ source: String, cache: Bool) throws -> NSAppleEventDescriptor {
        let script: NSAppleScript
        if let existing = compiled[source] {
            script = existing
        } else {
            guard let created = NSAppleScript(source: source) else {
                throw MusicBridgeError.failed("script not created")
            }
            if cache { compiled[source] = created }
            script = created
        }
        var errorInfo: NSDictionary?
        let result = script.executeAndReturnError(&errorInfo)
        guard let errorInfo else { return result }
        switch errorInfo[NSAppleScript.errorNumber] as? Int {
        case -1743: throw MusicBridgeError.noAccess
        case -600, -609: throw MusicBridgeError.notRunning
        default: throw MusicBridgeError.failed(errorInfo[NSAppleScript.errorMessage] as? String ?? "unknown error")
        }
    }
}
