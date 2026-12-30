import Foundation
import PangrupaCore

/// Local runs one server per process. Serialize admission and shutdown so that
/// even a dispatched-but-not-yet-started worker cannot escape a Quit.
final class WorkerPool: @unchecked Sendable {
    static let shared = WorkerPool()
    private let lock = NSLock()
    private var stopped = false
    private var children = [Process]()

    func launch(_ child: Process) throws {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { throw Failure.worker }
        try child.run()
        children.append(child)
    }

    func remove(_ child: Process) {
        lock.lock()
        defer { lock.unlock() }
        children.removeAll { $0 === child }
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        stopped = true
        for child in children where child.isRunning { ProcessACPTransport.forceStop(child) }
    }
}
