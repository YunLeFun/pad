import PadClientCore
import PadProtocol
import SwiftUI
import UIKit

/// Option 1 Fallback: Two-tap anchor driving native macOS `⌘⌃⇧4` clipboard screenshot.
/// Eliminates continuous hold-to-drag fatigue with relay sliding, precision damping,
/// Air Mouse, hold-to-pan Spacebar, physical volume shutter, and 1.5s held-button lease heartbeat.
struct FallbackCaptureView: View {
    let client: PadLANClient
    let sessionID: UUID
    let bannerMessage: String
    let canRequestUpgrade: Bool
    let onRequestPermission: () -> Void
    let onRetryStudio: () -> Void
    let onDismiss: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("yunpad.captureAutoPaste") private var autoPaste = true
    @State private var machine = PadFallbackCaptureStateMachine()
    @State private var precisionMode = false
    @State private var airMouse = AirMouseController()
    @State private var volumeController = HardwareVolumeController()
    @State private var isPanning = false
    @State private var heartbeatTask: Task<Void, Never>?
    @State private var isFinishing = false
    @State private var didStart = false
    @State private var statusBanner: String?

    var body: some View {
        VStack(spacing: 14) {
            topBanner
            stepIndicator
            touchSurface
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            controlsBar
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 16)
        .background {
            HardwareVolumeBridgeView(controller: volumeController)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .onAppear {
            startIfNeeded()
            syncVolumeShutter()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase != .active {
                cancelAndCleanup(dismissAfter: false)
            }
            syncVolumeShutter()
        }
        .onChange(of: client.activeSessionID) { _, newID in
            if newID != sessionID || !client.isConnected {
                cancelAndCleanup(dismissAfter: true)
            }
        }
        .onChange(of: machine.phase) { _, phase in
            updateHeartbeat(for: phase)
            syncVolumeShutter()
        }
        .onDisappear {
            cancelAndCleanup(dismissAfter: false)
        }
    }

    private var topBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(.yellow)
            Text(statusBanner ?? bannerMessage)
                .font(.caption.weight(.medium))
                .foregroundStyle(.white)
                .lineLimit(2)
            Spacer(minLength: 4)
            if canRequestUpgrade {
                Button("去授权") {
                    cancelAndCleanup(dismissAfter: false)
                    onRequestPermission()
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .tint(.cyan)
                Button("重试") {
                    cancelAndCleanup(dismissAfter: false)
                    onRetryStudio()
                }
                .font(.caption.weight(.medium))
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(.white)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var stepIndicator: some View {
        let title: String
        let subtitle: String
        let accent: Color
        switch machine.phase {
        case .idle:
            title = isFinishing ? "正在完成截图…" : "正在准备原生截屏…"
            subtitle = autoPaste ? "截完将自动粘贴到 Mac" : "截完将保存到 Mac 剪贴板"
            accent = .green
        case let .aiming(windowMode):
            title = windowMode ? "步骤 1 · 指向目标窗口" : "步骤 1 · 瞄准选区起点"
            subtitle = windowMode ? "轻点触控板或按音量键直接拍下窗口" : "单指滑动移到角落 · 轻点或按音量键钉住"
            accent = .cyan
        case let .dragging(panning):
            title = panning ? "正在平移整个选框" : "步骤 2 · 接力滑动拉框"
            subtitle = "可随时抬手接力 · 轻点或按音量键完成截图"
            accent = .orange
        }

        return HStack(spacing: 12) {
            Circle()
                .fill(accent)
                .frame(width: 10, height: 10)
                .shadow(color: accent.opacity(0.7), radius: 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.72))
            }
            Spacer()
        }
        .padding(.horizontal, 4)
    }

    private var touchSurface: some View {
        ZStack {
            FallbackPadSurface(
                enabled: !isFinishing && client.isConnected && client.activeSessionID == sessionID,
                precisionMode: precisionMode,
                onDelta: { dx, dy in
                    guard client.activeSessionID == sessionID, client.isConnected else { return }
                    client.send(.pointerDelta(dx: dx, dy: dy))
                },
                onPrimaryTap: {
                    triggerPrimary()
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(
                        isDraggingPhase ? Color.orange.opacity(0.7) : Color.white.opacity(0.22),
                        lineWidth: isDraggingPhase ? 2 : 1
                    )
                    .allowsHitTesting(false)
            )

            VStack {
                HStack {
                    Toggle(isOn: $precisionMode) {
                        Label("精微", systemImage: "scope")
                            .font(.caption.weight(.semibold))
                    }
                    .toggleStyle(.button)
                    .buttonBorderShape(.capsule)
                    .tint(.cyan)
                    .accessibilityIdentifier("yunpad.capture.fallback.precision")

                    Spacer()

                    Button {
                        toggleAirMouse()
                    } label: {
                        Label("飞鼠", systemImage: "gyroscope")
                            .font(.caption.weight(.semibold))
                            .symbolEffect(.pulse, isActive: airMouse.isActive)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(airMouse.isActive ? .cyan : .white.opacity(0.18))
                    .disabled(!airMouse.isAvailable || !client.isConnected)
                    .accessibilityIdentifier("yunpad.capture.fallback.airMouse")
                }
                Spacer()
                if isDraggingPhase {
                    Label("起点已锁定，放心抬手接力", systemImage: "pin.fill")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.55), in: Capsule())
                        .allowsHitTesting(false)
                } else {
                    Label("支持侧边音量键当快门", systemImage: "iphone.radiowaves.left.and.right")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.55))
                        .allowsHitTesting(false)
                }
            }
            .padding(14)
        }
    }

    private var controlsBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                switch machine.phase {
                case .aiming(let windowMode):
                    Button {
                        HapticEngine.shared.play(.caretTick)
                        send(machine.toggleWindowMode())
                    } label: {
                        Label(windowMode ? "切自由框选" : "切窗口", systemImage: windowMode ? "rectangle.dashed" : "macwindow")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.bordered)
                    .tint(.white)
                    .accessibilityIdentifier("yunpad.capture.fallback.windowToggle")

                    Button {
                        triggerPrimary()
                    } label: {
                        Label(windowMode ? "拍下窗口" : "钉住起点", systemImage: windowMode ? "camera.shutter.button.fill" : "pin.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.cyan)
                    .accessibilityIdentifier("yunpad.capture.fallback.primary")

                case .dragging:
                    Text("按住平移选框")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(isPanning ? Color.orange : Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { _ in
                                    if !isPanning {
                                        isPanning = true
                                        HapticEngine.shared.play(.caretTick)
                                        send(machine.setPanning(true))
                                    }
                                }
                                .onEnded { _ in
                                    if isPanning {
                                        isPanning = false
                                        send(machine.setPanning(false))
                                    }
                                }
                        )
                        .accessibilityAddTraits(.isButton)
                        .accessibilityIdentifier("yunpad.capture.fallback.pan")

                    Button {
                        triggerPrimary()
                    } label: {
                        Label("拍下截图", systemImage: "camera.shutter.button.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .accessibilityIdentifier("yunpad.capture.fallback.shutter")

                case .idle:
                    ProgressView()
                        .tint(.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
            }

            HStack {
                Toggle(isOn: $autoPaste) {
                    Label("截完自动粘贴", systemImage: "doc.on.clipboard")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.88))
                }
                .toggleStyle(.switch)
                .tint(.cyan)
                Spacer()
                Button("取消") {
                    cancelAndCleanup(dismissAfter: true)
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.85))
                .frame(minWidth: 56, minHeight: 40)
            }
            .padding(.horizontal, 4)
        }
    }

    private var isDraggingPhase: Bool {
        if case .dragging = machine.phase { return true }
        return false
    }

    private func startIfNeeded() {
        guard !didStart, client.isConnected, client.activeSessionID == sessionID else { return }
        didStart = true
        send(machine.begin())
    }

    private func triggerPrimary() {
        guard !isFinishing, client.isConnected, client.activeSessionID == sessionID else { return }
        let outcome = machine.primaryTrigger()
        send(outcome.commands)
        if outcome.completed {
            HapticEngine.shared.play(.voiceTrigger)
            isFinishing = true
            isPanning = false
            airMouse.stop()
            heartbeatTask?.cancel()
            heartbeatTask = nil
            let shouldAutoPaste = autoPaste
            let activeSession = sessionID
            Task { @MainActor in
                if shouldAutoPaste {
                    try? await Task.sleep(for: .milliseconds(260))
                    if client.isConnected && client.activeSessionID == activeSession {
                        client.send(.keyTap(keyCode: .v, modifiers: [.command], emitModifierFlagsChanged: true))
                    }
                } else {
                    try? await Task.sleep(for: .milliseconds(160))
                }
                onDismiss()
            }
        } else {
            HapticEngine.shared.play(.click)
        }
    }

    private func toggleAirMouse() {
        if airMouse.isActive {
            airMouse.stop()
        } else if client.isConnected, client.activeSessionID == sessionID {
            airMouse.start(sessionID: sessionID) { [weak client = client] dx, dy in
                guard let client, client.activeSessionID == sessionID, client.isConnected else { return }
                let scale = precisionMode ? 0.35 : 1.0
                client.send(.pointerDelta(dx: dx * scale, dy: dy * scale))
            }
        }
        HapticEngine.shared.play(.caretTick)
    }

    private func updateHeartbeat(for phase: PadFallbackCaptureStateMachine.Phase) {
        heartbeatTask?.cancel()
        heartbeatTask = nil
        guard case .dragging = phase else { return }
        heartbeatTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1500))
                guard !Task.isCancelled else { return }
                guard client.isConnected, client.activeSessionID == sessionID else { return }
                send(machine.leaseHeartbeat())
            }
        }
    }

    private func syncVolumeShutter() {
        let shouldMonitor = scenePhase == .active
            && client.isConnected
            && client.activeSessionID == sessionID
            && !isFinishing
            && machine.phase != .idle
        volumeController.update(active: shouldMonitor, sessionID: sessionID) { _, _ in
            triggerPrimary()
        }
    }

    private func send(_ commands: [PadCommand]) {
        for command in commands {
            client.send(command)
        }
    }

    private func cancelAndCleanup(dismissAfter: Bool) {
        heartbeatTask?.cancel()
        heartbeatTask = nil
        airMouse.stop()
        volumeController.stop()
        isPanning = false
        if !isFinishing {
            let cleanup = machine.cancel()
            if client.isConnected && client.activeSessionID == sessionID {
                send(cleanup)
            }
        }
        if dismissAfter {
            onDismiss()
        }
    }
}

