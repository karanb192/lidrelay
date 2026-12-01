/// When to show the one invitation to star the project: after the fifth arrival, and never again.
public struct StarInvitation: Equatable {
    public static let dueAt = 5

    public private(set) var arrivals: Int
    public private(set) var invited: Bool

    public init(arrivals: Int = 0, invited: Bool = false) {
        self.arrivals = arrivals
        self.invited = invited
    }

    /// Counts an arrival. True exactly once, when the invitation falls due. The caller stores the new state
    /// before it shows anything, so a crash can lose the invitation but never repeat it.
    public mutating func arrival() -> Bool {
        guard !invited else { return false }
        arrivals += 1
        guard arrivals >= Self.dueAt else { return false }
        invited = true
        return true
    }
}
