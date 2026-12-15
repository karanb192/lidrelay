import Foundation

/// Reads a state again until it is what the caller waits for, or until time is up. macOS reports some
/// changes before they show in what it lists, so one early reading can describe the moment before.
public enum Settle {
    /// The first reading `done` accepts, or else the last reading that could be taken. Nil when none could.
    public static func read<Value>(
        until deadline: Date,
        every pause: TimeInterval,
        now: () -> Date = { Date() },
        wait: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
        _ read: () -> Value?,
        done: (Value) -> Bool
    ) -> Value? {
        var last: Value?
        while true {
            if let value = read() {
                if done(value) { return value }
                last = value
            }
            guard now().addingTimeInterval(pause) < deadline else { return last }
            wait(pause)
        }
    }
}
