import PadClientCore
import PadProtocol
import SwiftUI
import UIKit

@MainActor
private final class ReminderAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        BluetoothReminders.shared.authenticate = { reason in
            await BiometricAuthService.authenticate(reason: reason).succeeded
        }
        BluetoothReminders.shared.bootstrap()
        return true
    }
}

@main
struct YunPadApp: App {
    @UIApplicationDelegateAdaptor(ReminderAppDelegate.self) private var reminderDelegate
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

private struct PanelMetrics {
    let compact: Bool
    let shallow: Bool
    let roomy: Bool
    let margin: CGFloat
    let gap: CGFloat
    var keyGap: CGFloat { min(gap, 8) }

    init(size: CGSize, split: Bool, editing: Bool) {
        compact = editing || size.height < 650 || size.width < 375
        shallow = split && size.height < 380
        roomy = size.width >= 420 && size.height >= 780
        margin = size.width < 375 ? 10 : (roomy ? 16 : 12)
        gap = compact ? 6 : (roomy ? 10 : 8)
    }

    func keyHeight(large: Bool) -> CGFloat {
        if shallow { return large ? 54 : 46 }
        if compact { return large ? 64 : 52 }
        return large ? (roomy ? 80 : 72) : (roomy ? 64 : 60)
    }
}

private let fnConflictHint = "微信和微信输入法都用长按 Fn 启动语音时可能冲突。建议在 Mac 微信设置中关闭 Fn 语音快捷键，微信输入法用 F6。"

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var isInputFocused: Bool
    private let reminders = BluetoothReminders.shared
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
    @AppStorage(PadHardwareVolumeAction.storageKey) private var hardwareVolumeActionRaw = ""
    @State private var volumeVoiceGate = PadVolumeVoiceTriggerGate()
    @AppStorage(PadActionButtonAction.storageKey) private var actionButtonAction = PadActionButtonAction.voice
    private let actionBridge = YunPadActionBridge.shared
    @State private var showImageRelay = false
    @State private var showMore = false
    @State private var archiveSucceeded = false
    @State private var archiveCandidate: PadCodexThread?
    @State private var chatSession: ChatSession?
    @State private var pendingChatView: UUID?
    private struct ChatSession: Identifiable { let id: UUID }
    @State private var showScreenCapture = false
    @State private var showLiveView = false
    @State private var showAppSwitcher = false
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
    @State private var editingPanel = false
    @State private var panelDraft = PadMainPanel()
    @AppStorage("yunpad.syncCodexSelection") private var syncCodexSelection = true
    @AppStorage("yunpad.autoCodexLayout") private var autoCodexLayout = true
    @State private var editingStrip = false
    @AppStorage("yunpad.autoPaseoLayout") private var autoPaseoLayout = true
    @AppStorage("yunpad.autoAntigravityLayout") private var autoAntigravityLayout = true
    @State private var lastLayoutActivation: PadLayouts.Preset?
    @State private var layouts: PadLayouts = {
        var saved = PadLayouts.load(defaultName: "默认")
        saved.installLibrary()
        return saved
    }()
    @AppStorage("yunpad.shortcuts") private var shortcutData = Data()
    @State private var showVoiceChoices = false
    @State private var showConnectionStatus = false
    @State private var connectionPulse = false
    @State private var connectionPulseTask: Task<Void, Never>?
    private enum HardwareVolumeToast: Equatable {
        case mediaKey(PadMediaKey)
        case macVoice(stopping: Bool)
        case phoneDictation(stopping: Bool)
    }
    @State private var volumeToast: HardwareVolumeToast?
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
    private func automaticLayout(_ preset: PadLayouts.Preset) -> Binding<Bool> {
        switch preset {
        case .codex: $autoCodexLayout
        case .paseo: $autoPaseoLayout
        case .antigravity: $autoAntigravityLayout
        }
    }

    private enum LayoutActivation: Equatable {
        case paused
        case following(PadLayouts.Preset?)
    }

    private var layoutActivation: LayoutActivation {
        guard !editingPanel, !editingStrip, !showMore, !showSettings, !showAppSwitcher else { return .paused }
        guard client.isConnected else { return .following(nil) }
        guard let preset = PadLayouts.Preset(kind: appProfile.kind) else { return .following(nil) }
        return .following(automaticLayout(preset).wrappedValue ? preset : nil)
    }

    @AppStorage("yunpad.showDialogPrompts") private var showDialogPrompts = true

    @ViewBuilder private var reminderSettings: some View {
        Toggle("后台智能提醒（实验）", isOn: Binding(
            get: { reminders.enabled },
            set: { enabled in
                if enabled { reminders.enable(client) }
                else { reminders.disable(client) }
            }
        ))
        .disabled(!reminders.enabled && (!client.isConnected || !client.supportsBluetoothReminders))
        .accessibilityIdentifier("yunpad.settings.bluetoothReminders")
        if let code = reminders.code {
            VStack(alignment: .leading, spacing: 6) {
                Text("打开 Mac 菜单栏的云板，核对蓝牙码后开启。")
                Text(code).font(.title2.monospacedDigit().bold()).tracking(3)
            }
        }
        if !reminders.status.isEmpty {
            Text(reminders.status).font(.subheadline).foregroundStyle(.secondary)
        }
        Text("先连接新版 Mac 端。启用后，附近的 Mac 可通过蓝牙发送弹窗摘要，锁屏通知的操作需解锁。通知预览由系统设置控制。Mac 端重启后需重新开启。")
            .font(.footnote).foregroundStyle(.secondary)
    }

    private var dialogSession: UUID? {
        guard showDialogPrompts, client.isConnected, client.supportsDialogPrompts,
              scenePhase == .active || (scenePhase == .inactive && authenticatingKey),
              client.pendingApprovalRequest == nil, !showScreenCapture, !showLiveView,
              !editingPanel, !editingStrip, !showSettings, !showAppSwitcher, !showMore,
              chatSession == nil, archiveCandidate == nil else { return nil }
        return client.activeSessionID
    }

    @ViewBuilder private var dialogOverlay: some View {
        if dialogSession != nil, let prompt = client.dialogPrompt {
            DialogPromptCard(prompt: prompt, appName: client.hostFrontmostApp ?? prompt.bundleID,
                             icon: appIcon, ignore: { client.ignoreDialog(prompt.id) }) { action in
                guard client.dialogPrompt?.id == prompt.id, let title = prompt.label(for: action) else { return }
                perform(PadDeckButton(id: "dialog-reply", title: title, subtitle: prompt.bundleID,
                                      systemImage: "macwindow", command: .dialogReply(id: prompt.id, action: action),
                                      style: .destructive))
            }
            .id(prompt.id)
            .disabled(authenticatingKey)
            .padding(.horizontal, 12)
            .padding(.top, 6)
        }
    }

    private var codexSelectionSession: UUID? {
        guard syncCodexSelection, scenePhase == .active, client.isConnected, client.supportsCodexSelection,
              client.pendingApprovalRequest == nil, client.hostFrontmostBundleID == PadAppProfile.codexBundleID
        else { return nil }
        return client.activeSessionID
    }

