import PadClientCore
import PadProtocol
import SwiftUI

/// Press-and-hold repeatable button for spatial and linear focus navigation controls.
@MainActor
struct FocusRepeatableButton<Label: View>: View {
    let sessionID: UUID?
    let enabled: Bool
    let cornerRadius: CGFloat
    let accessibilityLabel: String
    let accessibilityIdentifier: String
    let action: @MainActor () -> Void
    @ViewBuilder let label: () -> Label

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var isTracking = false
    @State private var controller = PadRepeatablePressController(
        initialDelay: .milliseconds(340),
        repeatInterval: .milliseconds(130)
    )
    @State private var gestureActive = false
    @State private var isVisualPressed = false

    private var canFire: Bool {
        enabled && scenePhase == .active && sessionID != nil
    }

    var body: some View {
        label()
            .opacity(enabled ? (isVisualPressed ? 0.65 : 1) : 0.45)
            .scaleEffect(isVisualPressed && !reduceMotion ? 0.94 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.14), value: isVisualPressed)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityIdentifier(accessibilityIdentifier)
            .accessibilityAction {
                if canFire { action() }
            }
            .overlay {
                GeometryReader { proxy in
                    let bounds = CGRect(origin: .zero, size: proxy.size)
                    Color.clear
                        .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .updating($isTracking) { _, state, _ in
                                    state = true
                                }
                                .onChanged { value in
                                    let inside = bounds.contains(value.location)
                                    if !gestureActive {
                                        gestureActive = true
                                        controller.pressBegan(
                                            sessionID: sessionID,
                                            inBounds: inside && canFire,
                                            firesOnPress: true
                                        ) { boundSession in
                                            guard boundSession == sessionID, canFire else { return }
                                            action()
                                        }
                                    } else {
                                        controller.dragChanged(inBounds: inside && canFire)
                                    }
                                    isVisualPressed = controller.isPressed
                                }
                                .onEnded { value in
                                    let inside = bounds.contains(value.location)
                                    controller.pressEnded(inBounds: inside && canFire) { boundSession in
                                        guard boundSession == sessionID, canFire else { return }
                                        action()
                                    }
                                    gestureActive = false
                                    isVisualPressed = false
                                }
                        )
                }
            }
            .onChange(of: sessionID) { _, newSessionID in
                controller.cancelIfSessionChanged(activeSessionID: newSessionID)
                if !controller.isPressed { isVisualPressed = false }
            }
            .onChange(of: enabled) { _, isEnabled in
                if !isEnabled {
                    controller.cancel()
                    gestureActive = false
                    isVisualPressed = false
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active {
                    controller.cancel()
                    gestureActive = false
                    isVisualPressed = false
                }
            }
            .onChange(of: isTracking) { _, tracking in
                if !tracking {
                    controller.cancel()
                    gestureActive = false
                    isVisualPressed = false
                }
            }
            .onDisappear {
                controller.cancel()
                gestureActive = false
                isVisualPressed = false
            }
    }
}

/// Spatial navigation with a continuous touch surface or repeatable directional buttons.
struct FocusNavigationPadView: View {
    let client: PadLANClient
    let reduceMotion: Bool

    @AppStorage("yunpad.focus.useTouchpad") private var useTouchpad = true
    @State private var boundaryPulse = false
    @State private var boundaryPulseTask: Task<Void, Never>?

    var body: some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            let width = proxy.size.width
            let compact = height < 190 || width < 270
            let state = client.focusNavState

