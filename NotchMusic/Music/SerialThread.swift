import Foundation

/// Runs jobs one at a time, always on the same dedicated thread.
final class SerialThread: @unchecked Sendable {
    private final class Queue {
        let condition = NSCondition()
        var jobs: [() -> Void] = []
        var isStopped = false
    }

    private let queue = Queue()

    init(name: String) {
        let queue = queue
        let thread = Thread {
            while true {
                queue.condition.lock()
                while queue.jobs.isEmpty, !queue.isStopped { queue.condition.wait() }
                guard !queue.jobs.isEmpty else {
                    queue.condition.unlock()
                    return
                }
                let job = queue.jobs.removeFirst()
                queue.condition.unlock()
                autoreleasepool { job() }
            }
        }
        thread.name = name
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    deinit {
        queue.condition.lock()
        queue.isStopped = true
        queue.condition.signal()
        queue.condition.unlock()
    }

    func perform<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.condition.lock()
            queue.jobs.append { continuation.resume(with: Result { try work() }) }
            queue.condition.signal()
            queue.condition.unlock()
        }
    }
}
