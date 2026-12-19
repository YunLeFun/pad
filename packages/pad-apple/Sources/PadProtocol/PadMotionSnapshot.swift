import Foundation

/// Cumulative values within one ordered interval between TCP commands.
public struct PadMotionSnapshot: Codable, Equatable, Sendable {
    public var epoch: UInt64
    public var sequence: UInt64 = 0
    public var x = 0.0
    public var y = 0.0
    public var scrollX = 0.0
    public var scrollY = 0.0

    public init(epoch: UInt64) { self.epoch = epoch }

    public mutating func append(_ command: PadCommand) -> Bool {
        var next = self
        switch command {
        case let .pointerDelta(dx, dy):
            next.x += dx
            next.y += dy
        case let .scrollDelta(dx, dy, .changed):
            next.scrollX += dx
            next.scrollY += dy
        default: return false
        }
        guard next.valid, sequence < UInt64.max else { return false }
        next.sequence += 1
        self = next
        return true
    }

    public var valid: Bool {
        abs(x) <= 1e8 && abs(y) <= 1e8 && abs(scrollX) <= 1e8 && abs(scrollY) <= 1e8
    }

    public mutating func consume(_ next: Self) -> [PadCommand] {
        guard next.valid, next.epoch == epoch, next.sequence > sequence else { return [] }
        var result: [PadCommand] = []
        if next.x != x || next.y != y {
            result.append(.pointerDelta(dx: next.x - x, dy: next.y - y))
        }
        if next.scrollX != scrollX || next.scrollY != scrollY {
            result.append(.scrollDelta(dx: next.scrollX - scrollX, dy: next.scrollY - scrollY, phase: .changed))
        }
        self = next
        return result
    }
}
