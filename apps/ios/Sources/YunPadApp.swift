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

struct ContentView: View {
    @Environment(\.scenePhase) var scenePhase
    @FocusState var isInputFocused: Bool
    let reminders = BluetoothReminders.shared
    @State var client = PadLANClient(clientName: UIDevice.current.name)
    @State var draftController = PadDraftSubmissionController()
    @AppStorage("yunpad.pressReturnAfterPaste") var pressReturnAfterPaste = false
    @AppStorage("yunpad.keepAwake") var keepAwakeWhileConnected = true
    @State var pendingTool: (tool: PadTouchpadTool, session: UUID)?
    @AppStorage("yunpad.airMouseSpeed") var airMouseSpeed = 1.0
    @State private var airMouse = AirMouseController()
    @State private var volumeController = HardwareVolumeController()
    @AppStorage("yunpad.padHeightExpansion") var heightExpansion = 0.0
    @AppStorage("yunpad.padWidthExpansion") var widthExpansion = 0.0
    @GestureState private var resizeOffset: CGFloat = 0
    @State private var dockHeight: CGFloat = 0
    @State var touchpadHandle = TouchpadHandle()
    @AppStorage("yunpad.codingGestures") var codingGestures = false
    @AppStorage("yunpad.hardwareVolumeControl") private var hardwareVolumeControl = false
    @AppStorage(PadHardwareVolumeAction.storageKey) private var hardwareVolumeActionRaw = ""
    @State private var volumeVoiceGate = PadVolumeVoiceTriggerGate()
    @AppStorage(PadActionButtonAction.storageKey) var actionButtonAction = PadActionButtonAction.voice
    private let actionBridge = YunPadActionBridge.shared
    @State private var attachment = ImageRelay.Presentation()
    @State private var sleepRequest: (button: PadDeckButton, session: UUID)?
    @State private var confirmSleep = false
    @State var showMore = false
    @State var archiveSucceeded = false
    @State private var archiveCandidate: PadCodexThread?
    @State private var chatSession: ChatSession?
    @State private var pendingChatView: UUID?
    private struct ChatSession: Identifiable { let id: UUID }
    @State private var showScreenCapture = false
    @State private var showLiveView = false
    @State private var showAppSwitcher = false
    @State var showSettings = false
    @State var showReturnChoices = false
    @State var returnSession: UUID?
    @State var returnApp: String?
    @State private var activeSecondaryButtonID: String?
    @State private var secondarySession: UUID?
    @State private var secondaryApp: String?
    @AppStorage("yunpad.phoneMicrophone") var phoneDictation = false
    @AppStorage("yunpad.queueShortcut") var queueShortcut = PadQueueShortcut.enter
    @AppStorage("yunpad.primaryReturn") var primaryReturn = PadQueueShortcut.enter
    @AppStorage("yunpad.codexReturn") var codexReturn = PadQueueShortcut.enter
    @AppStorage("yunpad.overrideCodexReturn") var overrideCodexReturn = false
    @State private var editingPanel = false
    @State private var panelDraft = PadMainPanel()
    @AppStorage("yunpad.syncCodexSelection") var syncCodexSelection = true
    @AppStorage("yunpad.autoCodexLayout") private var autoCodexLayout = true
    @State private var editingStrip = false
    @AppStorage("yunpad.autoPaseoLayout") private var autoPaseoLayout = true
    @AppStorage("yunpad.autoAntigravityLayout") private var autoAntigravityLayout = true
    @State private var lastLayoutActivation: PadLayouts.Preset?
    @State var layouts: PadLayouts = {
        var saved = PadLayouts.load(defaultName: "默认")
        saved.installLibrary()
        return saved
    }()
    @AppStorage("yunpad.shortcuts") var shortcutData = Data()
    @State var showVoiceChoices = false
    @State private var showConnectionStatus = false
    @State private var showHosts = false
    @State private var layoutHostID: UUID?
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
    @State var shortcuts = Self.initialShortcuts
    @State private var appIcon: UIImage?
    @AppStorage(PadMinimalStyle.enabledStorageKey) var minimalMode = false
    @AppStorage(PadMinimalStyle.styleStorageKey) var minimalStyle = PadMinimalStyle.touchpad
    @AppStorage(PadMinimalStyle.touchpadHeightRatioStorageKey) var minimalTouchpadHeightRatio = PadMinimalStyle.defaultTouchpadHeightRatio
    @AppStorage(PadMinimalStyle.touchpadWidthRatioStorageKey) var minimalTouchpadWidthRatio = 0.0
    @GestureState var minimalResizeOffset: CGFloat = 0
    @State var minimalUtilities = PadMinimalUtilities.load()
    @State var showMinimalInput = false
    @GestureState var minimalVoicePressed = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    private var appProfile: PadAppProfile {
        PadAppProfile.resolve(
            frontmostAppName: client.hostFrontmostApp,
            bundleIdentifier: client.hostFrontmostBundleID
        )
    }

