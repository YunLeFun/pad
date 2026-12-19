import CoreMotion
import Foundation
import Observation
import PadClientCore

@MainActor
@Observable
final class AirMouseController {
    private let manager = CMMotionManager()
    @ObservationIgnored private var lastTimestamp: TimeInterval?
    @ObservationIgnored private var runID: UUID?

    private(set) var sessionID: UUID?
    var isActive: Bool { sessionID != nil }
    var isAvailable: Bool { manager.isDeviceMotionAvailable }
    var sensitivity = 520.0

    func start(sessionID: UUID, onDelta: @escaping @MainActor @Sendable (Double, Double) -> Void) {
        guard isAvailable else { return }
        stop()
        self.sessionID = sessionID
        // A rapid stop/start can leave queued samples even within the same session.
        let run = UUID()
        runID = run
        manager.deviceMotionUpdateInterval = 1.0 / 60.0
        manager.startDeviceMotionUpdates(to: .main) { @Sendable [weak self] motion, error in
            guard let motion, error == nil else {
                Task { @MainActor in
                    if self?.runID == run { self?.stop() }
                }
                return
            }
            let time = motion.timestamp
            let r = motion.rotationRate
            let g = motion.gravity
            let rate = SIMD3(r.x, r.y, r.z)
            let gravity = SIMD3(g.x, g.y, g.z)
            Task { @MainActor in
                guard let self, self.runID == run, self.sessionID == sessionID else { return }
                let previous = self.lastTimestamp
                self.lastTimestamp = time
                guard let previous else { return }
                let mapper = PadAirMouseMapper(sensitivity: self.sensitivity)
                if let delta = mapper.delta(rotationRate: rate, gravity: gravity, dt: time - previous) {
                    onDelta(delta.dx, delta.dy)
                }
            }
        }
    }

    func stop() {
        guard isActive else { return }
        runID = nil
        sessionID = nil
        lastTimestamp = nil
        manager.stopDeviceMotionUpdates()
    }

    func cancelIfSessionChanged(activeSessionID: UUID?) {
        if sessionID != activeSessionID { stop() }
    }
}