            Group {
                if !client.supportsFocusNavigation {
                    statusCard(
                        symbol: "arrow.triangle.2.circlepath",
                        tint: .orange,
                        title: "需要更新 Mac 端云板",
                        message: "更新并重启 Mac 端后即可使用无障碍焦点导航。",
                        showRefresh: false
                    )
                } else {
                    switch state.status {
                    case .active:
                        if let current = state.current {
                            activePad(current: current, availableWidth: width, availableHeight: height, compact: compact)
                        } else {
                            statusCard(
                                symbol: "viewfinder",
                                tint: .secondary,
                                title: "未发现可操作控件",
                                message: state.message ?? "尝试切换窗口或重新扫描。",
                                showRefresh: true
                            )
                        }
                    case .inactive:
                        VStack(spacing: 10) {
                            ProgressView()
                            Text("正在扫描窗口控件…")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    case .permissionDenied:
                        statusCard(
                            symbol: "lock.shield",
                            tint: .orange,
                            title: "需要辅助功能权限",
                            message: state.message ?? "请在 Mac 菜单栏「云板」中授权辅助功能。",
                            showRefresh: true
                        )
                    case .empty:
                        statusCard(
                            symbol: "square.dashed",
                            tint: .secondary,
                            title: "未发现可操作控件",
                            message: state.message ?? "可点「重新扫描」或切回指针模式。",
                            showRefresh: true
                        )
                    case .unavailable:
                        statusCard(
                            symbol: "macwindow",
                            tint: .secondary,
                            title: "暂无可扫描窗口",
                            message: state.message ?? "请先切换到需要操作的 Mac 应用窗口。",
                            showRefresh: true
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: client.focusBoundaryTick) { _, tick in
            guard tick > 0 else { return }
            HapticEngine.shared.play(.focusBoundary)
            boundaryPulseTask?.cancel()
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.1)) {
                boundaryPulse = true
            }
            boundaryPulseTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                    boundaryPulse = false
                }
            }
        }
        .onDisappear {
            boundaryPulseTask?.cancel()
            boundaryPulseTask = nil
            boundaryPulse = false
        }
    }

    private func activePad(
        current: PadFocusElementSummary,
        availableWidth: CGFloat,
        availableHeight: CGFloat,
        compact: Bool
    ) -> some View {
        let readoutHeight: CGFloat = 44
        let spacing: CGFloat = compact ? 8 : 10
        let remainingHeight = max(108, availableHeight - readoutHeight - spacing - 8)
        let maxPadSpan = min(remainingHeight, min(availableWidth - 24, 240))
        let cell = max(36, min(compact ? 50 : 62, (maxPadSpan - spacing * 2) / 3))
        let dpadGap = max(6, min(10, cell * 0.16))

        return VStack(spacing: spacing) {
            HStack(spacing: 4) {
                readoutPill(current: current, message: client.focusNavState.message)
                Button {
                    HapticEngine.shared.play(.caretTick)
                    useTouchpad.toggle()
                } label: {
                    Image(systemName: useTouchpad ? "dpad" : "hand.draw")
                        .font(.body.weight(.medium))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(useTouchpad ? "切换到方向键" : "切换到焦点触控板")
                .accessibilityIdentifier("yunpad.focus.toggleStyle")
            }
            .frame(maxWidth: min(availableWidth, 408))

            if useTouchpad {
                FocusTouchSurface(client: client, current: current)
                    .id(client.activeSessionID)
            } else {
                VStack(spacing: dpadGap) {
                    directionButton(.up, symbol: "chevron.up", label: "向上移动焦点", size: cell)
                    HStack(spacing: dpadGap) {
                        directionButton(.left, symbol: "chevron.left", label: "向左移动焦点", size: cell)
                        activateButton(for: current, size: cell)
                        directionButton(.right, symbol: "chevron.right", label: "向右移动焦点", size: cell)
                    }
                    directionButton(.down, symbol: "chevron.down", label: "向下移动焦点", size: cell)
                }
                .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: current.index)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(swipeGesture)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func readoutPill(current: PadFocusElementSummary, message: String?) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol(for: current.role))
                .font(.caption.weight(.semibold))
                .foregroundStyle(boundaryPulse ? Color.orange : Color.accentColor)
                .accessibilityHidden(true)

            Text(message ?? "\(current.role.displayName) · \(current.title)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            Text("\(current.index + 1)/\(current.totalCount)")
                .font(.caption2.monospacedDigit().weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .capsuleSurface()
        .overlay {
            Capsule()
                .strokeBorder(boundaryPulse ? Color.orange.opacity(0.75) : .clear, lineWidth: 1.5)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("当前焦点：\(current.role.displayName)，\(current.title)，第 \(current.index + 1) 项，共 \(current.totalCount) 项")
        .accessibilityIdentifier("yunpad.focus.readout")
    }

    private func directionButton(_ direction: PadFocusDirection, symbol: String, label: String, size: CGFloat) -> some View {
        let radius = min(18, size * 0.32)
        return FocusRepeatableButton(
            sessionID: client.activeSessionID,
            enabled: client.isConnected && client.supportsFocusNavigation && client.focusNavState.status == .active,
            cornerRadius: radius,
            accessibilityLabel: label,
            accessibilityIdentifier: "yunpad.focus.\(direction.rawValue)"
        ) {
            HapticEngine.shared.play(.caretTick)
            client.moveFocus(direction)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: max(15, size * 0.34), weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: size, height: size)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .contentShape(Rectangle())
        }
    }

    private func activateButton(for current: PadFocusElementSummary, size: CGFloat) -> some View {
        let isInput = current.role.isTextInput
        let title = isInput ? "聚焦" : "点击"
        let symbolName = isInput ? "text.cursor" : "hand.tap.fill"
        return Button {
            HapticEngine.shared.play(.click)
            client.activateFocusedElement()
        } label: {
            VStack(spacing: 2) {
                Image(systemName: symbolName)
                    .font(.system(size: max(14, size * 0.30), weight: .semibold))
                if size >= 46 {
                    Text(title)
                        .font(.system(size: 11, weight: .semibold))
                }
            }
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Color.accentColor, in: RoundedRectangle(cornerRadius: min(20, size * 0.36), style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PadPressStyle())
        .disabled(!current.isEnabled)
        .opacity(current.isEnabled ? 1 : 0.45)
        .accessibilityLabel("\(title)\(current.title)")
        .accessibilityIdentifier("yunpad.focus.activate")
    }

    private func statusCard(
        symbol: String,
        tint: Color,
        title: String,
        message: String,
        showRefresh: Bool
    ) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
            if showRefresh {
                Button {
                    HapticEngine.shared.play(.caretTick)
                    client.refreshFocusNavigation()
                } label: {
                    Label("重新扫描", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 14)
                        .frame(minHeight: 36)
                }
                .capsuleSurface()
                .buttonStyle(PadPressStyle())
                .padding(.top, 2)
                .accessibilityIdentifier("yunpad.focus.retry")
            }
        }
        .padding(.horizontal, 12)
    }

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 28)
            .onEnded { value in
                guard client.supportsFocusNavigation, client.focusNavState.status == .active else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                guard max(abs(dx), abs(dy)) >= 28 else { return }
                let direction: PadFocusDirection
                if abs(dx) >= abs(dy) {
                    direction = dx > 0 ? .right : .left
                } else {
                    direction = dy > 0 ? .down : .up
                }
                HapticEngine.shared.play(.caretTick)
                client.moveFocus(direction)
            }
    }

    private func symbol(for role: PadFocusElementRole) -> String {
        switch role {
        case .button: "button.horizontal"
        case .textInput: "character.cursor.ibeam"
        case .link: "link"
        case .checkbox: "checkmark.square"
        case .radioButton: "smallcircle.filled.circle"
        case .popUpButton: "chevron.up.chevron.down"
        case .tab: "rectangle.topthird.inset.filled"
        case .menuItem: "list.bullet"
        case .listItem: "list.dash"
        case .slider: "slider.horizontal.3"
        case .other: "viewfinder"
        }
    }
}

