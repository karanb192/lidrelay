import Foundation

/// Reads a state again until it is what the caller waits for, or until time is up. macOS reports some
/// changes before they show in what it lists, so one early reading can describe the moment before.
public enum Settle {
    /// The first reading `done` accepts, or else the newest reading. Nil when the newest try could not read,
    /// because an older reading says nothing about now, and nil when the deadline has already passed.
    public static func read<Value>(
        until deadline: Date,
        every pause: TimeInterval,
        now: () -> Date = { Date() },
        wait: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
        _ read: () -> Value?,
        done: (Value) -> Bool
    ) -> Value? {
        guard now() < deadline else { return nil }
        var newest = read()
        while true {
            if let newest, done(newest) { return newest }
            guard now().addingTimeInterval(pause) < deadline else { return newest }
            wait(pause)
            guard now() < deadline else { return newest }
            newest = read()
        }
    }
}
