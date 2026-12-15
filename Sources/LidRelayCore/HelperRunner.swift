import Foundation

/// Runs command line tools under the rule the `Gate` sets: sleep ends an era.
///
/// A call either reads or changes something. A change must carry the ticket of the operation that asked for
/// it, and it starts only while that ticket's era is still the current one. That is checked here, at the last
/// moment before the tool starts, so work that was queued before a sleep cannot act after it however late
/// it is scheduled.
public final class HelperRunner {
    public struct Output {
        /// The tool ran, finished in time and exited with status 0.
        public var ok: Bool
        /// What the tool printed. Kept on failure too, so a caller can read what a tool said before it was stopped.
        public var text: String

        public static let failed = Output(ok: false, text: "")
    }

    private let lock = NSLock()
    private var running: [Process] = []
    private var suspended = false
    private var epoch = 0

    public init() {}

    /// Sleep is starting: stop every tool in flight and refuse new ones. `epoch` is the gate's new epoch.
    public func suspend(epoch newEpoch: Int) {
        lock.lock()
        epoch = newEpoch
        suspended = true
        let stopping = running
        lock.unlock()
        stopping.forEach { $0.terminate() }
    }

    public func resume() {
        lock.lock()
        suspended = false
        lock.unlock()
    }

    /// Whether work begun under this ticket may still start a tool.
    public func isLive(_ ticket: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return !suspended && ticket == epoch
    }

    /// A call that only reads. It needs no ticket, and is refused only while the Mac is going to sleep.
    public func query(_ path: String, _ args: [String], until deadline: Date, duringSleep: Bool = false) -> Output {
        run(path, args, until: deadline, ticket: nil, duringSleep: duringSleep, interactive: false)
    }

    /// A call that changes something. It starts only if `ticket` belongs to the current era.
    /// - Parameters:
    ///   - duringSleep: the sleep notice's own work, which runs while everything else is refused.
    ///   - interactive: the tool's standard input stays open and silent, and its error text is captured.
    ///     A tool that asks a question then waits until the deadline instead of reading end-of-file.
    public func change(_ path: String, _ args: [String], ticket: Int, until deadline: Date,
                       duringSleep: Bool = false, interactive: Bool = false) -> Output {
        run(path, args, until: deadline, ticket: ticket, duringSleep: duringSleep, interactive: interactive)
    }

    private func run(_ path: String, _ args: [String], until deadline: Date, ticket: Int?,
                     duringSleep: Bool, interactive: Bool) -> Output {
        guard deadline > Date() else { return .failed }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = interactive ? pipe : FileHandle.nullDevice
        let stdin = Pipe()
        process.standardInput = stdin

        lock.lock()
        // The deadline is looked at again here: waiting for the lock may have used it up.
        if (suspended && !duringSleep) || (ticket != nil && ticket != epoch) || deadline <= Date() {
            lock.unlock()
            return .failed
        }
        guard (try? process.run()) != nil else {
            lock.unlock()
            return .failed
        }
        running.append(process)
        lock.unlock()
        defer {
            lock.lock()
            running.removeAll { $0 === process }
            lock.unlock()
            try? stdin.fileHandleForWriting.close()
        }
        if !interactive { try? stdin.fileHandleForWriting.close() }

        // Drain the pipe while the tool runs: a tool that fills the pipe buffer never exits otherwise.
        var data = Data()
        let read = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            data = pipe.fileHandleForReading.readDataToEndOfFile()
            read.signal()
        }
        var finished = read.wait(timeout: .now() + max(0, deadline.timeIntervalSinceNow)) == .success
        // A tool can close its output and still not exit, so the exit is held to the same deadline.
        while finished, process.isRunning {
            if Date() >= deadline { finished = false } else { usleep(5_000) }
        }
        if !finished {
            process.terminate()
            // Ending the tool closes its output, so whatever it wrote can still be collected.
            guard read.wait(timeout: .now() + 1) == .success else { return .failed }
        }
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return Output(ok: finished && process.terminationStatus == 0, text: text)
    }
}
