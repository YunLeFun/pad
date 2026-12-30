import PadProtocol

/// Converts cumulative finger translation in points into discrete spatial moves.
/// Create a fresh accumulator for each gesture. No movement is scheduled after lift.
public struct PadFocusDrag: Sendable {
    private var lastX = 0.0
    private var lastY = 0.0
    private var x = 0.0
    private var y = 0.0
    private var previous: PadFocusDirection?

    public init() {}

    public mutating func update(dx: Double, dy: Double) -> [PadFocusDirection] {
        // Discard unused travel on reversal so backtracking feels like a fresh swipe.
        let deltaX = dx - lastX
        let deltaY = dy - lastY
        lastX = dx
        lastY = dy
        x = x * deltaX < 0 ? deltaX : x + deltaX
        y = y * deltaY < 0 ? deltaY : y + deltaY

        let horizontalDirection: PadFocusDirection = x > 0 ? .right : .left
        let verticalDirection: PadFocusDirection = y > 0 ? .down : .up
        let repeatDistance = 36.0
        let horizontalThreshold = previous == horizontalDirection ? repeatDistance : 18
        let verticalThreshold = previous == verticalDirection ? repeatDistance : 18
        let canMoveX = abs(x) >= horizontalThreshold
        let canMoveY = abs(y) >= verticalThreshold
        guard canMoveX || canMoveY else { return [] }

        // An unfinished repeat must not block a short stroke on the other axis.
        let horizontal = canMoveX && (!canMoveY || abs(x) >= abs(y))
        let direction = horizontal ? horizontalDirection : verticalDirection
        let distance = horizontal ? abs(x) - horizontalThreshold : abs(y) - verticalThreshold
        guard let extraSteps = Int(exactly: (distance / repeatDistance).rounded(.down)) else { return [] }
        let remainder = distance.truncatingRemainder(dividingBy: repeatDistance)
        // Drop perpendicular drift after committing to the dominant axis.
        x = horizontal ? (x < 0 ? -remainder : remainder) : 0
        y = horizontal ? 0 : (y < 0 ? -remainder : remainder)
        previous = direction
        return Array(repeating: direction, count: 1 + extraSteps)
    }
}