    var currentReturn: PadQueueShortcut {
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
        guard !minimalMode, !editingPanel, !editingStrip, !showMore, !showSettings, !showAppSwitcher else { return .paused }
        guard client.isConnected else { return .following(nil) }
        guard let preset = PadLayouts.Preset(kind: appProfile.kind) else { return .following(nil) }
        return .following(automaticLayout(preset).wrappedValue ? preset : nil)
    }

    @AppStorage("yunpad.showDialogPrompts") var showDialogPrompts = true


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
    var isWindowsHost: Bool { PadActionVisuals.isWindowsBundleID(client.hostFrontmostBundleID) }
    @AppStorage("yunpad.keysOnly") private var keysOnly = false
    @State private var padMode = PadTouchpadMode.pointer
    @State private var focusNavActiveSessionID: UUID?
    @State private var isCaretSelecting = false
    @State var authenticationError: String?
    @State private var authenticatingKey = false
    @AppStorage("yunpad.requireBiometricForSensitiveKeys") var requireBiometricForSensitiveKeys = false
    @AppStorage("yunpad.naturalScroll") var naturalScroll = true
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @Environment(\.verticalSizeClass) var verticalSizeClass
    @Environment(\.colorScheme) var colorScheme

    var isTerminal: Bool { appProfile.isTerminal }

    var activeDeck: [PadDeckButton] {
        appProfile.deck + [PadDeckProfile.copy, PadDeckProfile.paste,
             PadDeckButton(id: "shift-return", title: "Shift + 回车", subtitle: "⇧↩",
                           systemImage: "return", command: PadQueueShortcut.shiftEnter.command)]
    }

    private func standardBody(proxy: GeometryProxy, split: Bool) -> some View {
        let metrics = PanelMetrics(size: proxy.size, split: split, editing: isInputFocused)
        let defaultWidth = min(424, proxy.size.width * 0.49)
        let defaultHeight = min(dockHeight > 0 ? dockHeight : (metrics.compact ? 240 : 300),
                                max(60, proxy.size.height - (metrics.compact ? 220 : 270)))
        let travel = keysOnly ? 0 : max(0, split ? defaultWidth - 288 : defaultHeight - 64)
        let saved = split ? widthExpansion : heightExpansion
        let expansion = editingPanel ? 0 : min(travel, max(0, saved * travel + resizeOffset))
        let layout = split ? AnyLayout(HStackLayout(spacing: metrics.margin))
                           : AnyLayout(VStackLayout(spacing: metrics.gap))
        return layout {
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, metrics.margin)
        .padding(.vertical, metrics.gap - 2)
    }

    var body: some View {
        withControlObservers(
            withLayoutAndSessionObservers(
                withSheets(mainStage)
            )
        )
    }

