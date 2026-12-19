import Foundation

public struct PadAirMouseMapper: Sendable {
    public var sensitivity: Double
    public var deadZone: Double

    public init(sensitivity: Double = 520, deadZone: Double = 0.06) {
        self.sensitivity = sensitivity
        self.deadZone = deadZone
    }

    /// Rates are in device axes (rad/s). Gravity points down, so clockwise yaw
    /// viewed from above is positive regardless of portrait, landscape, or flat inclination.
    /// The pitch axis is derived orthogonally to gravity so yaw never leaks into vertical motion.
    public func delta(
        rotationRate: SIMD3<Double>,
        gravity: SIMD3<Double>,
        dt: Double
    ) -> (dx: Double, dy: Double)? {
        guard rotationRate.x.isFinite, rotationRate.y.isFinite, rotationRate.z.isFinite,
              gravity.x.isFinite, gravity.y.isFinite, gravity.z.isFinite,
              dt.isFinite, dt > 0 else {
            return nil
        }

        let gravityLen = sqrt((gravity * gravity).sum())
        guard gravityLen.isFinite, gravityLen > 1e-6 else { return nil }
        let g = gravity / gravityLen

        let horizontal = (rotationRate * g).sum()
        let pitchAxis: SIMD3<Double>
        let xyLen = hypot(g.x, g.y)
        if xyLen > 0.15 {
            // cross((0, 0, 1), g) normalized in the screen plane: orthogonal to gravity across all portrait/landscape rolls.
            pitchAxis = SIMD3(-g.y / xyLen, g.x / xyLen, 0)
        } else {
            // Nearly flat face-up/face-down: project device +X orthogonal to gravity.
            let raw = SIMD3(1, 0, 0) - g * g.x
            let rawLen = sqrt((raw * raw).sum())
            pitchAxis = rawLen > 1e-6 ? raw / rawLen : SIMD3(1, 0, 0)
        }

        // Raising the top edge relative to the horizon rotates positively around pitchAxis, opposite to screen Y.
        let vertical = -(rotationRate * pitchAxis).sum()
        let speed = hypot(horizontal, vertical)
        guard speed.isFinite, speed > deadZone else { return nil }
        let acceleration = 1 + min(1.8, speed * 0.45)
        // Ease into movement without adding a frame of filtering delay.
        let ramp = min(1, (speed - deadZone) / 0.14)
        let scale = sensitivity * min(dt, 0.1) * acceleration * ramp
        return (horizontal * scale, vertical * scale)
    }
}
