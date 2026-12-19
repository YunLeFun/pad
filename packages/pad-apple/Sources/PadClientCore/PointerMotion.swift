import Foundation
import PadProtocol

/// Integrates real samples immediately, retaining sub-threshold motion across callbacks.
public struct PointerMotion: Sendable {
    private var previous: CGPoint
    private var timestamp: TimeInterval
    private var dx = 0.0
    private var dy = 0.0
    public private(set) var travel = 0.0

    public init(start: CGPoint, timestamp: TimeInterval) {
        previous = start
        self.timestamp = timestamp
    }

    public mutating func append(_ point: CGPoint, timestamp: TimeInterval) {
        let x = point.x - previous.x
        let y = point.y - previous.y
        let distance = hypot(x, y)
        let elapsed = timestamp - self.timestamp
        // Preserve the original 120 Hz curve at all sampling rates.
        let speed = distance / (elapsed > 0 ? elapsed : 1.0 / 120)
        let gain = 1.35 * min(2.6, 1 + speed / (18 * 120))
        dx += x * gain
        dy += y * gain
        travel += distance
        previous = point
        self.timestamp = timestamp
    }

    public mutating func takeDelta() -> PadCommand? {
        guard abs(dx) > 0.1 || abs(dy) > 0.1 else { return nil }
        defer { dx = 0; dy = 0 }
        return .pointerDelta(dx: dx, dy: dy)
    }
}
