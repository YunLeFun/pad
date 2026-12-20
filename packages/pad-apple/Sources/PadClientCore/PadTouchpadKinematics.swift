import Foundation
import PadProtocol

/// Apple-inspired velocity-based pointer acceleration for 120Hz trackpad gestures.
public enum PadTouchpadKinematics {
    public enum ScrollEdge: CaseIterable, Sendable { case left, right }

    /// Keep at least 70% of the usable width for pointer movement.
    public static func scrollStrip(
        width: CGFloat, trailingInset: CGFloat, edge: ScrollEdge = .right
    ) -> Range<CGFloat> {
        let end = max(0, width - max(0, trailingInset))
        let size = min(48, end * 0.15)
        return edge == .left ? 0..<size : (end - size)..<end
    }

    public static func pointerDelta(
        rawDX: Double,
        rawDY: Double,
        dt: Double,
        baseSensitivity: Double = 1.45
    ) -> (dx: Double, dy: Double)? {
        guard rawDX.isFinite, rawDY.isFinite, dt.isFinite, baseSensitivity.isFinite,
              dt > 0, baseSensitivity > 0 else {
            return nil
        }

        let clampedDt = min(max(dt, 1.0 / 240.0), 0.05)
        let distance = hypot(rawDX, rawDY)
        let speed = distance / clampedDt
        let boost = speed > 120 ? min(2.4, pow((speed - 120.0) / 520.0, 1.15) * 1.45) : 0
        let acceleration = 1.0 + boost

        let dx = rawDX * baseSensitivity * acceleration
        let dy = rawDY * baseSensitivity * acceleration
        guard hypot(dx, dy) >= 0.08 else { return nil }
        return (dx: dx, dy: dy)
    }
}

/// Converts smooth drag deltas into discrete character/word/line cursor commands
/// with gesture-level axis hysteresis so horizontal scrubbing never drifts across lines.
public struct PadCaretScrubber: Sendable {
    private enum LockedAxis: Sendable {
        case horizontal
        case vertical
    }

    public var horizontalStep: Double
    public var verticalStep: Double
    public var wordHorizontalStep: Double
    public var axisLockRatio: Double
    public var axisLockThreshold: Double

    private var accumX: Double = 0
    private var accumY: Double = 0
    private var lockedAxis: LockedAxis?

    public init(
        horizontalStep: Double = 16,
        verticalStep: Double = 24,
        wordHorizontalStep: Double = 26,
        axisLockRatio: Double = 2.2,
        axisLockThreshold: Double = 8
    ) {
        self.horizontalStep = horizontalStep
        self.verticalStep = verticalStep
        self.wordHorizontalStep = wordHorizontalStep
        self.axisLockRatio = axisLockRatio
        self.axisLockThreshold = axisLockThreshold
    }

    public mutating func reset() {
        accumX = 0
        accumY = 0
        lockedAxis = nil
    }

    public mutating func feed(
        dx: Double,
        dy: Double,
        isSelecting: Bool,
        wordJump: Bool
    ) -> [PadCommand] {
        guard dx.isFinite, dy.isFinite else { return [] }

        if wordJump {
            lockedAxis = .horizontal
            accumY = 0
        }

        if lockedAxis == nil {
            accumX += dx
            accumY += dy
            let absX = abs(accumX)
            let absY = abs(accumY)
            if absX >= axisLockThreshold && absX > absY * axisLockRatio {
                lockedAxis = .horizontal
                accumY = 0
            } else if absY >= axisLockThreshold && absY > absX * axisLockRatio {
                lockedAxis = .vertical
                accumX = 0
            }
        } else if lockedAxis == .horizontal {
            accumX += dx
            accumY = 0
        } else {
            accumY += dy
            accumX = 0
        }

        var commands: [PadCommand] = []
        let hStep = max(1, wordJump ? wordHorizontalStep : horizontalStep)
        var hMods: PadModifierFlags = []
        if isSelecting { hMods.insert(.shift) }
        if wordJump { hMods.insert(.option) }

        while abs(accumX) >= hStep {
            let moveRight = accumX > 0
            accumX += moveRight ? -hStep : hStep
            commands.append(
                .keyTap(
                    keyCode: moveRight ? .rightArrow : .leftArrow,
                    modifiers: hMods,
                    emitModifierFlagsChanged: !hMods.isEmpty
                )
            )
        }

        if !wordJump {
            let vStep = max(1, verticalStep)
            let vMods: PadModifierFlags = isSelecting ? [.shift] : []
            while abs(accumY) >= vStep {
                let moveDown = accumY > 0
                accumY += moveDown ? -vStep : vStep
                commands.append(
                    .keyTap(
                        keyCode: moveDown ? .downArrow : .upArrow,
                        modifiers: vMods,
                        emitModifierFlagsChanged: !vMods.isEmpty
                    )
                )
            }
        }

        return commands
    }
}
