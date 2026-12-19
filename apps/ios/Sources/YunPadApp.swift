import PadClientCore
import PadProtocol
import SwiftUI
import UIKit

private let fnConflictHint = "微信和微信输入法都用长按 Fn 启动语音时可能冲突。建议在 Mac 微信设置中关闭 Fn 语音快捷键，微信输入法用 F6。"

@main
struct YunPadApp: App {
    #if DEBUG
    init() {
        if ProcessInfo.processInfo.arguments.contains("--motion-lan-only") {
            UserDefaults.standard.set(true, forKey: "yunpad.localNetworkOnly")
        }
    }
    #endif

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                ContentView()
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
    }
}

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var isInputFocused: Bool
    @State private var client = PadLANClient(clientName: UIDevice.current.name)
    @State private var draftController = PadDraftSubmissionController()
    @AppStorage("yunpad.pressReturnAfterPaste") private var pressReturnAfterPaste = false
    @AppStorage("yunpad.keepAwake") private var keepAwakeWhileConnected = true
    @State private var pendingTool: (tool: PadTouchpadTool, session: UUID)?
    @AppStorage("yunpad.airMouseSpeed") private var airMouseSpeed = 1.0
    @State private var airMouse = AirMouseController()
    @State private var volumeController = HardwareVolumeController()
    @AppStorage("yunpad.padHeightExpansion") private var heightExpansion = 0.0
    @AppStorage("yunpad.padWidthExpansion") private var widthExpansion = 0.0
    @GestureState private var resizeOffset: CGFloat = 0
    @State private var dockHeight: CGFloat = 0
    @State private var touchpadHandle = TouchpadHandle()
    @AppStorage("yunpad.codingGestures") private var codingGestures = false
    @AppStorage("yunpad.hardwareVolumeControl") private var hardwareVolumeControl = false
    @State private var showImageRelay = false
    @State private var showMore = false
    @State private var showScreenCapture = false
    @State private var showLiveView = false
    @State private var showSettings = false
    @State private var showReturnChoices = false
    @State private var returnSession: UUID?
    @State private var returnApp: String?
    @State private var activeSecondaryButtonID: String?
    @State private var secondarySession: UUID?
    @State private var secondaryApp: String?
    @AppStorage("yunpad.phoneMicrophone") private var phoneDictation = false
    @AppStorage("yunpad.queueShortcut") private var queueShortcut = PadQueueShortcut.enter
    @AppStorage("yunpad.primaryReturn") private var primaryReturn = PadQueueShortcut.enter
    @AppStorage("yunpad.codexReturn") private var codexReturn = PadQueueShortcut.enter
    @AppStorage("yunpad.overrideCodexReturn") private var overrideCodexReturn = false
    @State private var layouts = PadLayouts.load(defaultName: "默认")
    @AppStorage("yunpad.shortcuts") private var shortcutData = Data()
    @State private var showVoiceChoices = false
    @State private var showConnectionStatus = false
    @State private var connectionPulse = false
    @State private var connectionPulseTask: Task<Void, Never>?
    @State private var volumeToast: PadMediaKey?
    @State private var volumeToastTask: Task<Void, Never>?
    private static let initialShortcuts = [PadShortcut(id: UUID(uuidString: "D9748F7E-96C0-4F38-92FF-C907258A92EB")!, title: "Skydive", key: .d, modifiers: .command)]
    @State private var shortcuts = Self.initialShortcuts
    @State private var appIcon: UIImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var appProfile: PadAppProfile {
        PadAppProfile.resolve(
            frontmostAppName: client.hostFrontmostApp,
            bundleIdentifier: client.hostFrontmostBundleID
        )
    }

    private var currentReturn: PadQueueShortcut {
        isCodex && overrideCodexReturn ? codexReturn : primaryReturn
    }
    private var isCodex: Bool { appProfile.kind == .codex }
    @State private var padMode = PadTouchpadMode.pointer
    @State private var isCaretSelecting = false
    @State private var authenticationError: String?
    @State private var authenticatingKey = false
    @AppStorage("yunpad.requireBiometricForSensitiveKeys") private var requireBiometricForSensitiveKeys = false
    @AppStorage("yunpad.localNetworkOnly") private var localNetworkOnly = false
    @AppStorage("yunpad.naturalScroll") private var naturalScroll = true
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.colorScheme) private var colorScheme

    private var isTerminal: Bool { appProfile.isTerminal }

    private var activeDeck: [PadDeckButton] {
        appProfile.deck + [PadDeckProfile.copy, PadDeckProfile.paste,
             PadDeckButton(id: "shift-return", title: "Shift + 回车", subtitle: "⇧↩",
                           systemImage: "return", command: PadQueueShortcut.shiftEnter.command)]
    }

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < 600
            let split = proxy.size.width >= 640 && !dynamicTypeSize.isAccessibilitySize
            let shallow = split && proxy.size.height < 380
            let defaultWidth = min(424, proxy.size.width * 0.49)
            let defaultHeight = min(dockHeight > 0 ? dockHeight : (compact ? 240 : 300),
                                    max(60, proxy.size.height - (compact ? 220 : 270)))
            let travel = max(0, split ? defaultWidth - 288 : defaultHeight - 64)
            let saved = split ? widthExpansion : heightExpansion
            let expansion = min(travel, max(0, saved * travel + resizeOffset))
            let layout = split ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: compact ? 8 : 16))
            layout {
                if !isInputFocused || proxy.size.height >= (split ? 170 : 290) {
                    VStack(spacing: 8) {
                        touchpad(
                            reserveGrip: !split && !isInputFocused && travel > 0,
                            reserveSideGrip: split && !isInputFocused && travel > 0
                        )
                            .frame(minHeight: padMode == .caret && !split && !isInputFocused ? 140 : 120, maxHeight: .infinity)
                            .overlay(alignment: split ? .trailing : .bottom) {
                                if !isInputFocused && travel > 0 {
                                    resizeGrip(split: split, travel: travel, expansion: expansion)
                                }
                            }
                        if shallow && !isInputFocused { shortcutStrip }
                    }
                } else {
                    Spacer(minLength: 0)
                }
                VStack(spacing: compact ? 8 : 14) {
                    if isInputFocused {
                        HStack {
                            returnAfterPasteToggle(showTitle: true)
                            Spacer()
                            Button {
                                isInputFocused = false
                            } label: {
                                Label("收起键盘", systemImage: "keyboard.chevron.compact.down")
                                    .font(.subheadline.weight(.medium))
                                    .frame(minHeight: 44)
                            }
                        }
                        .padding(.horizontal, 6)
                    }
                    inputRelayBar.glassGroup()
                    inlineNotice
                    if !isInputFocused {
                        if split && !shallow {
                            commandDock(compact: compact, shallow: false)
                        } else {
                            let tight = compact || dynamicTypeSize.isAccessibilitySize
                            ScrollView {
                                commandDock(compact: tight, shallow: shallow)
                                    .padding(.vertical, 4)
                                    .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: {
                                        dockHeight = $0
                                    }
                            }
                            .scrollBounceBehavior(.basedOnSize)
                            .scrollClipDisabled(false)
                            .frame(height: split ? min(dockHeight > 0 ? dockHeight : 160, max(48, proxy.size.height - 80))
                                                 : defaultHeight - expansion)
                        }
                    }
                }
                .frame(width: split ? defaultWidth - (isInputFocused ? 0 : expansion) : nil)
                .layoutPriority(1)
            }
            .onChange(of: split) { dismissKeyMenus() }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 16)
            .padding(.vertical, compact ? 6 : 12)
        }
        .symbolRenderingMode(.hierarchical)
        .background {
            Color(.systemGroupedBackground)
                .overlay {
                    RadialGradient(colors: [.accentColor.opacity(0.12), .clear],
                                   center: .topTrailing, startRadius: 0, endRadius: 440)
                }
                .ignoresSafeArea()
        }
        .background {
            HardwareVolumeBridgeView(controller: volumeController)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { showSettings = true } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("设置")
                    .accessibilityIdentifier("yunpad.settings")
            }
            ToolbarItem(placement: .principal) { connectionBar }
            ToolbarItem(placement: .topBarTrailing) { hostMenu }
        }
        .onChange(of: client.hostFrontmostBundleID) {
            showReturnChoices = false
            activeSecondaryButtonID = nil
        }
        .onChange(of: layouts) { _, value in value.save() }
        .sheet(isPresented: $showSettings) { settings }
        .sheet(isPresented: $showImageRelay) { ImageRelay(client: client) }
        .fullScreenCover(isPresented: $showScreenCapture) { ScreenCaptureStudio(client: client, showAirMouse: layouts.current.tools.visible.contains(PadTouchpadTool.airMouse.rawValue)) }
        .fullScreenCover(isPresented: $showLiveView) {
            LiveScreenView(client: client, naturalScroll: naturalScroll, phoneDictation: phoneDictation)
        }
        .sheet(isPresented: $showMore, onDismiss: {
            defer { pendingTool = nil }
            if let pendingTool, pendingTool.session == client.activeSessionID {
                presentTool(pendingTool.tool)
            }
        }) {
            moreFunctions
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: approvalBinding) { request in
            ApprovalSheet(client: client, request: request)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .onChange(of: shortcutData, initial: true) { _, data in
            shortcuts = data.isEmpty ? Self.initialShortcuts : (try? JSONDecoder().decode([PadShortcut].self, from: data)) ?? []
        }
        .onChange(of: client.hostAppIcon, initial: true) { _, data in
            appIcon = data.flatMap { UIImage(data: $0) }
        }
        .onChange(of: client.pendingApprovalRequest) { _, request in
            if request != nil {
                dismissKeyMenus()
                showMore = false
                showImageRelay = false
                showScreenCapture = false
                showLiveView = false
                showSettings = false
                airMouse.stop()
                isInputFocused = false
            }
        }
        .task {
            HapticEngine.shared.prepare()
            #if DEBUG
            if let previewApp = ProcessInfo.processInfo.environment["YUNPAD_PREVIEW_APP"],
               !previewApp.isEmpty {
                let env = ProcessInfo.processInfo.environment
                if let dictation = env["YUNPAD_PREVIEW_PHONE_DICTATION"] {
                    phoneDictation = dictation == "1"
                }
                let iconData = env["YUNPAD_PREVIEW_ICON_BASE64"].flatMap { Data(base64Encoded: $0) }
                client.applyPreviewState(
                    hostName: env["YUNPAD_PREVIEW_HOST"] ?? "MacBook Pro",
                    appName: previewApp,
                    bundleIdentifier: env["YUNPAD_PREVIEW_BUNDLE_ID"],
                    iconPNG: iconData
                )
                updateIdleTimer()
                if let popover = env["YUNPAD_PREVIEW_POPOVER"], !popover.isEmpty {
                    try? await Task.sleep(for: .milliseconds(450))
                    if popover == "return" {
                        openReturnChoices()
                    } else if popover == "copy" {
                        secondarySession = client.activeSessionID
                        secondaryApp = client.hostFrontmostBundleID
                        activeSecondaryButtonID = "copy"
                    }
                }
                return
            }
            #endif
            client.handleScenePhaseActive()
            updateIdleTimer()
            syncHardwareVolumeMonitoring()
        }
        .microphoneAlert(client, enabled: !showLiveView)
        .onChange(of: client.phoneMicrophoneActive) { _, active in
            if !active { volumeController.stop(); syncHardwareVolumeMonitoring() }
        }
        .onChange(of: phoneDictation) { _, _ in
            client.stopPhoneMicrophone()
            syncHardwareVolumeMonitoring()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background { client.stopPhoneMicrophone() }
            if newPhase != .active {
                airMouse.stop()
                dismissKeyMenus()
            }
            switch newPhase {
            case .active:
                HapticEngine.shared.prepare()
                client.handleScenePhaseActive()
                updateIdleTimer()
            case .inactive, .background:
                UIApplication.shared.isIdleTimerDisabled = false
            @unknown default:
                UIApplication.shared.isIdleTimerDisabled = false
            }
            syncHardwareVolumeMonitoring()
        }
        .onDisappear {
            touchpadHandle.reset()
            airMouse.stop()
            volumeController.stop()
            clearVolumeToast()
            connectionPulseTask?.cancel()
            connectionPulseTask = nil
        }
        .onChange(of: client.connectionState) { oldState, _ in
            let wasConnected = if case .connected = oldState { true } else { false }
            if client.isConnected {
                showConnectionStatus = false
                if !wasConnected {
                    playConnectedUnlockEffect()
                }
            } else {
                connectionPulseTask?.cancel()
                connectionPulseTask = nil
                connectionPulse = false
                airMouse.stop()
                clearVolumeToast()
            }
            draftController.cancelIfSessionChanged(activeSessionID: client.activeSessionID)
            updateIdleTimer()
            syncHardwareVolumeMonitoring()
        }
        .onChange(of: client.activeSessionID) { _, newSessionID in
            dismissKeyMenus()
            authenticationError = nil
            isCaretSelecting = false
            airMouse.cancelIfSessionChanged(activeSessionID: newSessionID)
            draftController.cancelIfSessionChanged(activeSessionID: newSessionID)
            clearVolumeToast()
            syncHardwareVolumeMonitoring()
        }
        .onChange(of: client.supportsMediaKeys) { _, _ in
            syncHardwareVolumeMonitoring()
        }
        .onChange(of: client.pendingApprovalRequest) { _, _ in
            syncHardwareVolumeMonitoring()
        }
        .onChange(of: isInputFocused) { _, _ in
            syncHardwareVolumeMonitoring()
        }
        .onChange(of: showScreenCapture) { _, _ in
            if showScreenCapture {
                airMouse.stop()
                dismissKeyMenus()
                isInputFocused = false
            }
            syncHardwareVolumeMonitoring()
        }
        .onChange(of: showLiveView) { _, _ in
            if showLiveView {
                airMouse.stop()
                dismissKeyMenus()
                isInputFocused = false
            }
            syncHardwareVolumeMonitoring()
        }
        .onChange(of: hardwareVolumeControl) { _, _ in
            syncHardwareVolumeMonitoring()
        }
        .onChange(of: localNetworkOnly) { _, _ in
            touchpadHandle.reset()
            client.reloadNetworkPreference()
        }
        .onChange(of: keepAwakeWhileConnected) { _, _ in
            updateIdleTimer()
        }
        .onChange(of: pressReturnAfterPaste) { _, _ in
            HapticEngine.shared.play(.caretTick)
        }
    }

    private var approvalBinding: Binding<PadPendingApprovalRequest?> {
        let presented = client.pendingApprovalRequest
        return Binding(get: { client.pendingApprovalRequest }, set: { value in
            // A swipe dismisses only the request that was actually presented.
            if value == nil, let presented, client.pendingApprovalRequest == presented {
                client.respondToApproval(requestID: presented.id, approved: false, authenticatedWithBiometrics: false)
            }
        })
    }

    @ViewBuilder private var inlineNotice: some View {
        let error = authenticationError ?? draftController.errorMessage
        if let message = error ?? draftController.warningMessage {
            HStack(spacing: 6) {
                Image(systemName: error == nil ? "info.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(error == nil ? Color.accentColor : .orange)
                Text(message).foregroundStyle(.primary)
            }
            .font(.caption)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var sideGripWidth: CGFloat { 32 }

    private func touchpad(reserveGrip: Bool, reserveSideGrip: Bool) -> some View {
        let session = client.isConnected && scenePhase == .active && client.pendingApprovalRequest == nil
            ? client.activeSessionID : nil
        let dark = colorScheme == .dark
        return TouchpadSurface(
            mode: padMode,
            isCaretSelecting: isCaretSelecting,
            naturalScroll: naturalScroll,
            sessionID: session,
            handle: touchpadHandle,
            codingGestures: codingGestures,
            showsHint: client.isConnected,
            scrollInset: reserveSideGrip ? sideGripWidth : 0,
            onShortcut: { id in
                guard let session, client.activeSessionID == session,
                      let button = PadDeckProfile.vibeCodingDefault.first(where: { $0.id == id }) else { return }
                perform(button)
            },
            dismissKeyboard: { isInputFocused = false }
        ) { [weak client = client] command in
            guard let session, let client, client.activeSessionID == session, client.isConnected else { return }
            client.send(command)
        }
        .shadow(color: .black.opacity(dark ? 0.24 : 0.07), radius: 14, y: 6)
        .overlay {
            let rim = RoundedRectangle(cornerRadius: 28, style: .continuous)
            rim.fill(
                LinearGradient(
                    colors: [
                        connectionPulse ? Color.accentColor.opacity(0.11) : .white.opacity(dark ? 0.055 : 0),
                        .clear,
                        .accentColor.opacity(connectionPulse ? 0.11 : 0.045),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay(
                rim.strokeBorder(
                    connectionPulse ? Color.accentColor.opacity(0.62) : .white.opacity(dark ? 0.12 : 0.7),
                    lineWidth: connectionPulse ? 1.4 : 0.7
                )
            )
            .animation(reduceMotion ? nil : .easeOut(duration: connectionPulse ? 0.18 : 0.42), value: connectionPulse)
            .allowsHitTesting(false)
        }
        .overlay {
            if client.isConnected {
                VStack {
                    HStack {
                        ViewThatFits(in: .horizontal) {
                            modeSwitcher(showLabels: true)
                            modeSwitcher(showLabels: false)
                        }
                        Spacer(minLength: 4)
                        HStack(spacing: 6) {
                            ForEach(layouts.current.tools.visible, id: \.self) { id in
                                if let tool = PadTouchpadTool(rawValue: id) {
                                    if tool == .airMouse {
                                        if padMode == .pointer, let session = client.activeSessionID {
                                            AirMouseHoldControl(controller: airMouse, client: client, sessionID: session)
                                                .accessibilityIdentifier("yunpad.airMouseToggle")
                                        }
                                    } else {
                                        Button { presentTool(tool) } label: {
                                            Image(systemName: tool.symbol)
                                                .font(.system(size: 18, weight: .medium))
                                                .frame(width: 44, height: 44)
                                                .capsuleSurface()
                                        }
                                        .buttonStyle(PadPressStyle())
                                        .disabled(client.pendingApprovalRequest != nil)
                                        .accessibilityLabel(tool == .liveView ? "随身看屏" : "截取 Mac 区域画面")
                                        .accessibilityIdentifier("yunpad.\(id)")
                                    }
                                }
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    HStack {
                        if padMode == .caret { caretTools }
                        Spacer(minLength: 4)
                        zoomTools
                    }
                    .padding(.bottom, reserveGrip && padMode == .caret ? 20 : 0)
                }
                .font(.subheadline.weight(.medium))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .buttonStyle(.plain)
                .glassGroup()
                .padding(12)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .overlay {
            if !client.isConnected {
                TouchpadConnectionStage(
                    client: client,
                    reserveGrip: reserveGrip,
                    onConnectHost: { host in
                        touchpadHandle.reset()
                        client.connect(to: host)
                    },
                    onRetry: { client.retryDiscovery() },
                    onDisconnect: {
                        touchpadHandle.reset()
                        client.disconnect()
                    }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .overlay(alignment: .top) {
            if let volumeToast {
                HStack(spacing: 6) {
                    Image(systemName: volumeToastSymbol(for: volumeToast))
                    Text(volumeToastTitle(for: volumeToast))
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .capsuleSurface()
                .padding(.top, 62)
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
                .accessibilityHidden(true)
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.28), value: client.isConnected)
        .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: client.connectionState)
        .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: client.discoveredHosts.map(\.id))
    }

    private func resizeGrip(split: Bool, travel: CGFloat, expansion: CGFloat) -> some View {
        let preference = split ? $widthExpansion : $heightExpansion
        let fraction = expansion / travel
        func save(_ value: Double) {
            preference.wrappedValue = min(1, max(0, value))
            HapticEngine.shared.play(.caretTick)
        }
        return Capsule()
            .fill(resizeOffset == 0 ? Color.secondary.opacity(0.48) : Color.accentColor)
            .frame(width: split ? 5 : 48, height: split ? 48 : 5)
            .frame(width: split ? sideGripWidth : 84, height: split ? 84 : 32)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                .updating($resizeOffset) { value, offset, _ in
                    offset = split ? value.translation.width : value.translation.height
                }
                .onEnded { value in
                    let distance = split ? value.translation.width : value.translation.height
                    save(preference.wrappedValue + distance / travel)
                })
            .onTapGesture(count: 2) {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) { save(0) }
            }
            .accessibilityElement()
            .accessibilityLabel(split ? "调整触控板宽度" : "调整触控板高度")
            .accessibilityIdentifier("yunpad.resize")
            .accessibilityValue(fraction == 0 ? "默认" : "已放大至可调范围的\(Int((fraction * 100).rounded()))%")
            .accessibilityAdjustableAction { direction in
                save(fraction + (direction == .increment ? 0.1 : -0.1))
            }
            .accessibilityAction(named: "恢复默认大小") { save(0) }
    }

    private func modeSwitcher(showLabels: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(PadTouchpadMode.allCases, id: \.self) { mode in
                Button {
                    HapticEngine.shared.play(.click)
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { padMode = mode }
                } label: {
                    HStack(spacing: 5) {
                        Group {
                            if mode == .pointer {
                                Image(systemName: "cursorarrow")
                                    .font(.system(size: 15, weight: .semibold))
                            } else {
                                Image(uiImage: PadTouchpadMode.insertionCursor)
                            }
                        }
                        .accessibilityHidden(true)
                        if showLabels { Text(mode == .pointer ? "指针" : "光标") }
                    }
                    .foregroundStyle(padMode == mode ? Color.accentColor : Color.secondary)
                    .frame(width: showLabels ? 74 : 44, height: 44)
                    .background {
                        if padMode == mode {
                            Capsule().fill(Color.accentColor.opacity(0.18)).padding(3)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(mode == .pointer ? "指针" : "光标")
                .accessibilityIdentifier(mode == .pointer ? "yunpad.mode.pointer" : "yunpad.mode.caret")
                .accessibilityAddTraits(padMode == mode ? .isSelected : [])
            }
        }
        .capsuleSurface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("yunpad.padModeToggle")
    }

    private var caretTools: some View {
        HStack(spacing: 6) {
            Button {
                isCaretSelecting.toggle()
                HapticEngine.shared.play(.caretTick)
            } label: {
                Text("选中")
                    .frame(width: 52, height: 44)
                    .background(Color.accentColor.opacity(isCaretSelecting ? 0.24 : 0), in: Capsule())
                    .contentShape(Capsule())
            }
            .capsuleSurface()
            .accessibilityAddTraits(isCaretSelecting ? .isSelected : [])
            .accessibilityIdentifier("yunpad.caretSelectToggle")

            ForEach([true, false], id: \.self) { start in
                Button {
                    let key: PadKeyCode = isTerminal ? (start ? .a : .e) : (start ? .leftArrow : .rightArrow)
                    let modifiers: PadModifierFlags = isTerminal ? [.control] : [.command]
                    client.send(.keyTap(keyCode: key, modifiers: modifiers, emitModifierFlagsChanged: true))
                    HapticEngine.shared.play(.caretTick)
                } label: {
                    Text(start ? "行首" : "行尾")
                        .frame(width: 50, height: 44)
                        .contentShape(Capsule())
                }
                .capsuleSurface()
            }
        }
    }

    private var zoomTools: some View {
        HStack(spacing: 0) {
            ForEach(["zoom-out", "zoom-in"], id: \.self) { id in
                if let button = activeDeck.first(where: { $0.id == id }) {
                    Button { perform(button) } label: {
                        Image(systemName: id == "zoom-in" ? "plus" : "minus")
                            .frame(width: 46, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(button.title)
                    .accessibilityIdentifier("yunpad.deck.\(id)")
                }
            }
        }
        .overlay { Rectangle().fill(.separator).frame(width: 0.5, height: 18).allowsHitTesting(false) }
        .capsuleSurface()
    }

    private var connectionBar: some View {
        let hasIssue = !client.isConnected && (client.connectionIssue != nil || client.discoveryIssue != nil)
        let canInspectStatus = !client.isConnected || client.discoveryIssue != nil
        return Button {
            showConnectionStatus = true
        } label: {
            HStack(spacing: 10) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                    .background(Circle().fill(statusColor.opacity(0.14)).padding(-3))

                VStack(alignment: .leading, spacing: 2) {
                    if connectedHostName == nil || client.hostFrontmostApp == nil {
                        Text(connectedHostName ?? statusTitle)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                    }
                    if let appName = client.hostFrontmostApp {
                        let modeHint = appProfile.statusHint.map { " · \($0)" } ?? ""
                        HStack(spacing: 4) {
                            if let icon = appIcon {
                                Image(uiImage: icon).renderingMode(.original).resizable()
                                    .frame(width: 18, height: 18).accessibilityHidden(true)
                            } else {
                                Image(systemName: "app.dashed").accessibilityHidden(true)
                            }
                            Text("\(appName)\(modeHint)")
                        }
                            .lineLimit(1)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: Capsule())
                            .font(.subheadline.weight(.medium))
                    } else if case .awaitingApproval = client.connectionState {
                        Text("设备码：\(client.deviceShortCode)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }

                if hasIssue {
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canInspectStatus)
        .minimumScaleFactor(0.8)
        .popover(
            isPresented: $showConnectionStatus,
            attachmentAnchor: .rect(.bounds),
            arrowEdge: .top
        ) {
            ConnectionStatusPopover(
                client: client,
                onRetry: { client.retryDiscovery() },
                onConnectHost: { host in
                    touchpadHandle.reset()
                    client.connect(to: host)
                },
                onDismiss: { showConnectionStatus = false }
            )
            .presentationCompactAdaptation(.popover)
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(hasIssue ? "轻点查看详情并重试" : "")
        .accessibilityIdentifier("yunpad.status")
    }

    private var connectedHostName: String? {
        if case let .connected(name) = client.connectionState { return name }
        return nil
    }

    private var hostMenu: some View {
        Menu {
            if let connectedHostName, !client.discoveredHosts.contains(where: { $0.name == connectedHostName }) {
                Label(connectedHostName, systemImage: "checkmark")
            }
            if client.discoveredHosts.isEmpty && connectedHostName == nil {
                Text(client.discoveryIssue?.title ?? "局域网暂未发现云板 Mac")
            } else {
                ForEach(client.discoveredHosts) { host in
                    if host.name == connectedHostName {
                        Label(host.name, systemImage: "checkmark")
                    } else {
                        Button {
                            touchpadHandle.reset()
                            client.connect(to: host)
                        } label: {
                            Label(host.name, systemImage: hostSymbol(host.name))
                        }
                    }
                }
            }
            Divider()
            Button("重新搜索 Mac") {
                client.retryDiscovery()
            }
            if client.lastConnectedHostName != nil {
                Button("清除记住的主机") {
                    client.clearRememberedHost()
                }
            }
            if client.activeSessionID != nil {
                Divider()
                Button("断开连接", role: .destructive) {
                    touchpadHandle.reset()
                    client.disconnect()
                }
            }
        } label: {
            Label(connectedHostName ?? "连接 Mac", systemImage: hostSymbol(connectedHostName ?? ""))
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityIdentifier("yunpad.hostMenu")
    }

    private func presentTool(_ tool: PadTouchpadTool) {
        guard client.isConnected, client.pendingApprovalRequest == nil, scenePhase == .active else { return }
        HapticEngine.shared.play(.click)
        airMouse.stop()
        isInputFocused = false
        switch tool {
        case .liveView: showLiveView = true
        case .capture: showScreenCapture = true
        case .airMouse: break
        }
    }

    private func playConnectedUnlockEffect() {
        HapticEngine.shared.play(.connectedUnlock)
        guard !reduceMotion else { return }
        connectionPulseTask?.cancel()
        connectionPulse = true
        connectionPulseTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(550))
            guard !Task.isCancelled else { return }
            connectionPulse = false
            connectionPulseTask = nil
        }
    }

    private func returnAfterPasteToggle(showTitle: Bool) -> some View {
        Toggle(isOn: $pressReturnAfterPaste) {
            HStack(spacing: 5) {
                Image(systemName: pressReturnAfterPaste ? "return" : "doc.on.clipboard")
                    .contentTransition(.symbolEffect(.replace))
                if showTitle {
                    Text(pressReturnAfterPaste ? "粘贴并回车" : "仅粘贴")
                }
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, showTitle ? 6 : 0)
            .frame(minWidth: 44, minHeight: 44)
        }
        .toggleStyle(.button)
        .controlSize(.mini)
        .padButtonStyle(prominent: pressReturnAfterPaste)
        .buttonBorderShape(.capsule)
        .tint(.accentColor)
        .accessibilityLabel("粘贴后自动回车")
        .accessibilityValue(pressReturnAfterPaste ? "已开启" : "已关闭")
        .accessibilityIdentifier("yunpad.automaticReturn")
    }

    private var inputRelayBar: some View {
        let hasDraft = !draftController.draftText.isEmpty
        return HStack(spacing: 8) {
            Button {
                isInputFocused = false
                showImageRelay = true
            } label: {
                Image(systemName: "photo.badge.plus")
                    .foregroundStyle(Color.accentColor)
                    .font(.system(size: 20, weight: .medium))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .controlSize(.mini)
            .padButtonStyle()
            .buttonBorderShape(.circle)
            .accessibilityLabel("粘贴图片到 Mac")
            .accessibilityHint("从相册或手机剪贴板选择图片")
            .accessibilityIdentifier("yunpad.image")
            .disabled(draftController.isSending)

            HStack(spacing: 0) {
                TextField("向 Mac 输入文字", text: $draftController.draftText,
                          prompt: Text("输入文字").foregroundColor(.secondary),
                          axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.plain)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { isInputFocused = true }
                    .focused($isInputFocused)
                    .accessibilityLabel("向 Mac 输入文字")
                    .accessibilityIdentifier("yunpad.inputField")
                if hasDraft && !draftController.isSending {
                    Button { draftController.clearDraft() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("清空输入")
                } else if !isInputFocused && !hasDraft {
                    Image(systemName: "keyboard")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .onTapGesture { isInputFocused = true }
                        .accessibilityHidden(true)
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, hasDraft ? 0 : (isInputFocused ? 16 : 4))
            .frame(minHeight: 48)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 22))

            if hasDraft || draftController.isSending {
                if !isInputFocused { returnAfterPasteToggle(showTitle: false) }
                Button(action: sendDraftText) {
                    Group {
                        if draftController.isSending {
                            ProgressView()
                        } else {
                            Image(systemName: pressReturnAfterPaste ? "paperplane.fill" : "doc.on.clipboard")
                                .font(.callout.weight(.semibold))
                                .contentTransition(.symbolEffect(.replace))
                        }
                    }
                    .frame(minWidth: 44, minHeight: 44)
                }
                .controlSize(.mini)
                .padButtonStyle(prominent: true)
                .buttonBorderShape(.circle)
                .tint(pressReturnAfterPaste ? Color.accentColor : .teal)
                .accessibilityLabel(pressReturnAfterPaste ? "粘贴到 Mac 并回车" : "仅粘贴到 Mac")
                .disabled(!canSendDraft)
                .accessibilityIdentifier("yunpad.sendButton")
            }
        }
    }

    private var canSendDraft: Bool {
        !draftController.isSending && client.isConnected && draftController.hasSendableDraft
    }

    private func commandDock(compact: Bool, shallow: Bool) -> some View {
        VStack(spacing: compact ? 8 : 12) {
            if !shallow { shortcutStrip }
            deckRow(["voice-f6", "return"], height: shallow ? 44 : (compact ? 58 : 74), hero: true)
            deckRow([isTerminal ? "interrupt" : "escape", "tab", "shift-tab", "backspace"],
                    height: shallow ? 46 : (compact ? 56 : 72))
            deckRow([isTerminal ? "clear-line" : "undo-voice", "copy", "select-all", "more"], height: shallow ? 46 : (compact ? 48 : 64))
        }
        .glassGroup()
    }

    private func deckRow(_ ids: [String], height: CGFloat, hero: Bool = false) -> some View {
        let accessible = dynamicTypeSize.isAccessibilitySize
        let columns = accessible ? (hero ? 1 : 2) : ids.count
        let deck = activeDeck
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
            ForEach(ids, id: \.self) { id in
                if id == "more" {
                    Button { showMore = true } label: {
                        VStack(spacing: 3) {
                            Image(systemName: "ellipsis").font(.subheadline.weight(.bold)).frame(height: 18)
                            Text("更多功能").font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: height)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PadPressStyle())
                    .keySurface()
                    .accessibilityLabel("更多功能")
                    .accessibilityIdentifier("yunpad.deck.more")
                } else if let button = deck.first(where: { $0.id == id }) {
                    deckButtonView(button, height: height, hero: hero)
                }
            }
        }
    }

    private var shortcutStrip: some View {
        let chips = PadStripItem.catalog(profile: appProfile, shortcuts: shortcuts, bundle: client.hostFrontmostBundleID)
        let visible = layouts.current.strip.resolved(available: chips.filter(\.active).map(\.id)).visible
        return HStack(spacing: 6) {
            LayoutMenu(layouts: $layouts, chips: chips)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(visible, id: \.self) { id in
                        if let item = chips.first(where: { $0.id == id }) {
                            shortcutChip(item.key, custom: item.sensitive)
                                .accessibilityIdentifier("yunpad.strip.\(id)")
                        }
                    }
                }
            }
            .id(layouts.selected)
        }
    }

    private func shortcutChip(_ item: PadShortcut, custom: Bool) -> some View {
        Button {
            guard let command = item.command(extendedKeys: client.supportsExtendedKeys) else {
                authenticationError = "请更新 Mac 端云板以使用此快捷键。"
                return
            }
            perform(PadDeckButton(id: "shortcut", title: item.title, subtitle: item.legend,
                                  systemImage: "command", command: command,
                                  style: custom ? .destructive : .standard))
        } label: {
            VStack(spacing: 1) {
                Text(item.title).font(.caption.weight(.medium))
                Text(item.legend).font(.caption2).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .frame(minWidth: 68, maxWidth: 144, minHeight: 44)
            .padding(.horizontal, 6)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(PadPressStyle())
        .disabled(!client.isConnected)
    }

    private func heroTitle(_ button: PadDeckButton) -> String {
        if button.id == "voice-f6" {
            if client.phoneMicrophoneActive { return client.phoneMicrophoneRecording ? "停止录音" : "取消连接" }
            if phoneDictation { return "手机麦克风" }
            return client.voiceInputActive ? "听写中" : "微信输入法"
        }
        return currentReturn.displayName
    }

    private func deckButtonView(_ button: PadDeckButton, height: CGFloat, hero: Bool) -> some View {
        let listening = button.id == "voice-f6" && (client.voiceInputActive || client.phoneMicrophoneRecording)
        let label = Group {
            if hero {
                HStack(spacing: 7) {
                    Image(systemName: button.id == "voice-f6" ? (phoneDictation ? "iphone" : listening ? "waveform" : "mic.fill") : (currentReturn == .tab ? "arrow.right.to.line" : "return"))
                        .font(.title3.weight(.semibold))
                        .contentTransition(.symbolEffect(.replace))
                    Text(heroTitle(button)).font(.headline)
                        .contentTransition(.opacity)
                    Image(systemName: "chevron.down").font(.caption2.bold()).opacity(0.8)
                }
            } else {
                VStack(spacing: 3) {
                    if ["tab", "shift-tab"].contains(button.id) {
                        Text(keyLegend(button)).font(.subheadline.weight(.semibold))
                    } else {
                        Image(systemName: button.id == "select-all" ? "selection.pin.in.out" : button.systemImage)
                            .font(.system(size: 17, weight: .medium))
                            .frame(height: 20)
                    }
                    Text(keyCaption(button))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(button.style == .destructive ? deckTint(for: button) ?? .primary : .primary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, minHeight: height)
        .contentShape(Rectangle())

        let secondary = hero || button.repeatable ? [] : PadDeckProfile.secondaryActions(for: button.id)
        return Group {
            if button.repeatable {
                RepeatableDeckButton(
                    label: label,
                    sessionID: client.activeSessionID,
                    sceneIsActive: scenePhase == .active
                ) { originatingSessionID in
                    guard let originatingSessionID, client.activeSessionID == originatingSessionID,
                          client.isConnected else { return }
                    if client.send(button.command) { HapticEngine.shared.play(hapticPattern(for: button.style)) }
                }
            } else if hero {
                let voice = button.id == "voice-f6"
                let open = {
                    if voice {
                        HapticEngine.shared.play(.caretTick)
                        showVoiceChoices = true
                    } else {
                        openReturnChoices()
                    }
                }
                label
                    .foregroundStyle(.white)
                    .padding(.vertical, 5)
                    .background((voice ? (listening ? Color.red : phoneDictation ? Color.teal : Color.green) : Color.accentColor).gradient,
                                in: RoundedRectangle(cornerRadius: 18))
                    .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: heroTitle(button))
                    .contentShape(Rectangle())
                    .gesture(
                        LongPressGesture(minimumDuration: 0.42)
                            .exclusively(before: TapGesture())
                            .onEnded { action in
                                switch action {
                                case .first: open()
                                case .second: performHero(button)
                                }
                            }
                    )
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { performHero(button) }
                    .accessibilityAction(named: voice ? "切换语音方式" : "选择快捷键") { open() }
                    .accessibilityHint(voice ? "长按切换语音方式" : "长按选择快捷键")
                    .popover(isPresented: voice ? $showVoiceChoices : $showReturnChoices,
                             attachmentAnchor: .rect(.bounds), arrowEdge: verticalSizeClass == .compact ? .trailing : .bottom) {
                        keyMenu(voice: voice)
                            .presentationCompactAdaptation(.popover)
                    }
            } else if !secondary.isEmpty {
                let openSecondary = {
                    secondarySession = client.activeSessionID
                    secondaryApp = client.hostFrontmostBundleID
                    HapticEngine.shared.play(.caretTick)
                    activeSecondaryButtonID = button.id
                }
                let isPresented = Binding(
                    get: { activeSecondaryButtonID == button.id },
                    set: { shown in
                        if shown {
                            activeSecondaryButtonID = button.id
                        } else if activeSecondaryButtonID == button.id {
                            activeSecondaryButtonID = nil
                        }
                    }
                )
                label
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.tertiary)
                            .padding(7)
                            .accessibilityHidden(true)
                    }
                    .keySurface()
                    .contentShape(Rectangle())
                    .gesture(
                        LongPressGesture(minimumDuration: 0.42)
                            .exclusively(before: TapGesture())
                            .onEnded { action in
                                guard client.isConnected, client.pendingApprovalRequest == nil else { return }
                                switch action {
                                case .first: openSecondary()
                                case .second: perform(button)
                                }
                            }
                    )
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { perform(button) }
                    .accessibilityAction(named: "更多快捷操作") {
                        guard client.isConnected, client.pendingApprovalRequest == nil else { return }
                        openSecondary()
                    }
                    .accessibilityHint("长按显示\(secondary.map(\.title).joined(separator: "、"))")
                    .popover(isPresented: isPresented,
                             attachmentAnchor: .rect(.bounds),
                             arrowEdge: verticalSizeClass == .compact ? .trailing : .bottom) {
                        secondaryActionMenu(for: button, actions: secondary)
                            .presentationCompactAdaptation(.popover)
                    }
            } else {
                Button { perform(button) } label: { label }
                    .buttonStyle(PadPressStyle())
                    .keySurface()
            }
        }
        .accessibilityLabel(hero ? heroTitle(button) : "\(button.title)，\(button.subtitle)")
        .accessibilityIdentifier("yunpad.deck.\(button.id)")
    }

    private func dismissKeyMenus() {
        showVoiceChoices = false
        showReturnChoices = false
        activeSecondaryButtonID = nil
        showConnectionStatus = false
    }

    private func secondaryActionMenu(for parent: PadDeckButton, actions: [PadDeckButton]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("长按快捷操作")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            Divider()
            ForEach(actions) { action in
                let supported = PadDeckProfile.isSupported(action, extendedKeys: client.supportsExtendedKeys)
                Button {
                    activeSecondaryButtonID = nil
                    guard supported,
                          let secondarySession, secondarySession == client.activeSessionID,
                          client.isConnected, secondaryApp == client.hostFrontmostBundleID,
                          client.pendingApprovalRequest == nil else { return }
                    perform(action)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: action.systemImage)
                            .frame(width: 20)
                            .foregroundStyle(action.style == .destructive ? Color.orange : Color.accentColor)
                        Text(action.title)
                            .font(.subheadline.weight(.medium))
                        Spacer(minLength: 6)
                        Text(action.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 46)
                    .contentShape(Rectangle())
                }
                .disabled(!supported)
                .opacity(supported ? 1 : 0.45)
                .accessibilityLabel("\(action.title)，\(action.subtitle)")
                .accessibilityIdentifier("yunpad.deck.\(parent.id).secondary.\(action.id)")
            }
        }
        .buttonStyle(.plain)
        .frame(width: 224)
        .padding(8)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func keyMenu(voice: Bool) -> some View {
        ViewThatFits(in: .vertical) {
            keyMenuContents(voice: voice)
            ScrollView { keyMenuContents(voice: voice) }
                .frame(width: 280, height: 185)
        }
    }

    private var voiceSetupGuide: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label("微信输入法 · F6", systemImage: "keyboard")
                .font(.subheadline.weight(.semibold))
            Text("在 Mac 打开微信输入法设置 → 语音输入。将「启动语音输入」设为单按 F6，开启「快捷键全局生效」。")
            Text(fnConflictHint)
            Text("点入 Mac 输入框，轻点语音键，等听写提示出现再说，再点一次结束。")
                .foregroundStyle(.secondary)
            if phoneDictation {
                Text("需 macOS 14.2 以上。先为微信输入法开启「仅系统录音」并重启输入法。在 Mac 云板菜单点「配置 iPhone 麦克风」，再到微信输入法选择「云板 iPhone 麦克风」。")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.footnote)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func keyMenuContents(voice: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(voice ? "选择麦克风" : "选择快捷键")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            Divider()
            if voice {
                ForEach([false, true], id: \.self) { phone in
                    Button {
                        phoneDictation = phone
                        showVoiceChoices = false
                        HapticEngine.shared.play(.caretTick)
                    } label: {
                        HStack {
                            Label(phone ? "iPhone 麦克风" : "Mac 麦克风", systemImage: phone ? "iphone" : "mic")
                            Spacer()
                            if phone == phoneDictation { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 46)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel(phone ? "iPhone 麦克风" : "Mac 麦克风")
                    .accessibilityAddTraits(phone == phoneDictation ? .isSelected : [])
                }
                Divider()
                voiceSetupGuide.padding(12)
            } else {
                returnMenu
            }
        }
        .buttonStyle(.plain)
        .frame(width: 264)
        .padding(8)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func openReturnChoices() {
        returnSession = client.activeSessionID
        returnApp = client.hostFrontmostBundleID
        HapticEngine.shared.play(.caretTick)
        showReturnChoices = true
    }

    @ViewBuilder private var returnMenu: some View {
        let preference: PadQueueShortcut = returnApp == "com.openai.codex" ? queueShortcut : .enter
        ForEach(currentReturn.alternatives(pinned: preference), id: \.self) { shortcut in
            Button {
                showReturnChoices = false
                guard let returnSession, returnSession == client.activeSessionID, client.isConnected,
                      returnApp == client.hostFrontmostBundleID, client.pendingApprovalRequest == nil else { return }
                if client.send(shortcut.command) { HapticEngine.shared.play(.click) }
            } label: {
                HStack {
                    Text(shortcut.displayName)
                        .font(.subheadline.weight(.medium))
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 6)
                    if !dynamicTypeSize.isAccessibilitySize {
                        Text(shortcut.rawValue.replacingOccurrences(of: "↩", with: "⏎"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 46)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(shortcut.displayName)
        }
    }

    @ViewBuilder private var gestureSettings: some View {
        Section("触控板") {
            Button("恢复默认大小") {
                heightExpansion = 0
                widthExpansion = 0
            }
            .disabled(heightExpansion == 0 && widthExpansion == 0)
            Toggle("编程手势", isOn: $codingGestures)
            GestureGuide()
            if codingGestures {
                LabeledContent("按住一指，另一指点右侧", value: "Tab")
                LabeledContent("按住一指，另一指点左侧", value: "⇧ Tab")
                LabeledContent("三指按住 / 双拍", value: "回车 / 撤回")
                LabeledContent("四指轻点 / 按住", value: "语音 / 取消")
                LabeledContent("五指轻点", value: "退格")
            } else {
                Text("三指轻点为中键。开启编程手势后，三指改为回车和撤回，并启用补全、语音等手势。")
                    .foregroundStyle(.secondary)
            }
        }
        Section {
            NavigationLink {
                List {
                    ToolPlacementSection(tools: $layouts.current.tools)
                    Button("恢复默认工具") { layouts.current.tools = PadTouchpadTool.defaults }
                }
                .environment(\.editMode, .constant(.active))
                .navigationTitle("触控板工具")
            } label: {
                Label("触控板右上角", systemImage: "pin")
            }
            LabeledContent("飞鼠移动速度", value: airMouseSpeed.formatted(.percent.precision(.fractionLength(0))))
            Slider(value: $airMouseSpeed, in: 0.5...2, step: 0.1)
                .accessibilityLabel("飞鼠移动速度")
                .accessibilityValue(airMouseSpeed.formatted(.percent.precision(.fractionLength(0))))
        } footer: {
            Text("在「更多功能」里按住飞鼠，或固定到触控板后在指针模式下按住陀螺仪按钮，左右转动或上下倾斜手机来移动指针。松手即停，可重新调整握姿。")
        }
    }

    private func returnPicker(_ title: String, selection: Binding<PadQueueShortcut>, pin: Bool = false) -> some View {
        Picker(title, selection: selection) {
            ForEach(PadQueueShortcut.allCases, id: \.self) { key in
                Text(pin && key == .enter ? "不置顶" : key.displayName).tag(key)
            }
        }
    }

    private var inputSettings: some View {
        Form {
            Section {
                Picker("语音按钮", selection: $phoneDictation) {
                    Text("Mac 麦克风").tag(false)
                    Text("iPhone 麦克风").tag(true)
                }.pickerStyle(.segmented)
            } header: {
                Text("轻点语音")
            } footer: {
                voiceSetupGuide
            }
            Section {
                returnPicker("轻点回车", selection: $primaryReturn)
                Toggle("文字粘贴后自动回车", isOn: $pressReturnAfterPaste)
            } footer: {
                Text("手机键盘回车只换行，纸飞机传送草稿。自动回车与三指手势始终发送普通回车，不受面板按键设置影响。")
            }
            Section {
                Toggle("单独设置轻点回车", isOn: $overrideCodexReturn)
                if overrideCodexReturn { returnPicker("轻点回车", selection: $codexReturn) }
                returnPicker("长按菜单置顶", selection: $queueShortcut, pin: true)
            } header: {
                Text("Codex 桌面版")
            } footer: {
                Text("仅在 Codex 前台生效。按桌面版后续消息设置选择按键。任务空闲时会直接发送，云板无法确认排队。")
            }
        }.navigationTitle("语音、回车与文字")
    }

    private var settings: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        inputSettings
                    } label: { Label("语音、回车与文字", systemImage: "mic") }
                    NavigationLink {
                        ShortcutSettings(
                            shortcuts: shortcutBinding,
                            frontmostAppName: client.hostFrontmostApp,
                            frontmostBundleID: client.hostFrontmostBundleID
                        )
                    } label: { Label("自定义快捷键", systemImage: "command") }
                    NavigationLink {
                        Form {
                            Toggle("自然滚动方向", isOn: $naturalScroll)
                            gestureSettings
                        }.navigationTitle("触控与手势")
                    } label: { Label("触控与手势", systemImage: "hand.tap") }
                    NavigationLink {
                        Form {
                            LinkDiagnostics(client: client)
                            Toggle("连接时屏幕常亮", isOn: $keepAwakeWhileConnected)
                            Toggle("敏感按键身份确认", isOn: $requireBiometricForSensitiveKeys)
                            Toggle("仅用局域网", isOn: $localNetworkOnly)
                            Text("开启身份确认后，自定义快捷键也需验证。").font(.footnote)
                        }.navigationTitle("连接与安全")
                    } label: { Label("连接与安全", systemImage: "lock.shield") }
                }
                Section {
                    Toggle("使用手机音量键控制 Mac 音量", isOn: $hardwareVolumeControl)
                        .accessibilityIdentifier("yunpad.settings.hardwareVolume")
                } header: {
                    Text("音量")
                } footer: {
                    Text("开启后，在云板前台且已连接 Mac 时，按手机侧边音量键将调节 Mac 音量；切到后台、断开连接或输入文字时会自动恢复手机原音量。")
                }
                Section {
                    NavigationLink {
                        AboutYunPad()
                    } label: {
                        Label("关于与使用指南", systemImage: "info.circle")
                    }
                    .accessibilityIdentifier("yunpad.settings.about")
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { showSettings = false } }
        }
    }

    private var shortcutBinding: Binding<[PadShortcut]> {
        Binding(get: { shortcuts }, set: { items in
            if let data = try? JSONEncoder().encode(items) {
                shortcuts = items
                shortcutData = data
            }
        })
    }

    private var moreFunctions: some View {
        MoreActions(deck: activeDeck, terminal: isTerminal,
                    connected: client.isConnected && client.pendingApprovalRequest == nil,
                    extendedKeys: client.supportsExtendedKeys,
                    frontmostAppName: client.hostFrontmostApp,
                    frontmostBundleID: client.hostFrontmostBundleID,
                    saved: $layouts.current.more,
                    shortcuts: shortcutBinding,
                    tools: $layouts.current.tools,
                    client: client,
                    openTool: { tool in
                        guard client.isConnected, let session = client.activeSessionID else { return }
                        pendingTool = (tool, session)
                        showMore = false
                    }) { button in
            showMore = false
            perform(button)
        } volume: {
            volumeSection
        } gestures: {
            gestureSettings
        }
    }

    private var volumeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Mac 音量")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            HStack(spacing: 10) {
                Button {
                    sendMediaKey(.mute)
                } label: {
                    volumeButtonLabel(title: "静音", systemImage: "speaker.slash.fill", tint: .orange)
                }
                .buttonStyle(PadPressStyle())
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 19))
                .accessibilityLabel("静音")
                .accessibilityIdentifier("yunpad.volume.mute")

                RepeatableDeckButton(
                    label: volumeButtonLabel(title: "音量 -", systemImage: "speaker.wave.1.fill", tint: .blue),
                    sessionID: client.activeSessionID,
                    sceneIsActive: scenePhase == .active,
                    useCardSurface: true
                ) { originatingSessionID in
                    sendMediaKey(.volumeDown, expectedSessionID: originatingSessionID)
                }
                .accessibilityLabel("音量减小")
                .accessibilityIdentifier("yunpad.volume.down")

                RepeatableDeckButton(
                    label: volumeButtonLabel(title: "音量 +", systemImage: "speaker.wave.3.fill", tint: .blue),
                    sessionID: client.activeSessionID,
                    sceneIsActive: scenePhase == .active,
                    useCardSurface: true
                ) { originatingSessionID in
                    sendMediaKey(.volumeUp, expectedSessionID: originatingSessionID)
                }
                .accessibilityLabel("音量增大")
                .accessibilityIdentifier("yunpad.volume.up")
            }
            .disabled(!client.isConnected || client.pendingApprovalRequest != nil)
            .opacity(client.isConnected && client.pendingApprovalRequest == nil ? 1 : 0.5)

            Toggle("使用手机音量键控制", isOn: $hardwareVolumeControl)
                .padding(.horizontal, 16)
                .frame(minHeight: 50)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                .accessibilityIdentifier("yunpad.more.hardwareVolume")

            if client.isConnected && !client.supportsMediaKeys {
                Text("请更新 Mac 端云板以使用音量控制。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
    }

    private func keyLegend(_ button: PadDeckButton) -> String {
        switch button.id {
        case "tab": "⇥ Tab"
        case "shift-tab": "⇧⇥"
        default: button.title
        }
    }

    private func keyCaption(_ button: PadDeckButton) -> String {
        switch button.id {
        case "tab": "补全"
        case "shift-tab": "切模式"
        case "escape": "取消"
        case "clear-line": "清空行"
        case "undo-voice": "撤回"
        default: button.title
        }
    }

    private func performHero(_ button: PadDeckButton) {
        guard button.id == "return" else { return perform(button) }
        perform(PadDeckButton(id: button.id, title: currentReturn.displayName, subtitle: currentReturn.rawValue,
                              systemImage: button.systemImage, command: currentReturn.command, style: button.style))
    }

    private func perform(_ button: PadDeckButton) {
        if button.id == "voice-f6", phoneDictation || client.phoneMicrophoneActive {
            client.togglePhoneMicrophone()
            HapticEngine.shared.play(.voiceTrigger)
            return
        }

        guard client.isConnected, client.pendingApprovalRequest == nil, let session = client.activeSessionID, !authenticatingKey else { return }
        authenticationError = nil
        guard requireBiometricForSensitiveKeys, button.style == .destructive else {
            if client.send(button.command) { HapticEngine.shared.play(hapticPattern(for: button.style)) }
            return
        }
        let app = client.hostFrontmostBundleID
        let name = client.hostFrontmostApp
        authenticatingKey = true
        Task { @MainActor in
            defer { authenticatingKey = false }
            let result = await BiometricAuthService.authenticate(
                reason: "确认在 Mac 上执行「\(button.title)」",
                requireBiometric: false
            )
            guard client.activeSessionID == session, client.isConnected else { return }
            guard result.succeeded else {
                authenticationError = result.errorMessage
                return
            }
            guard app == client.hostFrontmostBundleID, name == client.hostFrontmostApp,
                  client.pendingApprovalRequest == nil else {
                authenticationError = "操作环境已变化，请重新确认按键。"
                return
            }
            if client.send(button.command) { HapticEngine.shared.play(.destructive) }
        }
    }

    private func hapticPattern(for style: PadDeckButtonStyle) -> HapticEngine.Pattern {
        switch style {
        case .accent: return .voiceTrigger
        case .primary: return .click
        case .destructive: return .destructive
        case .standard: return .keyTap
        }
    }

    private func deckTint(for button: PadDeckButton) -> Color? {
        switch button.style {
        case .accent: .green
        case .primary: .accentColor
        case .destructive: button.id == "interrupt" ? .red : .orange
        case .standard: nil
        }
    }

    private var statusColor: Color {
        switch client.connectionState {
        case .connected: return .green
        case .connecting: return .orange
        case .awaitingApproval: return .yellow
        case .failed: return .red
        case .disconnected: return client.discoveryIssue == nil ? .gray : .orange
        }
    }

    private var statusTitle: String {
        switch client.connectionState {
        case let .connected(hostName): return "已连接 \(hostName)"
        case let .connecting(hostName): return "正在连接 \(hostName)…"
        case let .awaitingApproval(hostName, _): return "等待 \(hostName) 确认…"
        case let .failed(message):
            return client.connectionIssue?.title
                ?? PadNetworkIssue.from(message: message, isDiscovery: false).title
        case .disconnected:
            if let issue = client.discoveryIssue {
                return issue.title
            }
            return client.discoveredHosts.isEmpty ? "正在搜索局域网 Mac…" : "发现 \(client.discoveredHosts.count) 台 Mac"
        }
    }

    private func volumeButtonLabel(title: String, systemImage: String, tint: Color) -> some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 82)
        .padding(.vertical, 4)
        .padding(.horizontal, 3)
        .contentShape(Rectangle())
    }

    private func volumeToastSymbol(for key: PadMediaKey) -> String {
        switch key {
        case .volumeUp: "speaker.wave.3.fill"
        case .volumeDown: "speaker.wave.1.fill"
        case .mute: "speaker.slash.fill"
        }
    }

    private func volumeToastTitle(for key: PadMediaKey) -> String {
        switch key {
        case .volumeUp: "Mac 音量 +"
        case .volumeDown: "Mac 音量 -"
        case .mute: "Mac 静音"
        }
    }

    private func showVolumeToast(for key: PadMediaKey) {
        volumeToastTask?.cancel()
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.18)) {
            volumeToast = key
        }
        volumeToastTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(900))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                volumeToast = nil
            }
        }
    }

    private func clearVolumeToast() {
        volumeToastTask?.cancel()
        volumeToastTask = nil
        volumeToast = nil
    }

    private func sendMediaKey(_ key: PadMediaKey, expectedSessionID: UUID? = nil) {
        guard client.isConnected,
              client.pendingApprovalRequest == nil,
              expectedSessionID == nil || client.activeSessionID == expectedSessionID else { return }
        guard client.supportsMediaKeys else {
            authenticationError = "请更新 Mac 端云板以控制音量。"
            return
        }
        authenticationError = nil
        if client.send(.mediaKey(key)) {
            HapticEngine.shared.play(key == .mute ? .click : .caretTick)
        }
    }

    private func syncHardwareVolumeMonitoring() {
        let shouldMonitor = hardwareVolumeControl
            && scenePhase == .active
            && client.isConnected
            && client.supportsMediaKeys
            && client.pendingApprovalRequest == nil
            && !isInputFocused
            && !showScreenCapture
            && !showLiveView
        volumeController.update(active: shouldMonitor, sessionID: client.activeSessionID) { [weak client = client] sessionID, key in
            guard let client,
                  client.activeSessionID == sessionID,
                  client.isConnected,
                  client.supportsMediaKeys else { return }
            if client.send(.mediaKey(key)) {
                HapticEngine.shared.play(.caretTick)
                showVolumeToast(for: key)
            }
        }
    }

    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = (scenePhase == .active) && keepAwakeWhileConnected && client.isConnected
    }

    private func sendDraftText() {
        guard let sessionID = client.activeSessionID, client.isConnected else { return }
        guard let submission = draftController.beginSubmission(sessionID: sessionID) else { return }
        client.sendPasteText(
            requestID: submission.requestID,
            sessionID: sessionID,
            text: submission.text,
            pressReturnAfter: pressReturnAfterPaste
        ) { ok, message in
            let handled = draftController.completeSubmission(
                requestID: submission.requestID,
                sessionID: sessionID,
                ok: ok,
                message: message
            )
            guard handled else { return }
            HapticEngine.shared.play(ok ? .click : .destructive)
        }
    }
}

@MainActor
private struct RepeatableDeckButton<Label: View>: View {
    let label: Label
    let sessionID: UUID?
    let sceneIsActive: Bool
    var useCardSurface: Bool = false
    let action: @MainActor (UUID?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var isTracking = false
    @State private var controller = PadRepeatablePressController()
    @State private var gestureActive = false
    @State private var isVisualPressed = false

    var body: some View {
        label
            .opacity(isVisualPressed ? 0.68 : 1)
            .modifier(RepeatableSurfaceModifier(useCardSurface: useCardSurface))
            .scaleEffect(isVisualPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: isVisualPressed)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if sceneIsActive { action(sessionID) } }
            .overlay {
                GeometryReader { proxy in
                    let bounds = CGRect(origin: .zero, size: proxy.size)
                    Color.clear
                        .contentShape(RoundedRectangle(cornerRadius: useCardSurface ? 19 : 16, style: .continuous))
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .updating($isTracking) { _, state, _ in
                                    state = true
                                }
                                .onChanged { value in
                                    let inside = bounds.contains(value.location)
                                    if !gestureActive {
                                        gestureActive = true
                                        controller.pressBegan(sessionID: sessionID, inBounds: inside && sceneIsActive, action: action)
                                    } else {
                                        controller.dragChanged(inBounds: inside && sceneIsActive)
                                    }
                                    isVisualPressed = controller.isPressed
                                }
                                .onEnded { value in
                                    let inside = bounds.contains(value.location)
                                    controller.pressEnded(inBounds: inside && sceneIsActive, action: action)
                                    gestureActive = false
                                    isVisualPressed = false
                                }
                        )
                }
            }
            .onChange(of: sessionID) { _, newSessionID in
                controller.cancelIfSessionChanged(activeSessionID: newSessionID)
                if !controller.isPressed {
                    isVisualPressed = false
                }
            }
            .onChange(of: sceneIsActive) { _, active in
                if !active {
                    controller.cancel()
                    isVisualPressed = false
                }
            }
            .onChange(of: isTracking) { _, tracking in
                if !tracking {
                    if controller.isPressed {
                        controller.cancel()
                    }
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

private struct RepeatableSurfaceModifier: ViewModifier {
    let useCardSurface: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if useCardSurface {
            content.background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 19))
        } else {
            content.keySurface()
        }
    }
}

private struct ApprovalSheet: View {
    let client: PadLANClient
    let request: PadPendingApprovalRequest
    @State private var verifying = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 12) {
            ScrollView {
                VStack(spacing: 10) {
                    Image(systemName: BiometricAuthService.biometrySystemImage)
                        .font(.system(size: 40, weight: .medium))
                        .foregroundStyle(.tint)
                        .padding(14)
                        .background(Color.accentColor.opacity(0.1), in: Circle())
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "checkmark.shield.fill")
                                .foregroundStyle(.tint)
                                .background(.background, in: Circle())
                        }
                    Label(request.hostName, systemImage: hostSymbol(request.hostName))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(request.title).font(.title2.bold())
                    Text(request.detail).font(.body)
                    if let error {
                        Label(error, systemImage: "exclamationmark.circle")
                            .font(.callout)
                            .foregroundStyle(.red)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            Button(action: confirm) {
                Text(verifying ? "正在验证…" : (request.requireBiometric ? "使用\(BiometricAuthService.biometryLabel)确认" : "确认操作"))
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .padButtonStyle(prominent: true)
            .disabled(verifying)
            Button(role: .destructive) {
                BiometricAuthService.cancelActiveAuthentication()
                respond(approved: false, biometrics: false)
            } label: {
                Text("拒绝").frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 26)
        .interactiveDismissDisabled(verifying)
        .onAppear { HapticEngine.shared.play(.approvalPrompt) }
        .onDisappear { BiometricAuthService.cancelActiveAuthentication() }
    }

    private func confirm() {
        guard !verifying, client.pendingApprovalRequest == request else { return }
        verifying = true
        error = nil
        Task { @MainActor in
            defer { verifying = false }
            let result = await BiometricAuthService.authenticate(
                reason: "确认来自「\(request.hostName)」的操作请求",
                requireBiometric: request.requireBiometric
            )
            if result.succeeded {
                respond(approved: true, biometrics: result.usedBiometrics)
            } else {
                error = result.errorMessage
            }
        }
    }

    private func respond(approved: Bool, biometrics: Bool) {
        guard client.pendingApprovalRequest == request, client.activeSessionID == request.sessionID else { return }
        client.respondToApproval(requestID: request.id, approved: approved,
                                 authenticatedWithBiometrics: biometrics, message: approved ? nil : "用户拒绝")
    }
}


private extension PadQueueShortcut {
    var displayName: String {
        switch self {
        case .enter: "回车"
        case .shiftEnter: "Shift + 回车"
        case .commandEnter: "Command + 回车"
        case .optionEnter: "Option + 回车"
        case .commandShiftEnter: "Command + Shift + 回车"
        case .tab: "Tab"
        }
    }
}

private struct AboutYunPad: View {

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    CloudBadge()
                    VStack(alignment: .leading, spacing: 4) {
                        Text("云板").font(.title3.bold())
                        Text("用 iPhone 操控 Mac").foregroundStyle(.secondary)
                    }
                }
                LabeledContent("版本", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
            }
            Section("快速上手") {
                Label("在 Mac 上打开云板，点击菜单栏中的手形图标，按提示授予辅助功能权限。", systemImage: "1.circle")
                Label("两端连接同一 Wi-Fi。允许 iPhone 访问本地网络，点右上角电脑图标选择 Mac。", systemImage: "2.circle")
                Label("核对两端的六位设备码，在 Mac 上允许连接。看顶部应用图标，确认按键会发给哪个应用。", systemImage: "3.circle")
            }
            Section("手势演示") { GestureGuide() }
            Section("使用指南") {
                topic("切换与自定义快捷键", "command", [
                    "横滑快捷栏，点切换应用返回最近使用的应用。上一会话和下一会话发送 ⌃⇧Tab 和 ⌃Tab，其他应用可能切换标签或忽略按键。",
                    "点快捷栏左侧的布局名称，可另存、切换或编辑布局。Codex 前台时，点「新建会话」发送 ⌘N，工作目录由 Codex 决定。",
                    "打开「更多功能」点「编辑」，拖动右侧手柄排序，点眼睛隐藏或显示，点「完成」保存。这里的排列独立于主面板。",
                    "在设置的自定义快捷键中添加、修改、排序或删除按钮。Skydive 预设只发送 ⌘D，需要先在 Mac 上配置对应快捷键。"
                ])
                topic("移动、点击和拖拽", "hand.tap", [
                    "在「更多功能 → 编辑」点图钉选择右上角显示的工具，拖动手柄排序。所有工具都可以收起。",
                    "拖动触控板下边缘的短条放大或缩小，分栏时拖动右边缘。双击短条恢复默认大小。",
                    "指针模式下，单指滑动移动，轻点左键。快速点两次，第二次按住滑动即可拖拽，抬手释放。",
                    "双指同时轻点或静止按住约 0.18 秒触发右键。双指直接滑动可滚动页面，也可在触控板右侧浅色区域单指上下滑动。三指轻点默认发送中键。",
                    "编辑文字时切换到光标模式。单指移动插入点，双指按词跳转。"
                ])
                topic("粘贴手机图片", "photo", [
                    "先在 Mac 上点入支持图片的输入框。点手机输入栏左侧的图片按钮，从相册选一张照片，或点「粘贴」读取手机剪贴板里的图片。",
                    "核对预览和目标应用后点「粘贴到…」。图片可能会压缩，始终不会自动回车。请在 Mac 上确认附件后再发送。"
                ])
                topic("远程截屏与标注", "camera.viewfinder", [
                    "轻点「更多功能」里的「截屏」即可把 Mac 当前屏幕定格到手机上。轻点任意窗口自动套框，拖动四角精裁，双指放大看清小字。",
                    "切换到「圈画」可直接在手机上画红圈标注。点「粘贴到…」会在 Mac 端以原始清晰度合成并自动粘贴，也可复制、识别文字或分享到手机。",
                    "如果 Mac 尚未授予「屏幕录制」权限，会自动切换为两点框选模式：轻点或按侧边音量键钉住起点，接力滑动后再轻点拍下。"
                ])
                topic("语音输入和文字直传", "mic", [
                    "长按语音可切换默认方式。手机键盘回车换行，纸飞机传送草稿。在 Mac 上先点入目标输入框。选择 Mac 语音后，语音按钮会发送 F6。请在 Mac 输入法中把启动语音输入设为 F6。",
                    "手机收音需 macOS 14.2 或更高版本。在 Mac「隐私与安全性 → 录屏与系统录音 → 仅系统录音」添加微信输入法并重启输入法。此权限也允许它录制其他应用的声音。在 Mac 云板菜单点「配置 iPhone 麦克风」，再到微信输入法「语音输入」选择「云板 iPhone 麦克风」。声音加密传给 Mac，单次最长 5 分钟。「停止录音」表示手机已开始收音，请等 Mac 听写就绪再说。",
                    "默认仅粘贴，不自动回车；需要粘贴后立即提交时，可点输入框上方的「仅粘贴」切换到「粘贴并回车」。未收到 Mac 成功回执时，草稿会保留，请先确认 Mac 上是否已粘贴。"
                ])
                topic("回车、换行与排队", "return", [
                    "轻点发送按钮显示的按键，默认是普通回车。长按展开菜单，点选 Shift + 回车等组合键。不同应用的换行快捷键可能不同。",
                    "在 Codex 设置 → 通用中检查后续消息处理方式。设为排队后，在同一对话任务进行时按回车可提交后续消息。空闲时会直接发送。云板无法读取任务状态。",
                    "想先粘贴手机草稿，请关闭自动回车，点纸飞机。确认 Mac 输入框内容后，再按回车或长按选择桌面端提示的快捷键。"
                ])
                topic("快捷键和编程手势", "keyboard", [
                    "Tab 补全，Shift + Tab 反向切换。复制和粘贴使用 Mac 剪贴板。单独的 Shift 在更多功能中，可用于切换中英文。",
                    "开启编程手势后，按住一指约 0.2 秒，另一指点右侧发送 Tab，点左侧发送 Shift + Tab。",
                    "三指按住约 0.36 秒后松开发送回车，三指双拍撤回。四指轻点调用语音，按住后松开取消。五指轻点退格。关闭编程手势可恢复三指中键。"
                ])
                topic("控制 Mac 音量", "speaker.wave.2", [
                    "打开更多功能可使用静音、音量减小和音量增大按钮，音量加减支持长按连发。",
                    "在设置或更多功能中开启「使用手机音量键控制」后，云板前台且已连接 Mac 时按手机侧边音量键会调节 Mac 音量；切到后台、断开连接或输入文字时会自动恢复手机原音量。"
                ])
                topic("找不到 Mac 或点击无效", "wrench.and.screwdriver", [
                    "先确认两端在同一局域网，打开右上角电脑菜单重新搜索。没有共用网络时，两端都关闭仅用局域网，并打开 Wi-Fi 和蓝牙。",
                    "能连接却不能点击时，切回指针模式，并在 Mac 系统设置的隐私与安全性中检查云板的辅助功能权限。",
                    "画面卡顿时，可尝试两端都开启仅用局域网。电视可用 HDMI 直连并启用游戏模式。"
                ])
            }
        }
        .navigationTitle("关于云板")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func topic(_ title: String, _ icon: String, _ tips: [String]) -> some View {
        DisclosureGroup {
            ForEach(tips, id: \.self) { tip in
                Text(tip).font(.subheadline).fixedSize(horizontal: false, vertical: true).padding(.vertical, 4)
            }
        } label: {
            Label(title, systemImage: icon)
        }
    }
}

// Bonjour advertises the display name, which may omit the Mac model.
func hostSymbol(_ name: String) -> String {
    let model = name.lowercased().filter { $0.isLetter }
    if model.contains("macbook") { return "laptopcomputer" }
    if model.contains("macmini") { return "macmini" }
    if model.contains("macstudio") { return "macstudio" }
    if model.contains("macpro") { return "macpro.gen3" }
    return "desktopcomputer"
}

extension View {
    func microphoneAlert(_ client: PadLANClient, enabled: Bool = true) -> some View {
        alert("iPhone 麦克风", isPresented: Binding(
            get: { enabled && client.microphoneError != nil },
            set: { if !$0 { client.microphoneError = nil } }
        )) {
            Button("好") { client.microphoneError = nil }
        } message: {
            Text(client.microphoneError ?? "")
        }
    }
}