/// Lightweight single-finger touchpad surface specialized for precision cursor aiming and tap-to-anchor.
private struct FallbackPadSurface: UIViewRepresentable {
    let enabled: Bool
    let precisionMode: Bool
    let onDelta: (Double, Double) -> Void
    let onPrimaryTap: () -> Void

    func makeUIView(context: Context) -> FallbackPadUIView {
        let view = FallbackPadUIView()
        view.accessibilityIdentifier = "yunpad.capture.fallback.pad"
        return view
    }

    func updateUIView(_ view: FallbackPadUIView, context: Context) {
        view.enabled = enabled
        view.precisionMode = precisionMode
        view.onDelta = onDelta
        view.onPrimaryTap = onPrimaryTap
    }
}

@MainActor
private final class FallbackPadUIView: UIView {
    var enabled = true
    var precisionMode = false
    var onDelta: ((Double, Double) -> Void)?
    var onPrimaryTap: (() -> Void)?

    private var activeTouch: UITouch?
    private var lastPoint = CGPoint.zero
    private var lastTime: TimeInterval = 0
    private var startTime: TimeInterval = 0
    private var travel: CGFloat = 0
    private var pulseLayer = CALayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor.white.withAlphaComponent(0.08)
        isMultipleTouchEnabled = false
        pulseLayer.bounds = CGRect(x: 0, y: 0, width: 42, height: 42)
        pulseLayer.cornerRadius = 21
        pulseLayer.borderWidth = 2
        pulseLayer.borderColor = UIColor.systemCyan.cgColor
        pulseLayer.opacity = 0
        layer.addSublayer(pulseLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard enabled, activeTouch == nil, let touch = touches.first else { return }
        activeTouch = touch
        lastPoint = touch.location(in: self)
        let now = event?.timestamp ?? touch.timestamp
        startTime = now
        lastTime = now
        travel = 0
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard enabled, let touch = activeTouch, touches.contains(touch) else { return }
        let point = touch.location(in: self)
        let now = event?.timestamp ?? touch.timestamp
        let dx = Double(point.x - lastPoint.x)
        let dy = Double(point.y - lastPoint.y)
        let dt = max(1.0 / 240.0, now - lastTime)
        lastPoint = point
        lastTime = now
        travel += hypot(CGFloat(dx), CGFloat(dy))

        let factor = precisionMode ? 0.35 : 1.0
        if let scaled = PadTouchpadKinematics.pointerDelta(rawDX: dx, rawDY: dy, dt: dt) {
            onDelta?(scaled.dx * factor, scaled.dy * factor)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch) else { return }
        let point = touch.location(in: self)
        let elapsed = (event?.timestamp ?? touch.timestamp) - startTime
        activeTouch = nil
        if enabled && travel < 9 && elapsed < 0.28 {
            showPulse(at: point)
            onPrimaryTap?()
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        activeTouch = nil
    }

    private func showPulse(at point: CGPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pulseLayer.position = point
        CATransaction.commit()
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.5
        scale.toValue = 1.65
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.9
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.duration = 0.28
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        group.animations = [scale, fade]
        pulseLayer.add(group, forKey: "tap")
    }
}
