import CoreMotion
import Foundation
import Observation
import PadClientCore
import SwiftUI

@MainActor
@Observable
final class AirMouseController {
    private let manager = CMMotionManager()
    @ObservationIgnored private var lastTimestamp: TimeInterval?
    @ObservationIgnored private var runID: UUID?

    private(set) var sessionID: UUID?
    var isActive: Bool { sessionID != nil }
    var isAvailable: Bool { manager.isDeviceMotionAvailable }

    func start(sessionID: UUID, sensitivity: Double, onDelta: @escaping @MainActor @Sendable (Double, Double) -> Void) {
        guard isAvailable else { return }
        stop()
        self.sessionID = sessionID
        // A rapid stop/start can leave queued samples even within the same session.
        let run = UUID()
        runID = run
        let mapper = PadAirMouseMapper(sensitivity: sensitivity)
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
                // Ignore stale samples after an interruption instead of replaying a jump.
                guard let previous, time - previous <= 0.05,
                      ProcessInfo.processInfo.systemUptime - time < 0.05 else { return }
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

/// Release, gesture cancellation and removal all disarm the same motion session.
struct AirMouseHoldControl: View {
    let controller: AirMouseController
    let client: PadLANClient
    let sessionID: UUID
    var precision = false
    var expanded = false
    @AppStorage("yunpad.airMouseSpeed") private var speed = 1.0
    @Environment(\.scenePhase) private var scenePhase
    @GestureState private var held = false

    var body: some View {
        let ready = controller.isAvailable && client.isConnected && client.activeSessionID == sessionID
            && client.pendingApprovalRequest == nil && scenePhase == .active
        Group {
            if expanded {
                ToolTile(tool: .airMouse, active: controller.isActive)
            } else {
                Image(systemName: "gyroscope")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(controller.isActive ? Color.white : Color.primary)
                    .frame(width: 44, height: 44)
                    .background(controller.isActive ? Color.accentColor : .clear, in: Circle())
                    .capsuleSurface()
                    .contentShape(Circle())
            }
        }
            .opacity(ready ? 1 : 0.5)
            .gesture(DragGesture(minimumDistance: 0)
                .updating($held) { _, held, _ in held = true }
                .onEnded { _ in controller.stop() })
            .onChange(of: held) { [client, sessionID] _, pressed in
                guard pressed, ready else { controller.stop(); return }
                let sensitivity = 520 * min(2, max(0.5, speed)) * (precision ? 0.35 : 1)
                controller.start(sessionID: sessionID, sensitivity: sensitivity) { [weak client, sessionID] dx, dy in
                    guard let client, client.isConnected, client.activeSessionID == sessionID,
                          client.pendingApprovalRequest == nil else { return }
                    client.send(.pointerDelta(dx: dx, dy: dy))
                }
            }
            .onChange(of: ready) { _, ready in if !ready { controller.stop() } }
            .onDisappear { controller.stop() }
            .accessibilityElement()
            .accessibilityLabel("体感飞鼠")
            .accessibilityValue(controller.isActive ? "移动中" : "已停止")
            .accessibilityHint("按住并转动手机移动指针，松手停止")
            .accessibilityAddTraits(.allowsDirectInteraction)
    }
}
