import XCTest
@testable import NotchMusic

private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Int] = []
    var values: [Int] { lock.withLock { storage } }
    func add(_ value: Int) { lock.withLock { storage.append(value) } }
}

final class SerialThreadTests: XCTestCase {
    private struct Probe: Equatable {
        var thread: ObjectIdentifier
        var name: String?
        var isMain: Bool
        static var current: Probe {
            Probe(thread: ObjectIdentifier(Thread.current), name: Thread.current.name, isMain: Thread.isMainThread)
        }
    }

    func testEveryJobRunsOnTheSameDedicatedThread() async throws {
        let thread = SerialThread(name: "probe-thread")
        let first = try await thread.perform { Probe.current }
        let second = try await thread.perform { Probe.current }
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.name, "probe-thread")
        XCTAssertFalse(first.isMain)
    }

    func testJobsRunInSubmissionOrder() async throws {
        let thread = SerialThread(name: "order-thread")
        let log = Recorder()
        async let a: Void = thread.perform { Thread.sleep(forTimeInterval: 0.05); log.add(1) }
        try await Task.sleep(for: .milliseconds(10))
        async let b: Void = thread.perform { log.add(2) }
        _ = try await (a, b)
        XCTAssertEqual(log.values, [1, 2])
    }

    func testErrorsReachTheCaller() async {
        let thread = SerialThread(name: "error-thread")
        do {
            try await thread.perform { throw MusicBridgeError.noAccess }
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? MusicBridgeError, .noAccess)
        }
    }
}