    private var isCodex: Bool { appProfile.kind == .codex }
    @AppStorage("yunpad.keysOnly") private var keysOnly = false
    @State private var padMode = PadTouchpadMode.pointer
    @State private var focusNavActiveSessionID: UUID?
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
            let split = proxy.size.width >= 640 && !dynamicTypeSize.isAccessibilitySize
            let metrics = PanelMetrics(size: proxy.size, split: split, editing: isInputFocused)
            let defaultWidth = min(424, proxy.size.width * 0.49)
            let defaultHeight = min(dockHeight > 0 ? dockHeight : (metrics.compact ? 240 : 300),
                                    max(60, proxy.size.height - (metrics.compact ? 220 : 270)))
            let travel = keysOnly ? 0 : max(0, split ? defaultWidth - 288 : defaultHeight - 64)
            let saved = split ? widthExpansion : heightExpansion
            let expansion = editingPanel ? 0 : min(travel, max(0, saved * travel + resizeOffset))
            let layout = split ? AnyLayout(HStackLayout(spacing: metrics.margin))
                               : AnyLayout(VStackLayout(spacing: metrics.gap))
            layout {
                if !isInputFocused || proxy.size.height >= (split ? 170 : 290) {
                    VStack(spacing: metrics.gap) {
                        touchpad(
                            reserveGrip: !split && !isInputFocused && travel > 0,
                            reserveSideGrip: split && !isInputFocused && travel > 0
                        )
                        .frame(minHeight: keysOnly ? 120 : padMode == .focus && !split && !isInputFocused ? 210 : (padMode == .caret && !split && !isInputFocused ? 140 : 120), maxHeight: .infinity)
                            .overlay(alignment: split ? .trailing : .bottom) {
                                if !isInputFocused && travel > 0 {
                                    resizeGrip(split: split, travel: travel, expansion: expansion)
                                }
                            }
                        if metrics.shallow && !isInputFocused && !editingPanel { shortcutStrip(spacing: metrics.keyGap) }
                    }
                    .allowsHitTesting(!editingPanel)
                    .accessibilityHidden(editingPanel)
                    .opacity(editingPanel ? 0.55 : 1)
                } else {
                    Spacer(minLength: 0)
                }
                VStack(spacing: metrics.keyGap) {
                    if isInputFocused {
                        HStack {
                            RelayReturnToggle(pressReturnAfterPaste: $pressReturnAfterPaste)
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
                    if editingPanel {
                        Label("按住拖动排序，点减号移除", systemImage: "hand.draw")
                            .font(.subheadline).foregroundStyle(.secondary).frame(minHeight: 36)
                    } else {
                        inputRelayBar(spacing: metrics.keyGap).glassGroup()
                        inlineNotice
                    }
                    if !isInputFocused {
                        ScrollView {
                            commandDock(metrics: metrics, width: split ? defaultWidth - expansion
                                        : proxy.size.width - 2 * metrics.margin)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: {
                                    dockHeight = $0
                                }
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        // Let interactive glass expand into the gutters without exposing offscreen rows.
                        .scrollClipDisabled()
                        .clipShape(Rectangle().inset(by: -metrics.keyGap))
                        .frame(height: split ? min(dockHeight > 0 ? dockHeight : 160, max(48, proxy.size.height - 100))
                                             : defaultHeight - expansion)
                    }
                }
                .frame(width: split ? defaultWidth - (isInputFocused ? 0 : expansion) : nil)
                .layoutPriority(1)
            }
            .onChange(of: split) { dismissKeyMenus() }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, metrics.margin)
            .padding(.vertical, metrics.gap - 2)
        }
        .onAppear { reminders.bind(client) }
        .overlay(alignment: .top) { dialogOverlay }
        .task(id: dialogSession) {
            if let session = dialogSession { await client.observeDialogs(session: session) }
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
            if editingPanel {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { editingPanel = false }.accessibilityIdentifier("yunpad.panel.cancel")
                }
                ToolbarItem(placement: .principal) {
                    Text(layouts.current.name).font(.headline).lineLimit(1)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        layouts.current.panel = panelDraft
                        editingPanel = false
                    }
                    .bold()
                    .accessibilityIdentifier("yunpad.panel.done")
                }
            } else {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("设置")
                        .accessibilityIdentifier("yunpad.settings")
                }
                ToolbarItem(placement: .principal) { connectionBar }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    LayoutMenu(layouts: $layouts, client: client, automaticLayout: automaticLayout, editing: $editingStrip, editPanel: beginPanelEditing, chips: stripChips)
                    hostMenu
                }
            }
        }
        .onChange(of: client.hostFrontmostBundleID) {
            showReturnChoices = false
            activeSecondaryButtonID = nil
        }
        .onChange(of: layoutActivation, initial: true) { _, activation in
            guard case .following(let active) = activation, active != lastLayoutActivation else { return }
            lastLayoutActivation = active
            layouts.activate(active)
        }
        .onChange(of: layouts) { _, value in value.save() }
        .sheet(item: $chatSession, onDismiss: {
            defer { pendingChatView = nil }
            if let pendingChatView, pendingChatView == client.activeSessionID, isCodex {
                presentTool(.liveView)
            }
        }) { session in
            CodexChatSwitcher(client: client, session: session.id, archive: archiveThread) {
                pendingChatView = session.id
                chatSession = nil
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .archiveConfirmation($archiveCandidate, archive: archiveThread)
        .onChange(of: client.activeSessionID) { _, _ in archiveCandidate = nil }
        .task(id: client.codexBrowser.lastArchiveRequest) {
            archiveSucceeded = false
            guard client.codexBrowser.lastArchiveRequest != nil else { return }
            HapticEngine.shared.play(.destructive)
            archiveSucceeded = true
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { archiveSucceeded = false }
        }
        .task(id: codexSelectionSession) {
            if let session = codexSelectionSession {
                await client.observeCodexSelection(session: session)
            }
        }
        .onChange(of: client.codexBrowser.error) { _, message in
            if chatSession == nil, let message { authenticationError = message }
        }
        .onChange(of: isCodex) { _, active in
            if !active { chatSession = nil }
        }
        .sheet(isPresented: $showSettings) { settings }
        .sheet(isPresented: $showImageRelay) { ImageRelay(client: client) }
        .fullScreenCover(isPresented: $showScreenCapture) { ScreenCaptureStudio(client: client, showAirMouse: layouts.current.tools.visible.contains(PadTouchpadTool.airMouse.rawValue)) }
        .fullScreenCover(isPresented: $showLiveView) {
            LiveScreenView(client: client, naturalScroll: naturalScroll, phoneDictation: phoneDictation,
                           showAirMouse: layouts.current.tools.visible.contains(PadTouchpadTool.airMouse.rawValue))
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
        .sheet(isPresented: $showAppSwitcher) {
            AppSwitcherSheet(client: client)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .onChange(of: client.isConnected) { _, connected in
            if !connected { showAppSwitcher = false }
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
                chatSession = nil
                showMore = false
                showImageRelay = false
                showScreenCapture = false
                showLiveView = false
                showAppSwitcher = false
                showSettings = false
                editingPanel = false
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
            if scenePhase == .active {
                client.handleScenePhaseActive()
            } else {
                client.handleScenePhaseInactive()
            }
            updateIdleTimer()
            syncHardwareVolumeMonitoring()
            consumePendingExternalActionIfReady()
        }
        .onChange(of: actionBridge.revision) { _, _ in
            consumePendingExternalActionIfReady()
        }
        .onChange(of: scenePhase) { _, newPhase in
            #if DEBUG
            // The local screenshot fixture has no transport to answer a foreground ping.
            if let preview = ProcessInfo.processInfo.environment["YUNPAD_PREVIEW_APP"], !preview.isEmpty {
                return
            }
            #endif
            if newPhase == .background {
                client.stopPhoneMicrophone()
                reminders.enteredBackground()
            }
            if newPhase != .active {
                airMouse.stop()
                dismissKeyMenus()
                actionBridge.pruneExpired()
            }
            switch newPhase {
            case .active:
                HapticEngine.shared.prepare()
                client.handleScenePhaseActive()
                updateIdleTimer()
                consumePendingExternalActionIfReady()
            case .inactive, .background:
                client.handleScenePhaseInactive()
                UIApplication.shared.isIdleTimerDisabled = false
            @unknown default:
                UIApplication.shared.isIdleTimerDisabled = false
            }
            syncHardwareVolumeMonitoring()
            syncFocusNavigation()
        }
        .onDisappear {
            touchpadHandle.reset()
            airMouse.stop()
            volumeController.stop()
            volumeVoiceGate.reset()
            clearVolumeToast()
            connectionPulseTask?.cancel()
            connectionPulseTask = nil
            if focusNavActiveSessionID != nil {
                focusNavActiveSessionID = nil
                client.stopFocusNavigation()
            }
        }
        .onChange(of: client.connectionState) { oldState, _ in
            let wasConnected = if case .connected = oldState { true } else { false }
            if client.isConnected {
                showConnectionStatus = false
                if !wasConnected {
                    playConnectedUnlockEffect()
                }
                consumePendingExternalActionIfReady()
            } else {
                connectionPulseTask?.cancel()
                connectionPulseTask = nil
                connectionPulse = false
                airMouse.stop()
                volumeVoiceGate.reset()
                clearVolumeToast()
            }
            draftController.cancelIfSessionChanged(activeSessionID: client.activeSessionID)
            updateIdleTimer()
            syncHardwareVolumeMonitoring()
            syncFocusNavigation()
        }
        .onChange(of: client.smartActionError) { _, message in
            if let message { authenticationError = message }
        }
        .onChange(of: client.composerFocusFailed) { _, failed in
            if failed { authenticationError = "未能聚焦输入，请确认 Codex 在前台并打开一个会话。" }
        }
        .onChange(of: client.activeSessionID) { _, newSessionID in
            dismissKeyMenus()
            authenticationError = nil
            isCaretSelecting = false
            chatSession = nil
            airMouse.cancelIfSessionChanged(activeSessionID: newSessionID)
            draftController.cancelIfSessionChanged(activeSessionID: newSessionID)
            volumeVoiceGate.reset()
            clearVolumeToast()
            syncHardwareVolumeMonitoring()
            syncFocusNavigation()
        }
        .onChange(of: client.supportsMediaKeys) { _, _ in
            syncHardwareVolumeMonitoring()
        }
        .onChange(of: client.supportsFocusNavigation) { _, _ in
            syncFocusNavigation()
        }
        .onChange(of: keysOnly) {
            airMouse.stop()
            dismissKeyMenus()
            syncFocusNavigation()
        }
        .onChange(of: padMode) { _, _ in
            syncFocusNavigation()
        }
        .onChange(of: client.focusNavState) { _, state in
            if padMode == .focus,
               focusNavActiveSessionID != nil,
               state.status == .inactive,
               state.message != nil {
                focusNavActiveSessionID = nil
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                    padMode = .pointer
                }
            }
        }
        .onChange(of: client.pendingApprovalRequest) { _, request in
            syncHardwareVolumeMonitoring()
            syncFocusNavigation()
            if request == nil {
                consumePendingExternalActionIfReady()
            }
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
            syncFocusNavigation()
        }
        .onChange(of: showLiveView) { _, _ in
            if showLiveView {
                airMouse.stop()
                dismissKeyMenus()
                isInputFocused = false
            }
            syncHardwareVolumeMonitoring()
            syncFocusNavigation()
        }
        .onChange(of: hardwareVolumeControl) { _, _ in
            syncHardwareVolumeMonitoring()
        }
        .onChange(of: hardwareVolumeActionRaw) { _, _ in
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
        if let message = error ?? draftController.warningMessage ?? (archiveSucceeded ? "会话已归档" : nil) {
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

    private var shortcutGrid: some View {
        let actions = QuickAction.catalog(deck: activeDeck, terminal: isTerminal, extended: client.supportsExtendedKeys,
                                          frontmostBundleID: client.hostFrontmostBundleID, shortcuts: shortcuts)
        let ids = layouts.current.gridIDs(available: actions.map(\.id))
        let catalog = Dictionary(actions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let accessible = dynamicTypeSize.isAccessibilitySize
        return VStack(spacing: 6) {
            modeSwitcher
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding([.top, .horizontal], 12)
            if ids.isEmpty {
                Text("没有更多快捷操作。点「更多功能」里的「编辑」可调整显示。")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: accessible ? 150 : 82), spacing: 8)], spacing: 8) {
                        ForEach(ids, id: \.self) { id in
                            if let item = catalog[id] {
                                deckButtonView(item, height: accessible ? 84 : 66, hero: false)
                                    .disabled(!item.supported || client.pendingApprovalRequest != nil)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .scrollBounceBehavior(.basedOnSize)
                .id(layouts.selected)
            }
        }
        .accessibilityIdentifier("yunpad.shortcutGrid")
    }

    private func touchpad(reserveGrip: Bool, reserveSideGrip: Bool) -> some View {
        Group {
            if keysOnly && client.isConnected {
                shortcutGrid
            } else {
                touchpadSurface(reserveGrip: reserveGrip, reserveSideGrip: reserveSideGrip)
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

    private func touchpadSurface(reserveGrip: Bool, reserveSideGrip: Bool) -> some View {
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
        .allowsHitTesting(padMode != .focus)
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
                    HStack(spacing: 0) {
                        modeSwitcher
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
                    if padMode == .focus {
                        FocusNavigationPadView(client: client, reduceMotion: reduceMotion)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    } else {
                        Spacer(minLength: 0)
                    }
                    HStack {
                        if padMode == .caret { caretTools }
                        else if padMode == .focus { focusTools }
                        Spacer(minLength: 4)
                        zoomTools
                    }
                    .padding(.bottom, reserveGrip && (padMode == .caret || padMode == .focus) ? 20 : 0)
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
                        if reminders.enabled { reminders.disable(client) }
                        client.disconnect()
                    }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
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

    private var modeSwitcher: some View {
        ViewThatFits(in: .horizontal) {
            modeButtons(showSelectedLabel: true)
            modeButtons(showSelectedLabel: false)
        }
        .font(.subheadline.weight(.medium))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .buttonStyle(.plain)
        .capsuleSurface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("yunpad.padModeToggle")
    }

    private func modeButtons(showSelectedLabel: Bool) -> some View {
        HStack(spacing: 0) {
            modeButton(.pointer, "指针", Image(systemName: "cursorarrow"), showSelectedLabel)
            modeButton(.caret, "光标", Image(uiImage: PadTouchpadMode.insertionCursor), showSelectedLabel)
            modeButton(.focus, "焦点", Image(systemName: "viewfinder"), showSelectedLabel)
            modeButton(nil, "按键", Image(systemName: "square.grid.3x3.fill"), showSelectedLabel)
        }
    }

    // The keys grid replaces the touch surface and has no touch gesture mode.
    private func modeButton(_ mode: PadTouchpadMode?, _ label: String, _ icon: Image, _ showSelectedLabel: Bool) -> some View {
        let selected = keysOnly ? mode == nil : mode == padMode
        let expanded = selected && showSelectedLabel
        return Button {
            guard !selected else { return }
            HapticEngine.shared.play(.click)
            touchpadHandle.reset()
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                if let mode { padMode = mode }
                keysOnly = mode == nil
            }
        } label: {
            HStack(spacing: 4) {
                icon.font(.system(size: 15, weight: .semibold))
                    .frame(width: 18)
                    .accessibilityHidden(true)
                if expanded {
                    Text(label).transition(.opacity)
                }
            }
            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
            .frame(width: expanded ? 64 : 44, height: 44)
            .background {
                if selected {
                    Capsule().fill(Color.accentColor.opacity(0.18)).padding(3)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier("yunpad.mode.\(mode?.rawValue ?? "keys")")
        .accessibilityAddTraits(selected ? .isSelected : [])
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

    private var focusTools: some View {
        let ready = client.supportsFocusNavigation && client.focusNavState.status == .active
        return HStack(spacing: 6) {
            HStack(spacing: 0) {
                FocusRepeatableButton(
                    sessionID: client.activeSessionID,
                    enabled: ready,
                    cornerRadius: 22,
                    accessibilityLabel: "上一个控件",
                    accessibilityIdentifier: "yunpad.focus.prev"
                ) {
                    HapticEngine.shared.play(.caretTick)
                    client.moveFocus(.previous)
                } label: {
                    Image(systemName: "chevron.backward")
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }

                FocusRepeatableButton(
                    sessionID: client.activeSessionID,
                    enabled: ready,
                    cornerRadius: 22,
                    accessibilityLabel: "下一个控件",
                    accessibilityIdentifier: "yunpad.focus.next"
                ) {
                    HapticEngine.shared.play(.caretTick)
                    client.moveFocus(.next)
                } label: {
                    Image(systemName: "chevron.forward")
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
            }
            .overlay { Rectangle().fill(.separator).frame(width: 0.5, height: 18).allowsHitTesting(false) }
            .capsuleSurface()

            Button {
                HapticEngine.shared.play(.click)
                client.jumpFocusToInput()
            } label: {
                Text("输入框")
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .contentShape(Capsule())
            }
            .capsuleSurface()
            .disabled(!ready)
            .accessibilityLabel("跳到并聚焦输入框")
            .accessibilityIdentifier("yunpad.focus.input")

            Button {
                HapticEngine.shared.play(.caretTick)
                client.refreshFocusNavigation()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .frame(width: 40, height: 44)
                    .contentShape(Capsule())
            }
            .capsuleSurface()
            .disabled(!client.supportsFocusNavigation)
            .accessibilityLabel("重新扫描控件")
            .accessibilityIdentifier("yunpad.focus.refresh")
        }
        .opacity(client.supportsFocusNavigation ? 1 : 0.45)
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

    private var connectionDot: some View {
        Circle()
            .fill(statusColor)
            .frame(width: 8, height: 8)
            .background(Circle().fill(statusColor.opacity(0.14)).padding(-3))
            .accessibilityHidden(true)
    }

    private var connectionBar: some View {
        let hasIssue = !client.isConnected && (client.connectionIssue != nil || client.discoveryIssue != nil)
        let canInspectStatus = !client.isConnected || client.discoveryIssue != nil
        let canOpenAppSwitcher = client.isConnected && !canInspectStatus && client.supportsAppSwitcher
        return Button {
            if canInspectStatus {
                showConnectionStatus = true
            } else if canOpenAppSwitcher {
                openAppSwitcher()
            }
        } label: {
            HStack(spacing: 7) {
                if client.hostFrontmostApp == nil { connectionDot }

                VStack(alignment: .leading, spacing: 2) {
                    if connectedHostName == nil || client.hostFrontmostApp == nil {
                        Text(connectedHostName ?? statusTitle)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                    }
                    if let appName = client.hostFrontmostApp {
                        let modeHint = appProfile.statusHint.map { " · \($0)" } ?? ""
                        HStack(spacing: 6) {
                            connectionDot
                            Group {
                                if let icon = appIcon {
                                    Image(uiImage: icon).renderingMode(.original).resizable()
                                } else {
                                    Image(systemName: "app.dashed").resizable().scaledToFit()
                                }
                            }
                            .frame(width: 20, height: 20)
                            .accessibilityHidden(true)
                            Text("\(appName)\(modeHint)")
                            if canOpenAppSwitcher {
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                            }
                        }
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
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
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canInspectStatus && !canOpenAppSwitcher)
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
        .accessibilityHint(hasIssue ? "轻点查看详情并重试" : (canOpenAppSwitcher ? "轻点切换 Mac 运行中的应用" : ""))
        .accessibilityIdentifier("yunpad.status")
    }

    private var connectedHostName: String? {
        if case let .connected(name) = client.connectionState { return name }
        return nil
    }

    private var hostMenu: some View {
        Menu {
            if let connectedHostName {
                Section("已连接") {
                    Label("✓ " + connectedHostName, systemImage: hostSymbol(connectedHostName))
                        .accessibilityLabel("已连接，" + connectedHostName)
                    if let appName = client.hostFrontmostApp, !appName.isEmpty {
                        Label {
                            Text("前台应用 · " + appName)
                        } icon: {
                            if let appIcon {
                                Image(uiImage: appIcon).renderingMode(.original)
                            } else {
                                Image(systemName: "app.dashed")
                            }
                        }
                        .accessibilityIdentifier("yunpad.hostMenu.frontmostApp")
                    }
                }
            }
            let otherHosts = client.discoveredHosts.filter { $0.name != connectedHostName }
            if !otherHosts.isEmpty {
                Section("可用设备") {
                    ForEach(otherHosts) { host in
                        Button {
                            touchpadHandle.reset()
                            client.connect(to: host)
                        } label: {
                            Label(host.name, systemImage: hostSymbol(host.name))
                        }
                    }
                }
            } else if connectedHostName == nil {
                Label(client.discoveryIssue?.title ?? "局域网暂未发现云板 Mac", systemImage: "desktopcomputer")
            }
            Divider()
            Button("重新搜索 Mac", systemImage: "arrow.clockwise") {
                client.retryDiscovery()
            }
            if client.lastConnectedHostName != nil {
                Button("清除记住的主机", systemImage: "eraser") {
                    client.clearRememberedHost()
                }
            }
            if client.activeSessionID != nil {
                Divider()
                Button("断开连接", systemImage: "xmark.circle", role: .destructive) {
                    touchpadHandle.reset()
                    if reminders.enabled { reminders.disable(client) }
                    client.disconnect()
                }
            }
        } label: {
            Label(connectedHostName ?? "连接 Mac", systemImage: hostSymbol(connectedHostName ?? ""))
                .labelStyle(.iconOnly)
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

    private func inputRelayBar(spacing: CGFloat) -> some View {
        let hasDraft = !draftController.draftText.isEmpty
        return HStack(spacing: spacing) {
            Button {
                isInputFocused = false
                showImageRelay = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .medium))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Circle())
            }
            .relayButton()
            .accessibilityLabel("粘贴图片或文件到 Mac")
            .accessibilityHint("拍照、选照片、粘贴图片或选择文件")
            .accessibilityIdentifier("yunpad.image")
            .disabled(draftController.isSending)

            ClipboardRelayButton(client: client, controller: draftController)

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
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, hasDraft ? 0 : 12)
            .relayField()

            DraftSendButton(client: client, controller: draftController, autoReturn: pressReturnAfterPaste)
                .accessibilityIdentifier("yunpad.sendButton")
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var panelActions: [QuickAction] {
        QuickAction.mainPanel(deck: activeDeck, terminal: isTerminal, extended: client.supportsExtendedKeys,
                              bundle: client.hostFrontmostBundleID, shortcuts: shortcuts)
    }

    private var stripChips: [PadStripItem] {
        PadStripItem.catalog(profile: appProfile, shortcuts: shortcuts, bundle: client.hostFrontmostBundleID)
    }

    private func beginPanelEditing() {
        dismissKeyMenus()
        airMouse.stop()
        isInputFocused = false
        panelDraft = layouts.current.panel
        editingPanel = true
    }

    @ViewBuilder private func commandDock(metrics: PanelMetrics, width: CGFloat) -> some View {
        let catalog = Dictionary(panelActions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let rows = (editingPanel ? panelDraft : layouts.current.panel).rows(available: Set(catalog.keys), accessible: dynamicTypeSize.isAccessibilitySize,
                                              fitsFive: width >= 344 && dynamicTypeSize <= .large)
        if editingPanel {
            MainPanelEditor(draft: $panelDraft, catalog: catalog, rows: rows, spacing: metrics.keyGap,
                            smallHeight: metrics.keyHeight(large: false), largeHeight: metrics.keyHeight(large: true),
                            voiceTitle: phoneDictation ? "手机麦克风" : "微信输入法", returnTitle: currentReturn.displayName,
                            fitsFive: width >= 344 && dynamicTypeSize <= .large)
        } else {
            VStack(spacing: metrics.keyGap) {
                if !metrics.shallow { shortcutStrip(spacing: metrics.keyGap) }
                ForEach(rows, id: \.self) { ids in
                    let spans = ids.map(PadMainPanel.span)
                    let large = spans.contains(2)
                    let height = metrics.keyHeight(large: large)
                    PanelRow(spans: spans, height: height, spacing: metrics.keyGap) {
                        ForEach(ids, id: \.self) { id in
                            if id == "more" {
                                moreKey(height: height)
                            } else if let item = catalog[id] {
                                let hero = PadMainPanel.span(id) == 2
                                deckButtonView(item, height: hero ? height - 10 : height, hero: hero)
                                    .disabled(!item.supported)
                                    .opacity(item.supported ? 1 : 0.45)
                            }
                        }
                    }
                }
            }
            .glassGroup()
        }
    }

    private func moreKey(height: CGFloat) -> some View {
        Button { showMore = true } label: {
            VStack(spacing: 3) {
                Image(systemName: "ellipsis").font(.subheadline.weight(.bold)).frame(height: 18)
                Text("更多功能").font(.caption).lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(PadPressStyle())
        .keySurface()
        .accessibilityLabel("更多功能")
        .accessibilityIdentifier("yunpad.deck.more")
    }

    @ViewBuilder private func shortcutStrip(spacing: CGFloat) -> some View {
        let chips = stripChips
        let visible = layouts.current.strip.resolved(available: chips.filter(\.active).map(\.id)).visible
        let arrowsFirst = appProfile.kind == .standard
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: spacing) {
                if arrowsFirst { HorizontalArrowKeys(client: client).shortcutSurface(interactive: false) }
                ForEach(visible, id: \.self) { id in
                    if let item = chips.first(where: { $0.id == id }) {
                        shortcutChip(item)
                            .accessibilityIdentifier("yunpad.strip.\(id)")
                    }
                }
                if !arrowsFirst { HorizontalArrowKeys(client: client).shortcutSurface(interactive: false) }
            }
            .glassGroup()
            .padding(.horizontal, 3)
            .padding(.vertical, 4)
        }
        .padding(.vertical, -4)
        .id(layouts.selected)
        .id(arrowsFirst)
    }

    private func openAppSwitcher() {
        guard client.isConnected else { return }
        guard client.supportsAppSwitcher else {
            authenticationError = "请更新 Mac 端云板以使用应用切换器。"
            return
        }
        HapticEngine.shared.play(.caretTick)
        showAppSwitcher = true
    }

    @ViewBuilder private func shortcutChip(_ item: PadStripItem) -> some View {
        if item.id == PadAppProfile.appSwitch.id {
            shortcutLabel(item)
                .contentShape(Rectangle())
                .gesture(LongPressGesture(minimumDuration: 0.4).exclusively(before: TapGesture())
                    .onEnded { event in
                        switch event {
                        case .first: openAppSwitcher()
                        case .second: runShortcut(item)
                        }
                    })
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { runShortcut(item) }
                .accessibilityAction(named: "应用切换器") { openAppSwitcher() }
                .disabled(!client.isConnected)
        } else if item.id == "recent-chat", isCodex {
            let open = {
                guard let session = client.activeSessionID, isCodex, client.isConnected,
                      client.pendingApprovalRequest == nil else { return }
                authenticationError = nil
                chatSession = ChatSession(id: session)
            }
            HStack(spacing: 5) {
                if client.supportsCodexThreads {
                    CodexNavigationStrip(browser: client.codexBrowser, open: open) { destination in
                        guard let session = client.activeSessionID, isCodex, client.isConnected,
                              client.pendingApprovalRequest == nil else { return }
                        authenticationError = nil
                        client.openCodexThread(destination, session: session)
                    }
                } else {
                    Button(action: open) {
                        Label("切换会话", systemImage: "rectangle.stack")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 8)
                            .frame(minHeight: 44)
                            .shortcutSurface()
                    }
                    .buttonStyle(.plain)
                    shortcutButton(item)
                }
            }
            .disabled(!client.isConnected)
        } else {
            shortcutButton(item)
        }
    }

    private func shortcutButton(_ item: PadStripItem) -> some View {
        Button { runShortcut(item) } label: { shortcutLabel(item) }
            .buttonStyle(PadPressStyle())
            .disabled(!client.isConnected)
    }

    private func runShortcut(_ item: PadStripItem) {
        if item.action == .archiveThread {
            authenticationError = nil
            guard client.supportsCodexArchive else {
                authenticationError = "请更新 Mac 端云板以归档会话。"
                return
            }
            guard let current = client.codexBrowser.current else {
                authenticationError = "未识别当前会话，请在会话列表中左滑归档。"
                return
            }
            archiveCandidate = current
            return
        }
        guard let command = item.command(extendedKeys: client.supportsExtendedKeys) else {
            authenticationError = "请更新 Mac 端云板以使用此快捷键。"
            return
        }
        perform(PadDeckButton(id: "shortcut", title: item.title, subtitle: item.legend,
                              systemImage: "command", command: command,
                              style: item.sensitive ? .destructive : .standard))
    }

    private func shortcutIcon(_ item: PadStripItem) -> String {
        switch item.id {
        case "prev-chat", "paseo-prev": "arrow.left"
        case "next-chat", "paseo-next": "arrow.right"
        case "prev-tab": "chevron.left"
        case "next-tab": "chevron.right"
        case "recent-chat", "paseo-recent": "clock.arrow.circlepath"
        case "new-chat": "square.and.pencil"
        case "search-chat": "magnifyingglass"
        case "archive-chat": "archivebox"
        case "smart-confirm": "checkmark.circle"
        case "attention-chat": "bell"
        case "history-back": "arrow.uturn.left"
        case "history-forward": "arrow.uturn.right"
        case PadAppProfile.appSwitch.id: "rectangle.on.rectangle"
        case PadStripItem.focusButton.id: PadStripItem.focusButton.systemImage
        default: "command"
        }
    }

    @ScaledMetric(relativeTo: .caption) private var shortcutTitleWidth: CGFloat = 68

    private func shortcutLabel(_ item: PadStripItem) -> some View {
        let showsChevron = item.id == "recent-chat" || item.id == PadAppProfile.appSwitch.id
        let width = min(164, shortcutTitleWidth + (showsChevron ? 16 : 0))
        return VStack(spacing: 1) {
            HStack(spacing: 3) {
                if item.id.hasPrefix("custom-"), case .shortcut(let shortcut) = item.action {
                    Image(systemName: shortcut.displayIcon)
                        .font(.caption).actionTint(shortcut.displayColor)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: shortcutIcon(item))
                        .font(.caption.weight(.semibold))
                        .actionTint(item.id == "archive-chat" ? .orange : .accentColor)
                        .accessibilityHidden(true)
                }
                Text(item.title).font(.caption.weight(.medium))
                if showsChevron {
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                }
            }
            Text(item.legend).font(.caption2).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .frame(minWidth: width, maxWidth: 164, minHeight: 44)
        .padding(.vertical, 2)
        .padding(.horizontal, 6)
        .shortcutSurface()
    }

    private func heroTitle(_ button: PadDeckButton) -> String {
        if button.id == "voice-f6" {
            if client.phoneMicrophoneActive { return client.phoneMicrophoneRecording ? "停止录音" : "取消连接" }
            if client.voiceInputActive { return "停止 Mac 听写" }
            return phoneDictation ? "手机麦克风" : "微信输入法"
        }
        return currentReturn.displayName
    }

    private func deckButtonView(_ item: QuickAction, height: CGFloat, hero: Bool) -> some View {
        let button = item.button
        let phone = button.id == "voice-f6" && client.usesPhoneMicrophone(preferred: phoneDictation)
        let listening = button.id == "voice-f6" && (phone ? client.phoneMicrophoneRecording : client.voiceInputActive)
        let label = Group {
            if hero {
                HStack(spacing: 7) {
                    Group {
                        if phone {
                            PhoneMicrophoneIcon(recording: listening)
                        } else {
                            Image(systemName: button.id == "voice-f6" ? (listening ? "waveform" : "mic.fill") : (currentReturn == .tab ? "arrow.right.to.line" : "return"))
                                .contentTransition(.symbolEffect(.replace))
                        }
                    }
                    .font(.title3.weight(.semibold))
                    VStack(spacing: 1) {
                        Text(heroTitle(button)).font(.headline)
                            .contentTransition(.opacity)
                        if button.id == "voice-f6", !listening, !dynamicTypeSize.isAccessibilitySize {
                            Text(phone ? "长按设置" : "F6 · 长按设置").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    Image(systemName: "chevron.down").font(.caption2.bold()).opacity(0.8)
                }
            } else {
                VStack(spacing: 3) {
                    if ["tab", "shift-tab"].contains(button.id) {
                        Text(keyLegend(button)).font(.subheadline.weight(.semibold)).actionTint(item.tint)
                    } else {
                        Image(systemName: button.id == "select-all" ? "selection.pin.in.out" : button.systemImage)
                            .actionTint(item.tint)
                            .font(.system(size: 17, weight: .medium))
                            .frame(height: 20)
                    }
                    Text(keyCaption(button))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(.primary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, minHeight: height)
        .contentShape(Rectangle())

        let secondary = hero || button.repeatable ? [] : PadDeckProfile.secondaryActions(
            for: button.id, target: client.supportsSmartAction ? client.hostFrontmostBundleID : nil
        )
        return Group {
            if button.repeatable {
                RepeatableDeckButton(
                    label: label,
                    sessionID: client.activeSessionID,
                    sceneIsActive: scenePhase == .active,
                    firesOnPress: button.id == "backspace"
                ) { originatingSessionID in
                    guard let originatingSessionID, client.activeSessionID == originatingSessionID,
                          client.isConnected else { return }
                    if client.send(button.command) { HapticEngine.shared.play(hapticPattern(for: button.style)) }
                }
            } else if hero {
                let voice = button.id == "voice-f6"
                let secondaryVoice = voice && !listening
                let fill = secondaryVoice ? Color.accentColor.opacity(0.14) : (listening ? Color.red : Color.accentColor)
                let open = {
                    if voice {
                        HapticEngine.shared.play(.caretTick)
                        showVoiceChoices = true
                    } else {
                        openReturnChoices()
                    }
                }
                label
                    .foregroundStyle(secondaryVoice ? Color.primary : Color.white)
                    .padding(.vertical, 5)
                    .primaryKeySurface(tint: phone ? PhoneMicrophoneIcon.tint(recording: listening) : fill)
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
                    .accessibilityLabel(voice ? "语音输入，" + heroTitle(button) : heroTitle(button))
                    .accessibilityAction { performHero(button) }
                    .accessibilityAction(named: voice ? "切换语音方式" : "选择快捷键") { open() }
                    .accessibilityHint(voice ? "长按查看微信输入法 F6 设置和切换麦克风" : "长按选择快捷键")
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
        let preference: PadQueueShortcut = returnApp == PadAppProfile.codexBundleID ? queueShortcut : .enter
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
                voiceSetupGuide
            } header: {
                Text("语音输入")
            } footer: {
                Text(phoneDictation ? "声音加密传至 Mac，不更改系统默认输入。单次最长 5 分钟。" : "不用微信输入法？点「输入文字」，用 iPhone 系统键盘听写，再点纸飞机传送。")
            }
            Section {
                NavigationLink {
                    ActionButtonSettingsView(action: $actionButtonAction, phoneDictation: phoneDictation)
                } label: {
                    LabeledContent {
                        Text(actionButtonAction.shortDisplayName)
                            .foregroundStyle(.secondary)
                    } label: {
                        Label("操作按钮与快捷指令", systemImage: "bolt.circle")
                    }
                }
                .accessibilityIdentifier("yunpad.settings.actionButton")
            } header: {
                Text("系统快捷入口")
            } footer: {
                Text("可绑定到 iPhone 操作按钮、轻点背面或快捷指令；无需系统设置时，也可直接在「设置 → 侧边音量键」开启语音触发。")
            }
            Section {
                returnPicker("轻点回车", selection: $primaryReturn)
                Toggle("文字粘贴后自动回车", isOn: $pressReturnAfterPaste)
            } footer: {
                Text("手机键盘回车只换行，纸飞机传送草稿。自动回车与三指手势始终发送普通回车，不受面板按键设置影响。")
            }
            Section {
                Toggle("同步 Mac 当前会话", isOn: $syncCodexSelection)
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
                ActionPaletteSettings()
                Section("输入与操控") {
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
                }
                Section("设备") {
                    NavigationLink {
                        Form {
                            LinkDiagnostics(client: client)
                            Toggle("连接时屏幕常亮", isOn: $keepAwakeWhileConnected)
                            Toggle("Mac 弹窗快捷提示", isOn: $showDialogPrompts)
                                .accessibilityIdentifier("yunpad.settings.dialogPrompts")
                            Text("云板主界面打开时，显示 Mac 前台弹窗的摘要和可用按钮。点 × 仅忽略手机提示。")
                                .font(.footnote).foregroundStyle(.secondary)
                            reminderSettings
                            Toggle("敏感按键身份确认", isOn: $requireBiometricForSensitiveKeys)
                            Toggle("仅用局域网", isOn: $localNetworkOnly)
                            Text("开启身份确认后，自定义快捷键也需验证。").font(.footnote)
                        }.navigationTitle("连接与安全")
                    } label: { Label("连接与安全", systemImage: "lock.shield") }
                }
                Section {
                    Picker("侧边音量键", selection: hardwareVolumeActionBinding) {
                        Text("默认（调节手机音量）").tag(PadHardwareVolumeAction.off)
                        Text("调节 Mac 音量").tag(PadHardwareVolumeAction.macVolume)
                        Text("触发语音输入").tag(PadHardwareVolumeAction.voiceInput)
                    }
                    .accessibilityIdentifier("yunpad.settings.hardwareVolume")
                } footer: {
                    Text(hardwareVolumeFooter)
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
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showSettings = false } } }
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
                    mainPanel: $layouts.current.panel,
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
            Text("Mac 音量").font(.subheadline.weight(.semibold))

            HStack(spacing: 10) {
                Button {
                    sendMediaKey(.mute)
                } label: {
                    volumeButtonLabel(title: "静音", systemImage: "speaker.slash.fill")
                }
                .buttonStyle(PadPressStyle())
                .panelCard()
                .accessibilityLabel("静音")
                .accessibilityIdentifier("yunpad.volume.mute")

                RepeatableDeckButton(
                    label: volumeButtonLabel(title: "音量 -", systemImage: "speaker.wave.1.fill"),
                    sessionID: client.activeSessionID,
                    sceneIsActive: scenePhase == .active,
                    useCardSurface: true
                ) { originatingSessionID in
                    sendMediaKey(.volumeDown, expectedSessionID: originatingSessionID)
                }
                .accessibilityLabel("音量减小")
                .accessibilityIdentifier("yunpad.volume.down")

                RepeatableDeckButton(
                    label: volumeButtonLabel(title: "音量 +", systemImage: "speaker.wave.3.fill"),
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

            Toggle("使用手机音量键控制", isOn: macVolumeButtonBinding)
                .padding(.horizontal, 16)
                .frame(minHeight: 50)
                .panelCard()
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

    private func archiveThread(_ thread: PadCodexThread) {
        guard isCodex else { return }
        perform(PadDeckButton(id: "archive-chat", title: "归档会话", subtitle: thread.title,
                              systemImage: "archivebox", command: .codexArchive(request: UUID(), thread: thread.id),
                              style: .destructive))
    }

    private func perform(_ button: PadDeckButton) {
        if button.id == "voice-f6", phoneDictation || client.phoneMicrophoneActive {
            client.togglePhoneMicrophone()
            HapticEngine.shared.play(.voiceTrigger)
            return
        }

        guard client.isConnected, client.pendingApprovalRequest == nil, let session = client.activeSessionID, !authenticatingKey else { return }
        authenticationError = nil
        guard client.supportsKeyCode(in: button.command) else {
            authenticationError = "请更新 Mac 端云板以使用此快捷键。"
            return
        }
        guard requireBiometricForSensitiveKeys, button.style == .destructive else {
            if client.send(button.command), button.id != "archive-chat" { HapticEngine.shared.play(hapticPattern(for: button.style)) }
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
            if client.send(button.command), button.id != "archive-chat" { HapticEngine.shared.play(.destructive) }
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

    private func volumeButtonLabel(title: String, systemImage: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: systemImage).actionIcon()
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 68)
        .padding(.vertical, 4)
        .padding(.horizontal, 3)
        .contentShape(Rectangle())
    }

    private func volumeToastSymbol(for toast: HardwareVolumeToast) -> String {
        switch toast {
        case .mediaKey(.volumeUp): "speaker.wave.3.fill"
        case .mediaKey(.volumeDown): "speaker.wave.1.fill"
        case .mediaKey(.mute): "speaker.slash.fill"
        case .macVoice(stopping: false): "mic.fill"
        case .macVoice(stopping: true): "mic.slash.fill"
        case .phoneDictation(stopping: false): "iphone"
        case .phoneDictation(stopping: true): "mic.slash.fill"
        }
    }

    private func volumeToastTitle(for toast: HardwareVolumeToast) -> String {
        switch toast {
        case .mediaKey(.volumeUp): "Mac 音量 +"
        case .mediaKey(.volumeDown): "Mac 音量 -"
        case .mediaKey(.mute): "Mac 静音"
        case .macVoice(stopping: false): "Mac 语音"
        case .macVoice(stopping: true): "结束 Mac 语音"
        case .phoneDictation(stopping: false): "iPhone 麦克风"
        case .phoneDictation(stopping: true): "停止录音"
        }
    }

    private func showVolumeToast(for toast: HardwareVolumeToast) {
        volumeToastTask?.cancel()
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.18)) {
            volumeToast = toast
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

    private func consumePendingExternalActionIfReady() {
        guard let resolved = actionBridge.consumeIfReady(
            isSceneActive: scenePhase == .active,
            isConnected: client.isConnected,
            hasPendingApproval: client.pendingApprovalRequest != nil,
            phoneDictation: phoneDictation
        ) else { return }
        performExternalAction(resolved)
    }

    private func dismissBlockingOverlays(includeScreenCapture: Bool, includeLiveView: Bool) -> Bool {
        let hadModal = showSettings
            || showMore
            || showAppSwitcher
            || showImageRelay
            || chatSession != nil
            || (includeScreenCapture && showScreenCapture)
            || (includeLiveView && showLiveView)
        dismissKeyMenus()
        showSettings = false
        showMore = false
        showAppSwitcher = false
        showImageRelay = false
        chatSession = nil
        editingPanel = false
        editingStrip = false
        if includeScreenCapture { showScreenCapture = false }
        if includeLiveView { showLiveView = false }
        return hadModal
    }

    private func performExternalAction(_ action: PadResolvedExternalAction) {
        switch action {
        case .macVoice:
            if client.phoneMicrophoneActive { client.stopPhoneMicrophone(); return }
            let command: PadCommand = .keyTap(keyCode: .f6, modifiers: [], emitModifierFlagsChanged: false)
            guard client.isConnected,
                  client.pendingApprovalRequest == nil,
                  client.supportsKeyCode(in: command) else { return }
            if client.send(command) {
                HapticEngine.shared.play(.voiceTrigger)
            }
        case .phoneDictation:
            client.togglePhoneMicrophone()
            HapticEngine.shared.play(.voiceTrigger)
        case .returnKey:
            performHero(PadDeckButton(
                id: "return",
                title: currentReturn.displayName,
                subtitle: currentReturn.rawValue,
                systemImage: "return",
                command: currentReturn.command,
                style: .primary
            ))
        case .undo:
            let fallback = PadDeckButton(
                id: "undo-voice",
                title: "撤回",
                subtitle: "⌘Z",
                systemImage: "arrow.uturn.backward",
                command: .keyTap(keyCode: .z, modifiers: [.command], emitModifierFlagsChanged: true),
                style: .destructive
            )
            let button = appProfile.deck.first(where: { $0.id == "undo-voice" }) ?? fallback
            perform(button)
        case .liveView:
            guard !showLiveView else { return }
            let hadModal = dismissBlockingOverlays(includeScreenCapture: true, includeLiveView: false)
            if hadModal {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(250))
                    presentTool(.liveView)
                }
            } else {
                presentTool(.liveView)
            }
        case .screenCapture:
            guard !showScreenCapture else { return }
            let hadModal = dismissBlockingOverlays(includeScreenCapture: false, includeLiveView: true)
            if hadModal {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(250))
                    presentTool(.capture)
                }
            } else {
                presentTool(.capture)
            }
        }
    }

    private var effectiveHardwareVolumeAction: PadHardwareVolumeAction {
        PadHardwareVolumeAction.resolve(
            storedRawValue: hardwareVolumeActionRaw.isEmpty ? nil : hardwareVolumeActionRaw,
            legacyEnabled: hardwareVolumeControl
        )
    }

    private func setHardwareVolumeAction(_ action: PadHardwareVolumeAction) {
        hardwareVolumeActionRaw = action.rawValue
        hardwareVolumeControl = (action == .macVolume)
    }

    private var hardwareVolumeActionBinding: Binding<PadHardwareVolumeAction> {
        Binding(
            get: { effectiveHardwareVolumeAction },
            set: { setHardwareVolumeAction($0) }
        )
    }

    private var macVolumeButtonBinding: Binding<Bool> {
        Binding(
            get: { effectiveHardwareVolumeAction == .macVolume },
            set: { setHardwareVolumeAction($0 ? .macVolume : .off) }
        )
    }

    private var hardwareVolumeFooter: String {
        switch effectiveHardwareVolumeAction {
        case .off:
            "默认保持 iPhone 原生音量键行为。如需零系统配置盲按触发语音，可切换为「触发语音输入」。"
        case .macVolume:
            "在云板前台且已连接 Mac 时，按侧边音量键调节 Mac 音量；切到后台、断开连接或输入文字时自动恢复手机原音量。"
        case .voiceInput:
            phoneDictation
                ? "在云板前台且已连接 Mac 时，按任意侧边音量键使用 iPhone 麦克风开始或结束 Mac 听写；切到后台、断开连接或输入文字时自动恢复手机原音量。"
                : "在云板前台且已连接 Mac 时，按任意侧边音量键向 Mac 发送 F6 开始或结束语音输入；切到后台、断开连接或输入文字时自动恢复手机原音量。"
        }
    }

    private func syncFocusNavigation() {
        let shouldRun = !keysOnly && padMode == .focus
            && scenePhase == .active
            && client.isConnected
            && client.supportsFocusNavigation
            && client.pendingApprovalRequest == nil
            && !showScreenCapture
            && !showLiveView
        let activeSession = client.activeSessionID

        if shouldRun, let activeSession {
            guard focusNavActiveSessionID != activeSession else { return }
            focusNavActiveSessionID = activeSession
            client.startFocusNavigation()
        } else if focusNavActiveSessionID != nil {
            focusNavActiveSessionID = nil
            client.stopFocusNavigation()
        }
    }

    private func syncHardwareVolumeMonitoring() {
        let mode = effectiveHardwareVolumeAction
        let baseReady = mode != .off
            && scenePhase == .active
            && client.isConnected
            && client.pendingApprovalRequest == nil
            && !isInputFocused
            && !showScreenCapture
            && !showLiveView
        let shouldMonitor = switch mode {
        case .off:
            false
        case .macVolume:
            baseReady && client.supportsMediaKeys
        case .voiceInput:
            baseReady
        }
        volumeController.update(active: shouldMonitor, sessionID: client.activeSessionID) { [weak client = client] sessionID, key in
            guard let client,
                  client.activeSessionID == sessionID,
                  client.isConnected,
                  client.pendingApprovalRequest == nil else { return }
            switch mode {
            case .off:
                return
            case .macVolume:
                guard client.supportsMediaKeys else { return }
                if client.send(.mediaKey(key)) {
                    HapticEngine.shared.play(.caretTick)
                    showVolumeToast(for: .mediaKey(key))
                }
            case .voiceInput:
                guard volumeVoiceGate.shouldTrigger(now: ProcessInfo.processInfo.systemUptime) else { return }
                if client.usesPhoneMicrophone(preferred: phoneDictation) {
                    let stopping = client.phoneMicrophoneActive
                    dismissKeyMenus()
                    HapticEngine.shared.play(.voiceTrigger)
                    showVolumeToast(for: .phoneDictation(stopping: stopping))
                    client.togglePhoneMicrophone()
                } else {
                    let command: PadCommand = .keyTap(keyCode: .f6, modifiers: [], emitModifierFlagsChanged: false)
                    guard client.supportsKeyCode(in: command) else { return }
                    let stopping = client.voiceInputActive
                    if client.send(command) {
                        HapticEngine.shared.play(.voiceTrigger)
                        showVolumeToast(for: .macVoice(stopping: stopping))
                    }
                }
            }
        }
    }

    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = (scenePhase == .active) && keepAwakeWhileConnected && client.isConnected
    }

}

private extension PadDraftSubmissionController {
    func relay(to client: PadLANClient, autoReturn: Bool = false, clipboardText: String? = nil) {
        guard let sessionID = client.activeSessionID, client.isConnected,
              client.pendingApprovalRequest == nil,
              let submission = beginSubmission(sessionID: sessionID, clipboardText: clipboardText) else { return }
        client.sendPasteText(
            requestID: submission.requestID,
            sessionID: sessionID,
            text: submission.text,
            pressReturnAfter: clipboardText == nil && autoReturn
        ) { ok, message in
            guard self.completeSubmission(requestID: submission.requestID, sessionID: sessionID,
                                          ok: ok, message: message) else { return }
            HapticEngine.shared.play(ok ? .click : .destructive)
        }
    }
}

struct RelayReturnToggle: View {
    @Binding var pressReturnAfterPaste: Bool

    var body: some View {
        Toggle(isOn: $pressReturnAfterPaste) {
            HStack(spacing: 5) {
                Image(systemName: pressReturnAfterPaste ? "return" : "doc.on.clipboard")
                    .contentTransition(.symbolEffect(.replace))
                Text(pressReturnAfterPaste ? "粘贴并回车" : "仅粘贴")
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 6)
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
}

struct ClipboardRelayButton: View {
    let client: PadLANClient
    let controller: PadDraftSubmissionController

    var body: some View {
        Button {
            guard let session = client.activeSessionID else { return }
            let text = UIPasteboard.general.string ?? ""
            guard client.activeSessionID == session else { return }
            controller.relay(to: client, clipboardText: text)
        } label: {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 18, weight: .medium))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Circle())
        }
        .relayButton()
        .disabled(!client.isConnected || controller.isSending || client.pendingApprovalRequest != nil)
        .accessibilityLabel("发送手机剪贴板文字到 Mac")
        .accessibilityHint("直接粘贴，不回车，保留草稿")
        .accessibilityIdentifier("yunpad.sendClipboard")
    }
}

struct DraftSendButton: View {
    let client: PadLANClient
    let controller: PadDraftSubmissionController
    let autoReturn: Bool

    var body: some View {
        let enabled = client.isConnected && client.pendingApprovalRequest == nil
            && !controller.isSending && controller.hasSendableDraft
        Button {
            controller.relay(to: client, autoReturn: autoReturn)
        } label: {
            Group {
                if controller.isSending {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .overlay(alignment: .bottomTrailing) {
                            if autoReturn {
                                Image(systemName: "return").font(.caption2.bold()).offset(x: 5, y: 5)
                            }
                        }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .relayButton(prominent: true)
        .tint(Color.accentColor)
        .disabled(!enabled)
        .accessibilityLabel(autoReturn ? "粘贴到 Mac 并回车" : "仅粘贴到 Mac")
    }
}

@MainActor
private struct RepeatableDeckButton<Label: View>: View {
    let label: Label
    let sessionID: UUID?
    let sceneIsActive: Bool
    var firesOnPress: Bool = false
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
                                        controller.pressBegan(sessionID: sessionID, inBounds: inside && sceneIsActive,
                                                              firesOnPress: firesOnPress, action: action)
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
            content.panelCard()
        } else {
            content.keySurface()
        }
    }
}

private struct DialogPromptCard: View {
    let prompt: PadDialogPrompt
    let appName: String
    let icon: UIImage?
    let ignore: () -> Void
    let respond: (PadDialogAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if let icon {
                    Image(uiImage: icon).resizable().frame(width: 26, height: 26).accessibilityHidden(true)
                } else {
                    Image(systemName: "macwindow").foregroundStyle(.secondary)
                }
                Text(appName).font(.headline).lineLimit(1)
                Spacer(minLength: 0)
                Button(action: ignore) {
                    Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("忽略这条提示")
                .accessibilityHint("保留 Mac 上的弹窗")
                .accessibilityIdentifier("yunpad.dialog.ignore")
            }
            Text(prompt.summary ?? "请先查看 Mac 上的提示，再选择操作。")
                .font(.subheadline).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                if let cancel = prompt.cancel {
                    Button { respond(.cancel) } label: { caption(cancel) }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("yunpad.dialog.cancel")
                }
                if let confirm = prompt.confirm {
                    Button { respond(.confirm) } label: { caption(confirm) }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("yunpad.dialog.confirm")
                }
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .frame(maxWidth: 440)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.16), radius: 12, y: 5)
        .accessibilityElement(children: .contain)
    }

    private func caption(_ label: String) -> some View {
        Text(label).font(.body.weight(.medium)).lineLimit(2)
            .frame(maxWidth: .infinity, minHeight: 32)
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
                    "轻点 ← 或 → 向 Mac 前台应用发送方向键。在支持方向键翻页的图片预览中，可切换上一张或下一张。",
                    "横滑快捷栏，轻点「切换应用」返回上一个应用；轻点顶部应用名或长按「切换应用」可打开运行中的应用列表并直接切换。「上一标签」和「下一标签」默认发送 ⌃⇧Tab 和 ⌃Tab，Codex 可能切换标签或会话。",
                    "在 Paseo 中，「上一会话」和「下一会话」按左侧工作区顺序切换。「上一标签」和「下一标签」只切换当前窗格内的标签，只有一个标签时画面不变。「最近会话」切回上次使用的工作区。",
                    "在 Codex 中，点「聚焦输入」将光标移回当前会话输入框，保留草稿。点会话标题选择项目和会话。「上一个」「下一个」按项目列表顺序切换，到首尾停止。「切回」在最近两个会话间切换。「待处理会话」跳到下一个需要关注的会话。在「设置 → 自定义快捷键 → 添加 Codex 会话快捷键」可添加会话 1 至 9。",
                    "点右上角主机按钮旁的布局图标，进入「布局库」可分别设置 Codex、Paseo 和 Antigravity 的自动切换。离开这些应用后恢复手选布局。Codex 前台时，点「新建会话」发送 ⌘N，工作目录由 Codex 决定。",
                    "在布局菜单中点「编辑主面板」，直接按住主面板按键拖动排序，点减号移除，点末尾的「添加」补回，最后点「完成」保存。长按「更多功能」中的快捷操作可以直接固定到主面板。",
                    "打开「更多功能」点「编辑」，拖动右侧手柄排序，点眼睛隐藏或显示，点「完成」保存。这里的排列独立于主面板。",
                    "在设置的自定义快捷键中添加、修改、排序或删除按钮。Skydive 预设只发送 ⌘D，需要先在 Mac 上配置对应快捷键。"
                ])
                topic("移动、点击和拖拽", "hand.tap", [
                    "在「更多功能 → 编辑」点图钉选择右上角显示的工具，拖动手柄排序。所有工具都可以收起。",
                    "拖动触控板下边缘的短条放大或缩小，分栏时拖动右边缘。双击短条恢复默认大小。",
                    "指针模式下，单指滑动移动，轻点左键。快速点两次，第二次按住滑动即可拖拽，抬手释放。",
                    "双指同时轻点或静止按住约 0.18 秒触发右键。双指直接滑动可滚动页面，也可从触控板左右两侧的箭头处单指上下滑动。落指时滚动区会高亮，开始滚动时会轻震一次。三指轻点默认发送中键。",
                    "编辑文字时切换到光标模式。单指移动插入点，双指按词跳转。"
                ])
                topic("无障碍焦点切换", "viewfinder", [
                    "在触控板左上角切换到「焦点」模式，Mac 会按需扫描当前前台窗口的可操作控件（有弹窗时优先扫描弹窗），并在屏幕上显示不抢焦点的悬浮高亮框；弹窗出现或窗口移动时会自动跟随刷新。",
                    "轻点或按住四向方向键（或在面板内轻扫）可按屏幕位置跳转焦点，到达边缘会有轻震提示；顶部胶囊同步显示当前控件类型、名称和序号，点中央「点击 / 聚焦」即可触发。",
                    "点底栏「输入框」可在任意应用中直接跳到并聚焦主输入框，再次点击可在多个输入框间循环；底栏的「上一个 / 下一个」也支持长按连跳。",
                    "切回指针/光标、在 Mac 菜单栏点「停止焦点」、退到后台或断开连接后，高亮框与窗口监听会立即关闭，不留后台开销。"
                ])
                topic("粘贴手机图片", "photo", [
                    "先在 Mac 上点入支持图片的输入框。点手机输入栏左侧的「＋」按钮，点「拍照」拍摄并使用照片，无需保存到相册。也可以从相册选一张照片，或点「粘贴」读取手机剪贴板里的图片。",
                    "要发送 PDF、Word 等附件，点「选文件」，一次可选择一个不超过 20 MiB 的文件。",
                    "核对预览和目标应用后点「粘贴到…」。图片可能会压缩，始终不会自动回车。请在 Mac 上确认附件后再发送。"
                ])
                topic("看屏时操作弹窗", "return", [
                    "蓝色回车键确认默认选项。点 Tab 切换焦点，再点「空格」按下聚焦的按钮。焦点在输入框时会输入空格。",
                    "全屏时点蓝色回车箭头确认，手指图标发送空格。「…」里可切换焦点、旋转或铺满画面。",
                    "点相机框图标截取 Mac 屏幕，关闭截屏后回到看屏。窄屏全屏时可在「…」中找到截屏。"
                ])
                topic("远程截屏与标注", "camera.viewfinder", [
                    "轻点「更多功能」里的「截屏」即可把 Mac 当前屏幕定格到手机上。轻点任意窗口自动套框，拖动四角精裁，双指放大看清小字。",
                    "切换到「圈画」可直接在手机上画红圈标注。点「粘贴到…」会在 Mac 端以原始清晰度合成并自动粘贴，也可复制、识别文字或分享到手机。",
                    "如果 Mac 尚未授予「屏幕录制」权限，会自动切换为两点框选模式：轻点或按侧边音量键钉住起点，接力滑动后再轻点拍下。"
                ])
                topic("语音输入和文字直传", "mic", [
                    "先在 Mac 点入目标输入框。想先检查文字，点云板「输入文字」，再点 iPhone 系统键盘上的麦克风。结束听写后核对草稿，点纸飞机传送。手机键盘回车只换行。此方式无需微信输入法。",
                    "用 Mac 系统听写时，可在 Mac「系统设置 → 键盘 → 听写」设置组合键，再到云板「设置 → 自定义快捷键」添加相同组合键。点新建的快捷键，等 Mac 提示后再说，再点一次结束。",
                    "语音按钮默认发送 F6，长按可切换麦克风。使用 Mac 微信输入法时，将「启动语音输入」设为单按 F6 并开启全局快捷键。等 Mac 出现听写提示再说，说完再点一次，确认文字上屏后再回车。检测到微信输入法正在听写时，即使选了手机麦克风，也可点「停止 Mac 听写」。结束后再点即可用手机收音。",
                    fnConflictHint,
                    "复制手机文字后，点输入框左侧剪贴板图标直接粘贴，不自动回车，也不影响草稿。沉浸式看屏时点悬浮键盘即可打开输入栏。",
                    "手机收音需 macOS 14.2 或更高版本。在 Mac「隐私与安全性 → 录屏与系统录音 → 仅系统录音」添加微信输入法并重启输入法。此权限也允许它录制其他应用的声音。在 Mac 云板菜单点「配置 iPhone 麦克风」，再到微信输入法「语音输入」选择「云板 iPhone 麦克风」。声音加密传给 Mac，单次最长 5 分钟。「停止录音」表示手机已开始收音，请等 Mac 听写就绪再说。",
                    "默认仅粘贴，不自动回车；需要粘贴后立即提交时，可点输入框上方的「仅粘贴」切换到「粘贴并回车」。未收到 Mac 成功回执时，草稿会保留，请先确认 Mac 上是否已粘贴。",
                    "可在「设置 → 侧边音量键」选择「触发语音输入」，无需系统配置即可在云板前台盲按触发语音；也可在「设置 → 语音、回车与文字 → 操作按钮与快捷指令」配置操作按钮或快捷指令。"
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
                    "在「设置 → 侧边音量键」选择「调节 Mac 音量」或在更多功能中开启「使用手机音量键控制」后，云板前台且已连接 Mac 时按手机侧边音量键会调节 Mac 音量；切到后台、断开连接或输入文字时会自动恢复手机原音量。"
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
    if model.contains("macbook") { return "macbook" }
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
            if client.voiceInputActive && !client.phoneMicrophoneActive {
                Button("停止 Mac 听写") {
                    client.microphoneError = nil
                    guard client.voiceInputActive, !client.phoneMicrophoneActive else { return }
                    client.togglePhoneMicrophone()
                }
                Button("取消", role: .cancel) { client.microphoneError = nil }
            } else {
                Button("好") { client.microphoneError = nil }
            }
        } message: {
            Text(client.microphoneError ?? "")
        }
    }
}

struct HorizontalArrowKeys: View {
    let client: PadLANClient

    var body: some View {
        HStack(spacing: 0) {
            arrow(.leftArrow)
            arrow(.rightArrow)
        }
        .overlay { Rectangle().fill(.separator).frame(width: 0.5, height: 18).allowsHitTesting(false) }
        .buttonStyle(.plain)
        .disabled(!client.isConnected || client.pendingApprovalRequest != nil)
    }

    private func arrow(_ key: PadKeyCode) -> some View {
        let left = key == .leftArrow
        let session = client.activeSessionID
        return Button {
            guard let session, session == client.activeSessionID, client.isConnected,
                  client.pendingApprovalRequest == nil else { return }
            if client.send(.keyTap(keyCode: key, modifiers: [], emitModifierFlagsChanged: false)) {
                HapticEngine.shared.play(.keyTap)
            }
        } label: {
            Image(systemName: left ? "arrow.left" : "arrow.right")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(left ? "向左键" : "向右键")
        .accessibilityHint("发送到 Mac 前台应用，可用于切换图片")
        .accessibilityIdentifier(left ? "yunpad.arrow.left" : "yunpad.arrow.right")
    }
}