    private var mainStage: some View {
        GeometryReader { proxy in
            let split = proxy.size.width >= 640 && !dynamicTypeSize.isAccessibilitySize
            Group {
                if minimalMode {
                    minimalBody(proxy: proxy, split: split)
                } else {
                    standardBody(proxy: proxy, split: split)
                }
            }
            .onChange(of: split) { dismissKeyMenus() }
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
            } else if minimalMode {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("设置")
                        .accessibilityIdentifier("yunpad.settings")
                }
                ToolbarItem(placement: .principal) { connectionBar }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    minimalStyleToggleButton
                    minimalExitButton
                }
            } else {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("设置")
                        .accessibilityIdentifier("yunpad.settings")
                }
                ToolbarItem(placement: .principal) { connectionBar }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    LayoutMenu(layouts: $layouts, client: client, automaticLayout: automaticLayout, editing: $editingStrip, editPanel: beginPanelEditing, enterMinimalMode: {
                        HapticEngine.shared.play(.click)
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
                            editingPanel = false
                            editingStrip = false
                            minimalMode = true
                        }
                    }, chips: stripChips)
                    hostMenu
                }
            }
        }
    }

    private func withSheets<V: View>(_ content: V) -> some View {
        content
            .sheet(isPresented: $showHosts) {
                HostPicker(client: client, layoutName: layouts.current.name, select: selectHost,
                           disconnect: disconnectHost)
                    .presentationDetents([.medium, .large])
            }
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
            .sheet(isPresented: $showSettings) { settings }
            .fullScreenCover(isPresented: $showScreenCapture) { ScreenCaptureStudio(client: client, showAirMouse: layouts.current.tools.visible.contains(PadTouchpadTool.airMouse.rawValue)) }
            .fullScreenCover(isPresented: $showLiveView) {
                LiveScreenView(client: client, naturalScroll: naturalScroll, phoneDictation: phoneDictation,
                               showAirMouse: layouts.current.tools.visible.contains(PadTouchpadTool.airMouse.rawValue))
            }
            .sheet(isPresented: $showMore, onDismiss: {
                if sleepRequest != nil { confirmSleep = true }
                defer { pendingTool = nil }
                if let pendingTool, pendingTool.session == client.activeSessionID {
                    presentTool(pendingTool.tool)
                }
            }) {
                moreFunctions
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
            .alert("让 \(connectedHostName ?? "Mac") 进入睡眠？", isPresented: $confirmSleep) {
                Button("取消", role: .cancel) { sleepRequest = nil }
                Button("睡眠", role: .destructive) {
                    defer { sleepRequest = nil }
                    guard let request = sleepRequest, request.session == client.activeSessionID else { return }
                    perform(request.button, sleepConfirmed: true)
                }
            } message: {
                Text("整机睡眠会暂停运行中的任务，云板连接可能断开。只想关闭显示器，请选「熄屏」。")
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
            .microphoneAlert(client, enabled: !showLiveView)
    }

    private func withLayoutAndSessionObservers<V: View>(_ content: V) -> some View {
        content
            .onChange(of: client.hostFrontmostBundleID) {
                showReturnChoices = false
                activeSecondaryButtonID = nil
            }
            .onChange(of: client.layoutHostID, initial: true) { _, id in
                guard layoutHostID != id else { return }
                // Never apply a draft or temporary foreground preset to another Mac.
                editingPanel = false
                editingStrip = false
                showMore = false
                showSettings = false
                layoutHostID = id
                var restored = PadLayouts.load(defaultName: "默认", hostID: id)
                restored.installLibrary()
                lastLayoutActivation = nil
                if case .following(let preset) = layoutActivation {
                    restored.activate(preset)
                    lastLayoutActivation = preset
                }
                layouts = restored
            }
            .onChange(of: layoutActivation, initial: true) { _, activation in
                guard case .following(let active) = activation, active != lastLayoutActivation else { return }
                lastLayoutActivation = active
                layouts.activate(active)
            }
            .onChange(of: layouts) { _, value in value.save(hostID: layoutHostID) }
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
                    showHosts = false
                    dismissKeyMenus()
                    chatSession = nil
                    showMore = false
                    attachment = .init()
                    showScreenCapture = false
                    showLiveView = false
                    showAppSwitcher = false
                    showSettings = false
                    editingPanel = false
                    airMouse.stop()
                    isInputFocused = false
                    showMinimalInput = false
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
                        iconPNG: iconData,
                        voiceInput: env["YUNPAD_PREVIEW_VOICE_NAME"].map {
                            PadVoiceInput(name: $0, shortcut: env["YUNPAD_PREVIEW_VOICE_SHORTCUT"],
                                iconPNG: env["YUNPAD_PREVIEW_VOICE_ICON_BASE64"].flatMap { Data(base64Encoded: $0) })
                        }
                    )
                    updateIdleTimer()
                    if let popover = env["YUNPAD_PREVIEW_POPOVER"], !popover.isEmpty {
                        try? await Task.sleep(for: .milliseconds(450))
                        if popover == "return" {
                            openReturnChoices()
                        } else if popover == "voice" {
                            showVoiceChoices = true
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
    }

    private func withControlObservers<V: View>(_ content: V) -> some View {
        withPreferenceObservers(
            content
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
                    sleepRequest = nil
                    confirmSleep = false
                    dismissKeyMenus()
                    authenticationError = nil
                    isCaretSelecting = false
                    showMinimalInput = false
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
        )
    }

    private func withPreferenceObservers<V: View>(_ content: V) -> some View {
        content
            .onChange(of: keysOnly) {
                airMouse.stop()
                dismissKeyMenus()
                syncFocusNavigation()
            }
            .onChange(of: padMode) { _, _ in
                syncFocusNavigation()
            }
            .onChange(of: isInputFocused) { _, focused in
                syncHardwareVolumeMonitoring()
                if !focused && minimalMode && !attachment.isPresented && draftController.draftText.isEmpty {
                    showMinimalInput = false
                }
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
            .onChange(of: client.phoneMicrophoneActive) { _, active in
                if !active { volumeController.stop(); syncHardwareVolumeMonitoring() }
            }
            .onChange(of: phoneDictation) { _, _ in
                client.stopPhoneMicrophone()
                syncHardwareVolumeMonitoring()
            }
            .onChange(of: keepAwakeWhileConnected) { _, _ in
                updateIdleTimer()
            }
            .onChange(of: pressReturnAfterPaste) { _, _ in
                HapticEngine.shared.play(.caretTick)
            }
            .onChange(of: minimalMode) { _, _ in
                airMouse.stop()
                touchpadHandle.reset()
                dismissKeyMenus()
                showMinimalInput = false
                isInputFocused = false
                editingPanel = false
                editingStrip = false
                syncFocusNavigation()
                syncHardwareVolumeMonitoring()
            }
            .onChange(of: minimalStyle) { _, _ in
                airMouse.stop()
                touchpadHandle.reset()
                dismissKeyMenus()
            }
            .onChange(of: minimalUtilities) { _, value in value.save() }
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

    @ViewBuilder var inlineNotice: some View {
        let error = authenticationError ?? client.wakeError ?? draftController.errorMessage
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

    var sideGripWidth: CGFloat { 32 }

    private var shortcutGrid: some View {
        let actions = QuickAction.catalog(deck: activeDeck, terminal: isTerminal, extended: client.supportsExtendedKeys,
                                          connected: client.isConnected, wakeDisplay: client.canWakeMac, sleepControl: client.supportsSleepControl,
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
                    QuickActionGrid(ids: ids) { id in
                        if let item = catalog[id] {
                            deckButtonView(item, height: accessible ? 84 : 62, hero: false)
                                .disabled(!item.supported || client.pendingApprovalRequest != nil)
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

    @ViewBuilder var volumeToastOverlay: some View {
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

    private func touchpad(reserveGrip: Bool, reserveSideGrip: Bool) -> some View {
        Group {
            if keysOnly && client.isConnected {
                shortcutGrid
            } else {
                touchpadSurface(reserveGrip: reserveGrip, reserveSideGrip: reserveSideGrip)
            }
        }
        .overlay(alignment: .top) {
            volumeToastOverlay
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.28), value: client.isConnected)
        .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: client.connectionState)
        .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: client.discoveredHosts.map(\.id))
    }

    func touchpadSurface(reserveGrip: Bool, reserveSideGrip: Bool, minimal: Bool = false) -> some View {
        let session = client.isConnected && scenePhase == .active && client.pendingApprovalRequest == nil
            ? client.activeSessionID : nil
        let dark = colorScheme == .dark
        return TouchpadSurface(
            mode: minimal ? .pointer : padMode,
            isCaretSelecting: minimal ? false : isCaretSelecting,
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
        .allowsHitTesting(minimal || padMode != .focus)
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
            if !minimal && client.isConnected {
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
                    onConnectHost: { selectHost(.connect($0)) },
                    onRetry: { client.retryDiscovery() },
                    onDisconnect: disconnectHost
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
                onConnectHost: { selectHost(.connect($0)) },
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

    func disconnectHost() {
        touchpadHandle.reset()
        if reminders.enabled { reminders.disable(client) }
        client.disconnect()
    }

    func selectHost(_ target: HostSelection) {
        guard client.pendingApprovalRequest == nil else { return }
        touchpadHandle.reset()
        let name = switch target {
        case .connect(let host): host.name
        case .connectSaved(let host): host.name
        case let .connectDirect(host, port, name): name ?? "\(host):\(port)"
        case .wake(let host): host.name
        }
        if reminders.enabled, name != client.lastConnectedHostName { reminders.disable(client) }
        showHosts = false
        switch target {
        case .connect(let host): client.connect(to: host)
        case .connectSaved(let host): client.connect(toSaved: host)
        case let .connectDirect(host, port, name): client.connectDirect(host: host, port: port, displayName: name)
        case .wake(let host): client.wakeAndConnect(to: host)
        }
    }

    private var hostMenu: some View {
        Menu {
            if let connectedHostName {
                Label(connectedHostName, systemImage: "checkmark")
                if let app = client.hostFrontmostApp {
                    Label("前台应用 · " + app, systemImage: "app.dashed")
                        .accessibilityIdentifier("yunpad.hostMenu.frontmostApp")
                }
            }
            if client.savedHosts.contains(where: { $0.name != connectedHostName }) {
                Section("快速切换") {
                    ForEach(client.savedHosts) { host in
                        if host.name != connectedHostName {
                            if let live = client.discoveredHosts.first(where: { $0.name == host.name }) {
                                Button(host.name, systemImage: hostSymbol(host.name, isWindows: host.isWindows || live.isWindows)) { selectHost(.connect(live)) }
                            } else if host.isDirect {
                                Button(host.name, systemImage: "cable.connector.horizontal") { selectHost(.connectSaved(host)) }
                            } else {
                                Button("唤醒并连接 \(host.name)", systemImage: "sun.max") { selectHost(.wake(host)) }
                            }
                        }
                    }
                }
            }
            Button("所有设备", systemImage: "desktopcomputer") { showHosts = true }
            Button("重新搜索电脑", systemImage: "arrow.clockwise") {
                HapticEngine.shared.play(.caretTick)
                client.retryDiscovery()
            }
            if client.activeSessionID != nil || client.wakeAttempt != nil {
                Button("断开连接", systemImage: "xmark.circle", role: .destructive, action: disconnectHost)
            }
        } label: {
            Label(connectedHostName ?? "连接电脑", systemImage: hostSymbol(connectedHostName ?? "", isWindows: client.isConnectedHostWindows))
                .labelStyle(.iconOnly)
        } primaryAction: {
            showHosts = true
        }
        .accessibilityHint("轻点查看所有设备，长按快速切换常用电脑")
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

    func inputRelayBar(spacing: CGFloat) -> some View {
        let hasDraft = !draftController.draftText.isEmpty
        return HStack(spacing: spacing) {
            ImageRelay(client: client, presentation: $attachment) {
                isInputFocused = false
            }
            .disabled(draftController.isSending || client.pendingApprovalRequest != nil)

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

    var panelActions: [QuickAction] {
        QuickAction.mainPanel(deck: activeDeck, terminal: isTerminal, extended: client.supportsExtendedKeys,
                              connected: client.isConnected, wakeDisplay: client.canWakeMac, sleepControl: client.supportsSleepControl,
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
                            voiceTitle: phoneDictation ? "手机麦克风" : (client.voiceInput?.name ?? "语音输入"), returnTitle: currentReturn.displayName,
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
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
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
        PadActionVisuals.stripSymbol(for: item.id)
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
            Text(PadActionVisuals.adaptedLegend(item.legend, isWindows: isWindowsHost)).font(.caption2).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .frame(minWidth: width, maxWidth: 164, minHeight: 44)
        .padding(.vertical, 2)
        .padding(.horizontal, 6)
        .shortcutSurface()
    }

    func heroTitle(_ button: PadDeckButton) -> String {
        if button.id == "voice-f6" {
            if client.phoneMicrophoneActive { return client.phoneMicrophoneRecording ? "停止录音" : "取消连接" }
            if client.voiceInputActive { return "停止 Mac 听写" }
            return phoneDictation ? "手机麦克风" : (client.voiceInput?.name ?? "语音输入")
        }
        return currentReturn.displayName
    }

    private func voiceButtonHint(phone: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            if !phone {
                Text("\(client.voiceShortcutLabel) · 长按设置")
                Text(client.voiceShortcutLabel)
                Text(client.voiceShortcutLabel.replacingOccurrences(of: " + ", with: "+"))
            }
            Text("长按设置")
        }
        .font(.caption2)
        .minimumScaleFactor(1)
        .foregroundStyle(.secondary)
    }

    func deckButtonView(_ item: QuickAction, height: CGFloat, hero: Bool, tallHero: Bool = false) -> some View {
        let button = item.button
        let phone = button.id == "voice-f6" && client.usesPhoneMicrophone(preferred: phoneDictation)
        let listening = button.id == "voice-f6" && (phone ? client.phoneMicrophoneRecording : client.voiceInputActive)
        let heroIcon = Group {
            if phone {
                PhoneMicrophoneIcon(recording: listening)
            } else if button.id == "voice-f6", !listening, let icon = client.voiceInput?.iconPNG {
                MacAppIcon(data: icon, fallback: "mic.fill", size: tallHero && !dynamicTypeSize.isAccessibilitySize ? 38 : 26)
            } else {
                Image(systemName: button.id == "voice-f6" ? (listening ? "waveform" : "mic.fill") : (currentReturn == .tab ? "arrow.right.to.line" : "return"))
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        let label = Group {
            if hero && tallHero && !dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 8) {
                    heroIcon
                        .font(.system(size: 28, weight: .semibold))
                        .frame(height: 34)
                    VStack(spacing: 3) {
                        HStack(spacing: 4) {
                            Text(heroTitle(button)).font(.headline)
                                .contentTransition(.opacity)
                            Image(systemName: "chevron.down").font(.caption2.bold()).opacity(0.8)
                        }
                        if button.id == "voice-f6", !listening {
                            voiceButtonHint(phone: phone)
                        }
                    }
                }
            } else if hero {
                HStack(spacing: 7) {
                    heroIcon
                        .font(.title3.weight(.semibold))
                    VStack(spacing: 1) {
                        Text(heroTitle(button)).font(.headline)
                            .contentTransition(.opacity)
                        if button.id == "voice-f6", !listening, !dynamicTypeSize.isAccessibilitySize {
                            voiceButtonHint(phone: phone)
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
                    .accessibilityHint(voice ? "长按查看语音快捷键和切换麦克风" : "长按选择快捷键")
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
                        Text(PadActionVisuals.adaptedLegend(action.subtitle, isWindows: isWindowsHost))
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


    private func keyLegend(_ button: PadDeckButton) -> String {
        if ["tab", "shift-tab"].contains(button.id) {
            return PadActionVisuals.keyLegend(for: button, isWindows: isWindowsHost)
        }
        return button.title
    }

    private func keyCaption(_ button: PadDeckButton) -> String {
        PadActionVisuals.shortCaption(for: button)
    }

    func performHero(_ button: PadDeckButton) {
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

    func perform(_ button: PadDeckButton, sleepConfirmed: Bool = false) {
        if button.command == .wakeDisplay, !client.isConnected {
            client.wakeMac()
            return
        }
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
        if button.command == .sleepMac, !sleepConfirmed {
            sleepRequest = (button, session)
            if !showMore { confirmSleep = true }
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

    func sendMediaKey(_ key: PadMediaKey, expectedSessionID: UUID? = nil) {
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
            || showHosts
            || showMore
            || showAppSwitcher
            || attachment.isPresented
            || chatSession != nil
            || (includeScreenCapture && showScreenCapture)
            || (includeLiveView && showLiveView)
        dismissKeyMenus()
        showHosts = false
        showSettings = false
        showMore = false
        showAppSwitcher = false
        attachment = .init()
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
            let command: PadCommand = .voiceTrigger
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

    var hardwareVolumeActionBinding: Binding<PadHardwareVolumeAction> {
        Binding(
            get: { effectiveHardwareVolumeAction },
            set: { setHardwareVolumeAction($0) }
        )
    }

    var macVolumeButtonBinding: Binding<Bool> {
        Binding(
            get: { effectiveHardwareVolumeAction == .macVolume },
            set: { setHardwareVolumeAction($0 ? .macVolume : .off) }
        )
    }

    var hardwareVolumeFooter: String {
        switch effectiveHardwareVolumeAction {
        case .off:
            "默认保持 iPhone 原生音量键行为。如需零系统配置盲按触发语音，可切换为「触发语音输入」。"
        case .macVolume:
            "在云板前台且已连接 Mac 时，按侧边音量键调节 Mac 音量；切到后台、断开连接或输入文字时自动恢复手机原音量。"
        case .voiceInput:
            phoneDictation
                ? "在云板前台且已连接 Mac 时，按任意侧边音量键使用 iPhone 麦克风开始或结束 Mac 听写；切到后台、断开连接或输入文字时自动恢复手机原音量。"
                : "在云板前台且已连接 Mac 时，按任意侧边音量键开始或结束 Mac 语音输入。切到后台、断开连接或输入文字时自动恢复手机原音量。"
        }
    }

    private func syncFocusNavigation() {
        let shouldRun = !minimalMode && !keysOnly && padMode == .focus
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
                    let command: PadCommand = .voiceTrigger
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
