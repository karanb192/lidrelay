/// The ordering rules between sleep, wake and Bluetooth operations, with no Bluetooth in them.
///
/// One rule carries everything: sleep ends an era. Whatever was started or queued before the Mac went to
/// sleep is dead afterwards, and only a wake that arrives in the new era may start work again. Without it,
/// a take that sleep cut off, or a wake queued behind it, could pair a device again right after its release,
/// and the other Mac would find the keyboard still held.
public struct Gate {
    /// Goes up every time sleep starts. A ticket is the epoch an operation began in.
    public private(set) var epoch = 0
    public private(set) var isBusy = false
    private var queuedWake: Int?

    public init() {}

    /// Starts an operation and returns its ticket, or nil while another one is running.
    public mutating func begin() -> Int? {
        guard !isBusy else { return nil }
        isBusy = true
        return epoch
    }

    /// Ends the running operation. True when a wake arrived during it, in the current era, and should run now.
    public mutating func end() -> Bool {
        isBusy = false
        defer { queuedWake = nil }
        return queuedWake == epoch
    }

    /// The screen woke. True when a take may start now. While an operation is running the wake is kept for its end.
    public mutating func wake() -> Bool {
        guard isBusy else { return true }
        queuedWake = epoch
        return false
    }

    /// Sleep is starting: every ticket and every queued wake from before is void.
    public mutating func sleep() {
        epoch += 1
        queuedWake = nil
    }

    /// Whether work begun under this ticket may still act.
    public func isCurrent(_ ticket: Int) -> Bool {
        ticket == epoch
    }
}
