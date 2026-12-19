import PadProtocol

/// A stationary two-finger press wins once, either at first lift or after the hold.
public struct PadTouchpadClick: Sendable {
    public static let holdMilliseconds = 180
    private var count = 0
    private var consumed = false
    public init() {}

    public mutating func begin(count: Int, travel: Double, elapsed: Double) {
        guard !consumed else { return }
        self.count = count
        if travel >= 5 || elapsed > 0.15 || count > 3 { consumed = true }
    }

    public mutating func resolve(travel: Double, elapsed: Double, lifting: Bool) -> PadMouseButton? {
        guard !consumed, travel < 5 else { return nil }
        if !lifting && count != 2 { return nil }
        consumed = true
        switch count {
        case 2: return .right
        case 3 where elapsed < 0.3: return .middle
        default: return nil
        }
    }
}