private struct FocusTouchSurface: View {
    let client: PadLANClient
    let current: PadFocusElementSummary

    @State private var drag = PadFocusDrag()
    @GestureState private var dragging = false

    var body: some View {
        GeometryReader { proxy in
            let offset = min(54, proxy.size.height * 0.35, proxy.size.width * 0.28)
            ZStack {
                Image(systemName: "chevron.up").offset(y: -offset)
                Image(systemName: "chevron.down").offset(y: offset)
                Image(systemName: "chevron.left").offset(x: -offset * 1.35)
                Image(systemName: "chevron.right").offset(x: offset * 1.35)
                Image(systemName: current.role.isTextInput ? "text.cursor" : "hand.tap")
                    .foregroundStyle(Color.accentColor.opacity(current.isEnabled ? 0.8 : 0.35))
            }
            .font(.system(size: min(19, offset * 0.55), weight: .medium))
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 10)
                .updating($dragging) { _, active, _ in active = true }
                .onChanged { move($0.translation) }
                .onEnded {
                    move($0.translation)
                    drag = PadFocusDrag()
                }
                .exclusively(before: TapGesture().onEnded { activate() })
        )
        .onChange(of: dragging) { _, active in
            if !active { drag = PadFocusDrag() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("焦点触控板")
        .accessibilityValue(current.title)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { activate() }
        .accessibilityAction(named: "向上移动焦点") { client.moveFocus(.up) }
        .accessibilityAction(named: "向下移动焦点") { client.moveFocus(.down) }
        .accessibilityAction(named: "向左移动焦点") { client.moveFocus(.left) }
        .accessibilityAction(named: "向右移动焦点") { client.moveFocus(.right) }
        .accessibilityIdentifier("yunpad.focus.touchpad")
    }

    private func move(_ translation: CGSize) {
        for direction in drag.update(dx: translation.width, dy: translation.height) {
            HapticEngine.shared.play(.caretTick)
            client.moveFocus(direction)
        }
    }

    private func activate() {
        guard current.isEnabled else { return }
        HapticEngine.shared.play(.click)
        client.activateFocusedElement()
    }
}
