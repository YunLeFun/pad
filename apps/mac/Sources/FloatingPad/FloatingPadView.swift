import AppKit
import PadHostCore
import PadProtocol
import SwiftUI

/// Desktop non-activating Floating Pad with full iOS parity: palette, layouts, Return choices,
/// Codex thread browser, app switcher menu, strip/panel/shortcut customization, and Liquid Glass buttons.
struct FloatingPadView: View {
    private enum ExpandedMode: Equatable {
        case deck
        case moreGrid
        case codexThreads
        case customize
    }

    private enum CustomizeTab: String, CaseIterable, Identifiable {
        case panel = "主面板"
        case strip = "快捷条"
        case shortcuts = "快捷键"
        var id: String { rawValue }
    }

    private struct ArmedSensitiveAction: Equatable {
        let id: String
        let bundleID: String?
    }

    private struct FeedbackToast: Equatable {
        let message: String
        let isError: Bool
    }

    private static let sensitiveActionIDs: Set<String> = ["archive-chat", "smart-confirm", "close-tab"]
    private static let maxCollapsedStripChips = 6

    let server: PadLANServer
    let permissions: PermissionMonitor
    let controller: FloatingPadController
    let store: FloatingPadStore

    @Namespace private var padGlass
    @AppStorage(PadActionPalette.storageKey) private var paletteRaw = PadActionPalette.colorful.rawValue
    @AppStorage("yunpad.primaryReturn") private var primaryReturnRaw = PadQueueShortcut.enter.rawValue
    @AppStorage("yunpad.codexReturn") private var codexReturnRaw = PadQueueShortcut.enter.rawValue
    @AppStorage("yunpad.overrideCodexReturn") private var overrideCodexReturn = false
    @AppStorage(MacVoiceTriggerShortcut.storageKey) private var voiceShortcutRaw = MacVoiceTriggerShortcut.f6.rawValue
    @AppStorage("yunpad.appSwitcher.sort") private var appSort = PadAppSort.recent
    @AppStorage("yunpad.appSwitcher.pins") private var appPins = PadAppPins()

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var expandedMode: ExpandedMode = .deck
    @State private var customizeTab: CustomizeTab = .panel
    @State private var showAllStripChips = false
    @State private var showVoiceGuide = false
    @State private var armedAction: ArmedSensitiveAction?
    @State private var disarmTask: Task<Void, Never>?
    @State private var toast: FeedbackToast?
    @State private var toastTask: Task<Void, Never>?
    @State private var repeatTask: Task<Void, Never>?
    @State private var isRepeatablePressed = false
    @State private var isRepeatableHovered = false

    // Inline Codex thread browser state
    @State private var codexThreads: [PadCodexThread] = []
    @State private var codexHasMore = false
    @State private var codexLoading = false
    @State private var codexError: String?
    @State private var armedArchiveThreadID: UUID?

    // Dropdown pinned multi-app switcher state
    @State private var showAppSwitcher = false
    @State private var runningApps: [PadRunningApp] = []
    @State private var appSearchQuery = ""
    @State private var reorderingPinnedApps = false

    private var profile: PadAppProfile {
        PadAppProfile.resolve(
            frontmostAppName: server.frontmostAppName,
            bundleIdentifier: server.frontmostBundleID
        )
    }

    private var primaryReturn: PadQueueShortcut {
        get { PadQueueShortcut(rawValue: primaryReturnRaw) ?? .enter }
    }

    private var codexReturn: PadQueueShortcut {
        get { PadQueueShortcut(rawValue: codexReturnRaw) ?? .enter }
    }

    private var activeReturnShortcut: PadQueueShortcut {
        (profile.kind == .codex && overrideCodexReturn) ? codexReturn : primaryReturn
    }

    private var activeVoiceShortcut: MacVoiceTriggerShortcut {
        MacVoiceTriggerShortcut.resolve(voiceShortcutRaw)
    }

    private var voiceShortcutBinding: Binding<MacVoiceTriggerShortcut> {
        Binding(
            get: { activeVoiceShortcut },
            set: { voiceShortcutRaw = $0.rawValue }
        )
    }

    private var profileBadgeTitle: String? {
        let candidate: String? = switch profile.kind {
        case .standard: nil
        case .terminal: "终端"
        case .codex: "Codex"
        case .paseo: "Paseo"
        case .antigravity: "Antigravity"
        }
        guard let candidate else { return nil }
        if candidate.caseInsensitiveCompare(server.frontmostAppName) == .orderedSame {
            return nil
        }
        return candidate
    }

    private var stripCatalog: [PadStripItem] {
        PadStripItem.catalog(
            profile: profile,
            shortcuts: store.shortcuts,
            bundle: server.frontmostBundleID
        )
    }

    private var activeStripItems: [PadStripItem] {
        let visibleIDs = store.layouts.current.strip.resolved(
            available: stripCatalog.filter(\.active).map(\.id)
        ).visible
        return visibleIDs.compactMap { id in
            stripCatalog.first { $0.id == id }
        }
    }

    private var panelCatalog: [PadActionCatalogItem] {
        PadActionCatalog.mainPanel(
            profile: profile,
            extendedKeys: true,
            bundleID: server.frontmostBundleID,
            shortcuts: store.shortcuts
        )
    }

    private var paletteBinding: Binding<PadActionPalette> {
        Binding(
            get: { PadActionPalette(rawValue: paletteRaw) ?? .colorful },
            set: { paletteRaw = $0.rawValue }
        )
    }

    private var returnShortcutBinding: Binding<PadQueueShortcut> {
        Binding(
            get: { activeReturnShortcut },
            set: { newValue in
                if profile.kind == .codex && overrideCodexReturn {
                    codexReturnRaw = newValue.rawValue
                } else {
                    primaryReturnRaw = newValue.rawValue
                }
            }
        )
    }

    var body: some View {
        glassContainer {
            VStack(alignment: .leading, spacing: 8) {
                if controller.isExpanded {
                    expandedDeck
                } else {
                    compactPillBar
                }

                if let toast {
                    toastCapsule(toast)
                }
            }
        }
        // Leave generous outer margin so Liquid Glass's native shape-aware shadow is never clipped.
        .padding(20)
        .onChange(of: server.frontmostBundleID, initial: true) { _, _ in
            disarmSensitiveAction()
            armedArchiveThreadID = nil
            store.syncFrontmostProfile(profile, isCustomizing: expandedMode == .customize)
            if showAppSwitcher {
                refreshRunningApps()
            }
            controller.scheduleResize()
        }
        .onChange(of: store.autoFollowAppProfile) { _, _ in
            store.syncFrontmostProfile(profile, isCustomizing: expandedMode == .customize)
        }
        .onChange(of: store.layouts.selected) { _, _ in
            disarmSensitiveAction()
            controller.scheduleResize()
        }
        .onChange(of: expandedMode) { _, newMode in
            disarmSensitiveAction()
            armedArchiveThreadID = nil
            if newMode != .customize {
                store.syncFrontmostProfile(profile, isCustomizing: false)
            }
            if newMode == .codexThreads {
                loadCodexThreads(more: false)
            }
            controller.scheduleResize()
        }
        .onChange(of: showAppSwitcher) { _, isShown in
            controller.setAllowsKeyFocus(isShown)
            if isShown {
                reorderingPinnedApps = false
                appSearchQuery = ""
                refreshRunningApps()
            } else {
                appSearchQuery = ""
                reorderingPinnedApps = false
            }
        }
        .onChange(of: customizeTab) { _, _ in
            controller.scheduleResize()
        }
        .onChange(of: showAllStripChips) { _, _ in
            controller.scheduleResize()
        }
        .onChange(of: codexThreads.count) { _, _ in
            controller.scheduleResize()
        }
        .onChange(of: toast) { _, _ in
            controller.scheduleResize()
        }
        .onDisappear {
            showAppSwitcher = false
            showVoiceGuide = false
            controller.setAllowsKeyFocus(false)
            disarmSensitiveAction()
            armedArchiveThreadID = nil
            toastTask?.cancel()
            toastTask = nil
            repeatTask?.cancel()
            repeatTask = nil
            isRepeatablePressed = false
            isRepeatableHovered = false
        }
    }

    @ViewBuilder
    private func glassContainer<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if #available(macOS 26.0, *) {
            // Keep container spacing (4) smaller than inter-control spacing (6-7) so resting buttons stay distinct.
            GlassEffectContainer(spacing: 4) { content() }
        } else {
            content()
        }
    }

    // MARK: - Compact Pill Bar

    private var compactPillBar: some View {
        let compactExtras = Array(activeStripItems.filter { !$0.sensitive && !Self.sensitiveActionIDs.contains($0.id) }.prefix(3))
        let isVoiceActive = server.voiceInputActive == true
        let escapeButton: PadDeckButton = profile.isTerminal ? PadDeckProfile.interrupt : PadDeckProfile.escape
        let escapeToken = PadActionColorToken.categoryColor(for: escapeButton.id)
        let currentReturn = activeReturnShortcut

        return HStack(spacing: 4) {
            headerDragArea(showName: false)
                .padding(.leading, 8)
                .padding(.trailing, 4)

            Divider()
                .frame(height: 18)
                .opacity(colorScheme == .dark ? 0.25 : 0.35)

            pillButton(
                title: isVoiceActive ? "听写中" : "语音",
                icon: isVoiceActive ? "waveform" : "mic.fill",
                role: isVoiceActive ? .destructiveArmed : .heroAccent,
                colorToken: .accent
            ) {
                executeCommand(activeVoiceShortcut.command)
            }
            .contextMenu { voiceContextMenu }
            .popover(
                isPresented: Binding(
                    get: { showVoiceGuide && !controller.isExpanded },
                    set: { showVoiceGuide = $0 }
                ),
                attachmentAnchor: .rect(.bounds),
                arrowEdge: .bottom
            ) {
                voiceGuidePopover
            }
            .help("语音输入 (\(activeVoiceShortcut.shortLabel)) · 右键配置")

            pillButton(
                title: compactReturnTitle(for: currentReturn),
                icon: currentReturn == .tab ? "arrow.right.to.line" : "return",
                role: .heroPrimary,
                colorToken: .accent
            ) {
                executeCommand(currentReturn.command)
            }
            .contextMenu { returnContextMenu }
            .help("\(currentReturn.displayName) (\(currentReturn.rawValue)) · 右键切换")

            pillButton(title: "Tab", icon: "arrow.right.to.line", role: .key, colorToken: .indigo) {
                executeCommand(.keyTap(keyCode: .tab, modifiers: [], emitModifierFlagsChanged: false))
            }
            .help("Tab")

            pillButton(title: "中/英", icon: "globe", role: .key, colorToken: .indigo) {
                executeCommand(.modifierTap(keyCode: .leftShift))
            }
            .help("单按 Shift 切换中英文")

            pillButton(
                title: profile.isTerminal ? "中断" : "取消",
                icon: escapeButton.systemImage,
                role: .key,
                colorToken: escapeToken
            ) {
                executeCommand(escapeButton.command)
            }
            .help("\(escapeButton.title) (\(escapeButton.subtitle))")

            ForEach(compactExtras) { item in
                let icon = stripIconName(for: item)
                let token = stripColorToken(for: item)
                pillButton(title: item.title, icon: icon, role: .key, colorToken: token) {
                    handleStripAction(item)
                }
                .contextMenu {
                    if item.id == PadAppProfile.appSwitch.id {
                        runningAppsContextMenu
                    }
                }
                .help("\(item.title) (\(item.legend))")
            }

            Divider()
                .frame(height: 18)
                .opacity(colorScheme == .dark ? 0.25 : 0.35)

            HStack(spacing: 2) {
                panelChromeButton(
                    icon: "chevron.down",
                    helpText: "展开面板",
                    accessibilityLabel: "展开悬浮云板"
                ) {
                    toggleExpanded(true)
                }

                panelChromeButton(
                    icon: "xmark",
                    helpText: "隐藏悬浮云板",
                    accessibilityLabel: "隐藏悬浮云板"
                ) {
                    controller.hide()
                }
            }
            .padding(.trailing, 4)
        }
        .padding(.horizontal, 4)
        .frame(minHeight: 40)
        .floatingGlassSurface(in: Capsule())
        .floatingGlassID("pad-shell", in: padGlass)
        .fixedSize()
    }

    // MARK: - Expanded Deck

    private var expandedDeck: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                headerDragArea(showName: true)
                    .layoutPriority(1)

                headerSpacerDragArea
                    .layoutPriority(-1)

                HStack(spacing: 6) {
                    if !permissions.accessibilityGranted {
                        Button {
                            permissions.requestAccessibility()
                        } label: {
                            Label("需辅助功能", systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Color.orange.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("点击打开辅助功能授权")
                    }

                    panelChromeButton(
                        icon: expandedMode == .customize ? "checkmark" : "slider.horizontal.3",
                        isHighlighted: expandedMode == .customize,
                        helpText: expandedMode == .customize ? "完成自定义" : "布局与外观自定义",
                        accessibilityLabel: expandedMode == .customize ? "完成自定义" : "打开布局与外观自定义"
                    ) {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                            expandedMode = (expandedMode == .customize) ? .deck : .customize
                        }
                    }

                    panelChromeButton(
                        icon: "chevron.up",
                        helpText: "收起面板",
                        accessibilityLabel: "收起悬浮云板"
                    ) {
                        expandedMode = .deck
                        toggleExpanded(false)
                    }

                    panelChromeButton(
                        icon: "xmark",
                        helpText: "隐藏悬浮云板",
                        accessibilityLabel: "隐藏悬浮云板"
                    ) {
                        controller.hide()
                    }
                }
                .fixedSize()
                .layoutPriority(2)
            }
            .padding(.horizontal, 2)
            .frame(minHeight: 28)

            switch expandedMode {
            case .deck:
                normalDeckContent
            case .moreGrid:
                moreGridContent
            case .codexThreads:
                codexThreadsView
            case .customize:
                customizationView
            }
        }
        .padding(12)
        .frame(width: 356)
        .frostedFloatingTray(cornerRadius: 24)
        .floatingGlassID("pad-shell", in: padGlass)
        .fixedSize(horizontal: true, vertical: true)
    }

    private var normalDeckContent: some View {
        let catalogMap = Dictionary(panelCatalog.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let rows = store.layouts.current.panel.rows(
            available: Set(catalogMap.keys),
            accessible: false,
            fitsFive: true
        )
        let needsOverflowToggle = activeStripItems.count > Self.maxCollapsedStripChips
        let visibleStripSlice: [PadStripItem] = {
            guard needsOverflowToggle else { return activeStripItems }
            return showAllStripChips
                ? activeStripItems
                : Array(activeStripItems.prefix(Self.maxCollapsedStripChips - 1))
        }()
        let hiddenStripCount = max(0, activeStripItems.count - (Self.maxCollapsedStripChips - 1))
        let stripColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

        return VStack(alignment: .leading, spacing: 9) {
            if !activeStripItems.isEmpty {
                LazyVGrid(columns: stripColumns, spacing: 6) {
                    ForEach(visibleStripSlice) { item in
                        expandedStripButton(item: item)
                    }
                    if needsOverflowToggle {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                                showAllStripChips.toggle()
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Text(showAllStripChips ? "收起" : "展开 +\(hiddenStripCount)")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                Image(systemName: showAllStripChips ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 8.5, weight: .bold))
                            }
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .frame(maxWidth: .infinity, minHeight: 28)
                        }
                        .buttonStyle(PadKeyButtonStyle(role: .key, cornerRadius: 9))
                        .accessibilityLabel(showAllStripChips ? "收起多余快捷功能" : "展开其余 \(hiddenStripCount) 个快捷功能")
                    }
                }
            }

            VStack(spacing: 7) {
                ForEach(rows, id: \.self) { rowIDs in
                    let spans = rowIDs.map(PadMainPanel.span)
                    let rowHeight: CGFloat = spans.contains(2) ? 54 : 50
                    PadPanelRow(spans: spans, height: rowHeight, spacing: 7) {
                        ForEach(rowIDs, id: \.self) { id in
                            if id == "more" {
                                moreKeyButton(height: rowHeight)
                            } else if let item = catalogMap[id] {
                                let isHero = PadMainPanel.span(id) == 2
                                deckButton(item, height: rowHeight, hero: isHero)
                            }
                        }
                    }
                }
            }
        }
    }

    private var moreGridContent: some View {
        let catalogMap = Dictionary(panelCatalog.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let unpinnedIDs = store.layouts.current.gridIDs(available: panelCatalog.map(\.id))
        let items = unpinnedIDs.compactMap { catalogMap[$0] }
        let columns = Array(repeating: GridItem(.flexible(), spacing: 7), count: 4)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                        expandedMode = .deck
                    }
                } label: {
                    Label("返回主面板", systemImage: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 10)
                        .frame(minHeight: 28)
                }
                .buttonStyle(PadKeyButtonStyle(role: .key, cornerRadius: 9))

                Spacer()

                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                        expandedMode = .customize
                    }
                } label: {
                    Label("自定义", systemImage: "slider.horizontal.3")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 10)
                        .frame(minHeight: 28)
                }
                .buttonStyle(PadKeyButtonStyle(role: .key, cornerRadius: 9))
            }

            if items.isEmpty {
                Text("所有动作都已固定在主面板")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                LazyVGrid(columns: columns, spacing: 7) {
                    ForEach(items) { item in
                        deckButton(item, height: 50, hero: false)
                    }
                }
            }
        }
    }

    // MARK: - Dropdown Pinned Multi-App Switcher

    private var appSwitcherDropdown: some View {
        let filteredApps = appPins.ordered(runningApps, by: appSort, query: appSearchQuery)
        let pinnedApps = Array(filteredApps.prefix(while: appPins.contains))
        let unpinnedApps = Array(filteredApps.dropFirst(pinnedApps.count))
        let displayedCount = reorderingPinnedApps ? pinnedApps.count : filteredApps.count
        let headerOverhead: CGFloat = (!reorderingPinnedApps && !pinnedApps.isEmpty ? 20 : 0)
            + (!reorderingPinnedApps && !pinnedApps.isEmpty && !unpinnedApps.isEmpty ? 24 : 0)
        let listHeight = min(max(CGFloat(displayedCount) * 34 + headerOverhead, 84), 320)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if reorderingPinnedApps {
                    Text("调整置顶顺序")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button("完成") {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                            reorderingPinnedApps = false
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                } else {
                    Text("切换应用")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if !pinnedApps.isEmpty {
                        Text("置顶 \(pinnedApps.count)")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.14), in: Capsule())
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if pinnedApps.count > 1 {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                                reorderingPinnedApps = true
                            }
                        } label: {
                            Image(systemName: "arrow.up.arrow.down.circle")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(FloatingGlassToolbarButtonStyle(prominent: false))
                        .help("调整置顶顺序")
                        .accessibilityLabel("调整置顶顺序")
                    }

                    Menu {
                        Picker("排序方式", selection: $appSort) {
                            Text("最近使用").tag(PadAppSort.recent)
                            Text("按名称排序").tag(PadAppSort.name)
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .contentShape(Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("排序方式")
                    .accessibilityLabel("排序方式")

                    Button {
                        refreshRunningApps()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(FloatingGlassToolbarButtonStyle(prominent: false))
                    .help("刷新运行中的应用")
                    .accessibilityLabel("刷新运行中的应用")
                }
            }

            if !reorderingPinnedApps {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField("搜索运行中的应用", text: $appSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.caption)
                    if !appSearchQuery.isEmpty {
                        Button {
                            appSearchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清除搜索")
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if filteredApps.isEmpty || (reorderingPinnedApps && pinnedApps.isEmpty) {
                let isSearching = !appSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                VStack(spacing: 6) {
                    Image(systemName: isSearching ? "magnifyingglass" : "macwindow")
                        .foregroundStyle(.secondary)
                    Text(isSearching ? "未找到匹配的应用" : "暂无可切换的应用")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 84)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if reorderingPinnedApps {
                            ForEach(Array(pinnedApps.enumerated()), id: \.element.id) { idx, app in
                                dropdownAppRow(
                                    app,
                                    pinned: true,
                                    pinnedIndex: idx,
                                    pinnedCount: pinnedApps.count,
                                    allPinned: pinnedApps
                                )
                            }
                        } else {
                            if !pinnedApps.isEmpty {
                                Text("置顶应用 (\(pinnedApps.count))")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.top, 2)
                                    .padding(.bottom, 1)
                                ForEach(pinnedApps) { app in
                                    dropdownAppRow(app, pinned: true, pinnedIndex: nil, pinnedCount: pinnedApps.count, allPinned: pinnedApps)
                                }
                            }
                            if !unpinnedApps.isEmpty {
                                if !pinnedApps.isEmpty {
                                    Text("运行中的应用")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.top, 6)
                                        .padding(.bottom, 1)
                                }
                                ForEach(unpinnedApps) { app in
                                    dropdownAppRow(app, pinned: false, pinnedIndex: nil, pinnedCount: pinnedApps.count, allPinned: pinnedApps)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollEdgeFadeMask()
                .frame(height: listHeight)
            }
        }
        .padding(10)
        .frame(width: 288)
        .onChange(of: pinnedApps.count) { _, count in
            if count < 2 {
                reorderingPinnedApps = false
            }
        }
    }

    private func dropdownAppRow(
        _ app: PadRunningApp,
        pinned: Bool,
        pinnedIndex: Int?,
        pinnedCount: Int,
        allPinned: [PadRunningApp]
    ) -> some View {
        let isFrontmost: Bool = {
            if let current = server.frontmostBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
               !current.isEmpty {
                return app.bundleIdentifier.caseInsensitiveCompare(current) == .orderedSame
            }
            return app.isFrontmost
        }()

        return AppSwitcherDropdownRow(
            app: app,
            isFrontmost: isFrontmost,
            pinned: pinned,
            reordering: reorderingPinnedApps,
            pinnedIndex: pinnedIndex,
            pinnedCount: pinnedCount,
            onActivate: {
                server.activateAppLocal(bundleIdentifier: app.bundleIdentifier)
                showAppSwitcher = false
            },
            onTogglePin: {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                    appPins.toggle(app)
                }
            },
            onMove: { direction in
                guard let pinnedIndex else { return }
                movePinnedApp(at: pinnedIndex, direction: direction, in: allPinned)
            }
        )
    }

    private func refreshRunningApps() {
        runningApps = server.runningAppsLocal()
    }

    private func movePinnedApp(at index: Int, direction: Int, in pinnedApps: [PadRunningApp]) {
        let target = index + direction
        guard pinnedApps.indices.contains(index), pinnedApps.indices.contains(target) else { return }
        var reordered = pinnedApps
        reordered.swapAt(index, target)
        appPins.reorderVisiblePins(reordered)
    }

    // MARK: - Inline Codex Thread Browser

    private var codexThreadsView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                        expandedMode = .deck
                    }
                } label: {
                    Label("返回", systemImage: "chevron.left")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Text("Codex 会话")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                Button {
                    executeCommand(.keyTap(keyCode: .two, modifiers: [.command, .option], emitModifierFlagsChanged: true))
                } label: {
                    Text("⌥⌘2")
                        .font(.caption2.monospaced())
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("在 Codex 中切换最近会话")

                Button {
                    loadCodexThreads(more: false)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(codexLoading)
                .help("刷新会话列表")
            }

            if codexLoading && codexThreads.isEmpty {
                HStack {
                    Spacer()
                    ProgressView().controlSize(.small)
                    Text("正在读取会话…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(height: 120)
            } else if let error = codexError, codexThreads.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 110)
            } else if codexThreads.isEmpty {
                Text("暂无可显示会话")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 100)
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(codexThreads) { thread in
                            let isArchiveArmed = armedArchiveThreadID == thread.id
                            HStack(spacing: 6) {
                                Button {
                                    server.openCodexThreadLocal(thread) { ok, message in
                                        if !ok, let message {
                                            showToast(message, isError: true)
                                        }
                                    }
                                } label: {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(thread.title)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(thread.project)
                                            .font(.system(size: 10))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    if isArchiveArmed {
                                        armedArchiveThreadID = nil
                                        server.archiveCodexThreadLocal(thread) { ok, message in
                                            if ok {
                                                codexThreads.removeAll { $0.id == thread.id }
                                            }
                                            showToast(message, isError: !ok)
                                        }
                                    } else {
                                        armedArchiveThreadID = thread.id
                                    }
                                } label: {
                                    if isArchiveArmed {
                                        Text("确认归档")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 3)
                                            .background(Color.red, in: Capsule())
                                    } else {
                                        Image(systemName: "archivebox")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 24, height: 24)
                                            .contentShape(Rectangle())
                                    }
                                }
                                .buttonStyle(.plain)
                                .help("归档此会话（点击两次确认）")
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }

                        if codexHasMore {
                            Button("加载更多") {
                                loadCodexThreads(more: true)
                            }
                            .controlSize(.small)
                            .buttonStyle(.bordered)
                            .disabled(codexLoading)
                            .padding(.top, 4)
                        }
                    }
                }
                .scrollEdgeFadeMask()
                .frame(height: min(max(CGFloat(codexThreads.count) * 44, 96), 240))
            }
        }
    }

    // MARK: - Tabbed Inline Customization

    private var customizationView: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("按钮配色")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Picker("按钮配色", selection: paletteBinding) {
                    ForEach(PadActionPalette.allCases, id: \.self) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("当前布局")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker(
                        "当前布局",
                        selection: Binding(
                            get: { store.layouts.selected },
                            set: { store.selectLayout($0) }
                        )
                    ) {
                        ForEach(store.layouts.items) { layout in
                            Text(layout.name).tag(layout.id)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 126)

                    Button {
                        store.duplicateCurrentLayout()
                    } label: {
                        Image(systemName: "plus.square.on.square")
                            .font(.system(size: 11))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("复制当前布局")
                    .accessibilityLabel("复制当前布局")

                    if store.layouts.canDeleteCurrent {
                        Button(role: .destructive) {
                            store.deleteCurrentLayout()
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11))
                                .foregroundStyle(.red)
                                .frame(width: 22, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("删除当前布局")
                        .accessibilityLabel("删除当前布局")
                    }
                }

                HStack {
                    Text("回车快捷键")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("回车快捷键", selection: returnShortcutBinding) {
                        ForEach(PadQueueShortcut.allCases, id: \.self) { shortcut in
                            Text("\(shortcut.displayName) (\(shortcut.rawValue))").tag(shortcut)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 168)
                }

                if profile.kind == .codex {
                    Toggle("Codex 使用独立回车快捷键", isOn: $overrideCodexReturn)
                        .font(.caption)
                        .controlSize(.small)
                }

                HStack {
                    Text("语音快捷键")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("语音快捷键", selection: voiceShortcutBinding) {
                        ForEach(MacVoiceTriggerShortcut.allCases) { shortcut in
                            Text(shortcut.title).tag(shortcut)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 168)
                }

                HStack {
                    Spacer()
                    Button {
                        showVoiceGuide = true
                    } label: {
                        Label("配置微信输入法…", systemImage: "questionmark.circle")
                            .font(.caption)
                    }
                    .buttonStyle(.link)
                }

                Toggle("随前台应用自动切换布局", isOn: Bindable(store).autoFollowAppProfile)
                    .font(.caption)
                    .controlSize(.small)
            }

            Divider().opacity(0.45)

            Picker("编辑分区", selection: $customizeTab) {
                ForEach(CustomizeTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch customizeTab {
            case .panel:
                panelCustomizeTab
            case .strip:
                stripCustomizeTab
            case .shortcuts:
                shortcutsCustomizeTab
            }

            HStack {
                Spacer()
                Button("完成") {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                        expandedMode = .deck
                    }
                }
                .buttonStyle(PadKeyButtonStyle(role: .heroPrimary, cornerRadius: 8))
                .controlSize(.small)
            }
        }
    }

    private var panelCustomizeTab: some View {
        let availableSet = Set(panelCatalog.map(\.id))
        let pinnedIDs = store.layouts.current.panel.order.filter { availableSet.contains($0) }
        let orderedCatalog = pinnedIDs.compactMap { id in panelCatalog.first { $0.id == id } }
            + panelCatalog.filter { !pinnedIDs.contains($0.id) }

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("主面板按键")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("恢复默认") {
                    store.resetCurrentPanel()
                }
                .font(.caption)
                .controlSize(.small)
            }

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(orderedCatalog) { item in
                        let isPinned = pinnedIDs.contains(item.id)
                        let pinnedIndex = pinnedIDs.firstIndex(of: item.id)
                        HStack(spacing: 6) {
                            Image(systemName: PadActionVisuals.validSymbol(item.button.systemImage))
                                .font(.system(size: 11, weight: .semibold))
                                .padActionTint(item.colorToken)
                                .frame(width: 18)

                            Text(item.button.title)
                                .font(.caption)
                                .lineLimit(1)

                            Text(item.button.subtitle)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)

                            Spacer(minLength: 4)

                            if isPinned, let idx = pinnedIndex {
                                Button {
                                    store.movePinnedAction(item.id, direction: -1, available: availableSet)
                                } label: {
                                    Image(systemName: "arrow.up")
                                        .font(.system(size: 10, weight: .bold))
                                        .frame(width: 22, height: 22)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(idx == 0)
                                .foregroundStyle(idx == 0 ? .quaternary : .secondary)
                                .accessibilityLabel("上移 \(item.button.title)")

                                Button {
                                    store.movePinnedAction(item.id, direction: 1, available: availableSet)
                                } label: {
                                    Image(systemName: "arrow.down")
                                        .font(.system(size: 10, weight: .bold))
                                        .frame(width: 22, height: 22)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(idx >= pinnedIDs.count - 1)
                                .foregroundStyle(idx >= pinnedIDs.count - 1 ? .quaternary : .secondary)
                                .accessibilityLabel("下移 \(item.button.title)")
                            }

                            Button {
                                store.togglePinnedAction(item.id)
                            } label: {
                                Image(systemName: isPinned ? "checkmark.circle.fill" : "plus.circle")
                                    .font(.system(size: 14))
                                    .foregroundStyle(isPinned ? YunPadTheme.brandCobalt : .secondary)
                                    .frame(width: 22, height: 22)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(isPinned ? "从主面板移除 \(item.button.title)" : "固定 \(item.button.title) 到主面板")
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                }
            }
            .scrollEdgeFadeMask()
            .frame(height: 184)
        }
    }

    private var stripCustomizeTab: some View {
        let activeCatalog = stripCatalog.filter(\.active)
        let activeIDs = activeCatalog.map(\.id)
        let resolved = store.layouts.current.strip.resolved(available: activeIDs)
        let orderedItems = resolved.order.compactMap { id in activeCatalog.first { $0.id == id } }

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("顶部快捷条显示与顺序")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("恢复默认") {
                    store.resetCurrentStrip()
                }
                .font(.caption)
                .controlSize(.small)
            }

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(Array(orderedItems.enumerated()), id: \.element.id) { idx, item in
                        let isVisible = !resolved.hidden.contains(item.id)
                        HStack(spacing: 6) {
                            Image(systemName: stripIconName(for: item))
                                .font(.system(size: 11, weight: .semibold))
                                .padActionTint(stripColorToken(for: item))
                                .frame(width: 18)

                            Text(item.title)
                                .font(.caption)
                                .foregroundStyle(isVisible ? .primary : .secondary)
                                .lineLimit(1)

                            Text(item.legend)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)

                            Spacer(minLength: 4)

                            Button {
                                store.moveStripAction(item.id, direction: -1, available: activeIDs)
                            } label: {
                                Image(systemName: "arrow.up")
                                    .font(.system(size: 10, weight: .bold))
                                    .frame(width: 22, height: 22)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(idx == 0)
                            .foregroundStyle(idx == 0 ? .quaternary : .secondary)
                            .accessibilityLabel("上移 \(item.title)")

                            Button {
                                store.moveStripAction(item.id, direction: 1, available: activeIDs)
                            } label: {
                                Image(systemName: "arrow.down")
                                    .font(.system(size: 10, weight: .bold))
                                    .frame(width: 22, height: 22)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(idx >= orderedItems.count - 1)
                            .foregroundStyle(idx >= orderedItems.count - 1 ? .quaternary : .secondary)
                            .accessibilityLabel("下移 \(item.title)")

                            Button {
                                store.toggleStripAction(item.id, available: activeIDs)
                            } label: {
                                Image(systemName: isVisible ? "eye.fill" : "eye.slash")
                                    .font(.system(size: 12))
                                    .foregroundStyle(isVisible ? YunPadTheme.brandCobalt : .secondary)
                                    .frame(width: 22, height: 22)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(isVisible ? "隐藏 \(item.title)" : "显示 \(item.title)")
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                }
            }
            .scrollEdgeFadeMask()
            .frame(height: 184)
        }
    }

    private var shortcutsCustomizeTab: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("自定义快捷键")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    controller.shortcutEditor.present(
                        frontmostAppName: server.frontmostAppName,
                        frontmostBundleID: server.frontmostBundleID,
                        anchorFrame: controller.currentPanelFrame
                    ) { newShortcut in
                        store.addShortcut(newShortcut)
                    }
                } label: {
                    Label("新建", systemImage: "plus")
                        .font(.caption.weight(.medium))
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
            }

            if store.shortcuts.isEmpty {
                Text("暂无自定义快捷键，点击「新建」添加")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 96)
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(store.shortcuts) { shortcut in
                            HStack(spacing: 6) {
                                Image(systemName: PadActionVisuals.validSymbol(shortcut.iconID))
                                    .font(.system(size: 11, weight: .semibold))
                                    .padActionTint(PadActionColorToken.from(colorID: shortcut.colorID))
                                    .frame(width: 18)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(shortcut.title)
                                        .font(.caption)
                                        .lineLimit(1)
                                    Text("\(shortcut.legend) · \(shortcut.scopeLabel)")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Button {
                                    controller.shortcutEditor.present(
                                        existing: shortcut,
                                        frontmostAppName: server.frontmostAppName,
                                        frontmostBundleID: server.frontmostBundleID,
                                        anchorFrame: controller.currentPanelFrame
                                    ) { updated in
                                        store.updateShortcut(updated)
                                    }
                                } label: {
                                    Image(systemName: "pencil")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 22, height: 22)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("编辑 \(shortcut.title)")

                                Button(role: .destructive) {
                                    store.deleteShortcut(id: shortcut.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 22, height: 22)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("删除 \(shortcut.title)")
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                    }
                }
                .scrollEdgeFadeMask()
                .frame(height: 150)
            }
        }
    }

    // MARK: - Menus

    @ViewBuilder
    private var returnContextMenu: some View {
        let current = activeReturnShortcut
        Section("发送一次") {
            ForEach(current.alternatives(pinned: current), id: \.self) { alt in
                Button("\(alt.displayName) (\(alt.rawValue))") {
                    executeCommand(alt.command)
                }
            }
        }
        Divider()
        Section("默认回车快捷键") {
            ForEach(PadQueueShortcut.allCases, id: \.self) { option in
                Button {
                    returnShortcutBinding.wrappedValue = option
                } label: {
                    if option == current {
                        Label("\(option.displayName) (\(option.rawValue))", systemImage: "checkmark")
                    } else {
                        Text("\(option.displayName) (\(option.rawValue))")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var voiceContextMenu: some View {
        Button {
            showVoiceGuide = true
        } label: {
            Label("语音输入配置引导…", systemImage: "questionmark.circle")
        }
        Button {
            WeTypeVoiceSupport.openWeTypeSettings()
        } label: {
            Label(
                WeTypeVoiceSupport.hasInstalledWeType ? "打开微信输入法设置" : "打开键盘设置",
                systemImage: "gearshape"
            )
        }
        Divider()
        Section("语音触发快捷键") {
            let current = activeVoiceShortcut
            ForEach(MacVoiceTriggerShortcut.allCases) { option in
                Button {
                    voiceShortcutRaw = option.rawValue
                } label: {
                    if option == current {
                        Label(option.title, systemImage: "checkmark")
                    } else {
                        Text(option.title)
                    }
                }
            }
        }
    }

    private var voiceGuidePopover: some View {
        VoiceSetupGuidePopover(
            onTestTrigger: {
                executeCommand(activeVoiceShortcut.command)
            },
            onDismiss: {
                showVoiceGuide = false
            }
        )
    }

    @ViewBuilder
    private var runningAppsContextMenu: some View {
        Button {
            showAppSwitcher = true
        } label: {
            Label("打开应用列表（管理置顶）…", systemImage: "rectangle.stack")
        }
        Divider()
        let ordered = appPins.ordered(server.runningAppsLocal(), by: appSort)
        let pinnedApps = Array(ordered.prefix(while: appPins.contains))
        let unpinnedApps = Array(ordered.dropFirst(pinnedApps.count))
        if ordered.isEmpty {
            Text("未检测到其他运行中的应用")
        } else if !pinnedApps.isEmpty {
            Section("置顶应用") {
                ForEach(pinnedApps) { app in
                    runningAppMenuButton(app)
                }
            }
            if !unpinnedApps.isEmpty {
                Section("运行中的应用") {
                    ForEach(unpinnedApps.prefix(12)) { app in
                        runningAppMenuButton(app)
                    }
                }
            }
        } else {
            ForEach(ordered.prefix(12)) { app in
                runningAppMenuButton(app)
            }
        }
    }

    private func runningAppMenuButton(_ app: PadRunningApp) -> some View {
        Button {
            server.activateAppLocal(bundleIdentifier: app.bundleIdentifier)
        } label: {
            if app.isFrontmost {
                Label("\(app.name) (当前)", systemImage: "checkmark")
            } else {
                Text(app.name)
            }
        }
    }

    // MARK: - Shared Controls

    @ViewBuilder
    private var headerSpacerDragArea: some View {
        let spacer = Color.clear
            .frame(minWidth: 4, maxWidth: .infinity, minHeight: 24)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                expandedMode = .deck
                toggleExpanded(!controller.isExpanded)
            }

        if #available(macOS 15.0, *) {
            spacer
                .gesture(WindowDragGesture())
                .pointerStyle(.grabIdle)
        } else {
            spacer
        }
    }

    @ViewBuilder
    private func headerDragArea(showName: Bool) -> some View {
        let isSwitcherActive = showAppSwitcher
        let gripBase = Image(systemName: "line.3.horizontal")
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(width: 20, height: 24)
            .contentShape(Rectangle())
            .help("拖动移动悬浮云板 · 双击展开/收起")
            .accessibilityHidden(true)
            .onTapGesture(count: 2) {
                expandedMode = .deck
                toggleExpanded(!controller.isExpanded)
            }

        HStack(spacing: 4) {
            if #available(macOS 15.0, *) {
                gripBase
                    .gesture(WindowDragGesture())
                    .pointerStyle(.grabIdle)
            } else {
                gripBase
            }

            Button {
                showAppSwitcher.toggle()
            } label: {
                HStack(spacing: 5) {
                    if let icon = server.frontmostAppIcon {
                        Image(nsImage: icon)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 18, height: 18)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                            .accessibilityHidden(true)
                    } else {
                        Image(systemName: "macwindow")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 18, height: 18)
                            .accessibilityHidden(true)
                    }

                    if showName {
                        Text(server.frontmostAppName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if let badge = profileBadgeTitle {
                            Text(badge)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(YunPadTheme.brandCobalt)
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(YunPadTheme.brandCobalt.opacity(0.14), in: Capsule())
                        }
                    }

                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(isSwitcherActive ? YunPadTheme.brandCobalt : .secondary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(
                    isSwitcherActive
                        ? YunPadTheme.brandCobalt.opacity(colorScheme == .dark ? 0.22 : 0.14)
                        : Color.clear,
                    in: Capsule()
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .popover(
                isPresented: $showAppSwitcher,
                attachmentAnchor: .rect(.bounds),
                arrowEdge: .bottom
            ) {
                appSwitcherDropdown
            }
            .help("点击展开应用下拉列表（支持置顶与切换） · 当前：\(server.frontmostAppName)")
            .accessibilityLabel("切换应用，当前 \(server.frontmostAppName)")
        }
    }

    private func pillButton(
        title: String,
        icon: String,
        role: PadKeyRole,
        colorToken: PadActionColorToken,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if role == .heroPrimary || role == .destructiveArmed {
                    Image(systemName: icon)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 10.5, weight: .semibold))
                        .padActionTint(colorToken)
                }
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(role == .heroPrimary || role == .destructiveArmed ? Color.white : Color.primary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 30)
        }
        .buttonStyle(CompactPillButtonStyle(role: role))
    }

    private func expandedStripButton(item: PadStripItem) -> some View {
        let isSensitive = Self.sensitiveActionIDs.contains(item.id)
        let isArmed = armedAction == ArmedSensitiveAction(id: item.id, bundleID: server.frontmostBundleID)
        let icon = stripIconName(for: item)
        let token = stripColorToken(for: item)

        return Button {
            handleStripAction(item)
        } label: {
            HStack(spacing: 3) {
                if !isArmed {
                    Image(systemName: icon)
                        .font(.system(size: 10, weight: .semibold))
                        .padActionTint(token)
                }
                Text(isArmed ? "再点确认" : item.title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(isArmed ? Color.white : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if !isArmed {
                    Text(item.legend)
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 28)
        }
        .buttonStyle(PadKeyButtonStyle(role: isArmed ? .destructiveArmed : .key, cornerRadius: 9))
        .contextMenu {
            if item.id == PadAppProfile.appSwitch.id {
                runningAppsContextMenu
            }
        }
        .help(
            item.id == "recent-chat" && profile.kind == .codex
                ? "浏览本机 Codex 会话"
                : (item.id == PadAppProfile.appSwitch.id
                    ? "点击发送 ⌘Tab · 右键切换运行中的应用"
                    : (isSensitive ? "敏感操作：点击两次确认执行 (\(item.legend))" : "\(item.title) (\(item.legend))"))
        )
    }

    private func deckButton(_ item: PadActionCatalogItem, height: CGFloat, hero: Bool) -> some View {
        let button = item.button
        let isReturn = button.id == "return"
        let isVoice = button.id == "voice-f6"
        let isVoiceActive = isVoice && server.voiceInputActive == true
        let isSensitive = Self.sensitiveActionIDs.contains(item.id)
        let isArmed = isSensitive && armedAction == ArmedSensitiveAction(id: item.id, bundleID: server.frontmostBundleID)
        let currentReturn = activeReturnShortcut
        let currentVoice = activeVoiceShortcut

        let role: PadKeyRole = {
            if isArmed || isVoiceActive { return .destructiveArmed }
            switch button.id {
            case "voice-f6": return .heroAccent
            case "return": return .heroPrimary
            default: return .key
            }
        }()

        let secondaryActions = hero || button.repeatable
            ? []
            : PadDeckProfile.secondaryActions(for: button.id, target: server.frontmostBundleID)

        let displayTitle: String = {
            if isArmed { return "再点确认" }
            if isVoiceActive { return "停止听写" }
            if isReturn { return currentReturn == .enter ? "回车发送" : currentReturn.displayName }
            return PadActionVisuals.shortCaption(for: button)
        }()
        let displaySubtitle: String = {
            if isReturn { return currentReturn.rawValue }
            if isVoice { return currentVoice.shortLabel }
            return button.subtitle
        }()
        let displaySymbol: String = {
            if isVoiceActive { return "waveform" }
            if isReturn && currentReturn == .tab { return "arrow.right.to.line" }
            return PadActionVisuals.validSymbol(button.systemImage)
        }()
        let showSubtitle: Bool = {
            if button.id == "voice-f6" { return !isVoiceActive }
            if isReturn { return currentReturn != .enter && currentReturn != .tab }
            return !displaySubtitle.isEmpty
        }()

        let label = Group {
            if hero {
                HStack(spacing: 7) {
                    if role == .heroPrimary || role == .destructiveArmed {
                        Image(systemName: displaySymbol)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                    } else {
                        Image(systemName: displaySymbol)
                            .font(.system(size: 15, weight: .semibold))
                            .padActionTint(item.colorToken)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(displayTitle)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(role == .heroPrimary || role == .destructiveArmed ? Color.white : Color.primary)
                            .lineLimit(1)
                        if showSubtitle {
                            Text(displaySubtitle)
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundStyle(role == .heroPrimary || role == .destructiveArmed ? Color.white.opacity(0.88) : Color.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: height)
                .padding(.horizontal, 6)
            } else {
                VStack(spacing: 3) {
                    if ["tab", "shift-tab"].contains(button.id) {
                        Text(PadActionVisuals.keyLegend(for: button))
                            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                            .padActionTint(item.colorToken)
                            .frame(height: 16)
                    } else if isArmed {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(height: 16)
                    } else {
                        Image(systemName: displaySymbol)
                            .font(.system(size: 14, weight: .medium))
                            .padActionTint(item.colorToken)
                            .frame(height: 16)
                    }
                    Text(displayTitle)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(isArmed ? Color.white : Color.primary.opacity(0.86))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: height)
                .padding(.horizontal, 3)
            }
        }

        return Group {
            if button.repeatable {
                repeatableKey(label: label, command: button.command, cornerRadius: 12)
            } else {
                Button {
                    if isReturn {
                        executeCommand(currentReturn.command)
                    } else if isVoice {
                        executeCommand(currentVoice.command)
                    } else {
                        handleDeckAction(item)
                    }
                } label: {
                    label
                }
                .buttonStyle(PadKeyButtonStyle(role: role, cornerRadius: hero ? 14 : 12))
            }
        }
        .popover(
            isPresented: Binding(
                get: { isVoice && controller.isExpanded && showVoiceGuide },
                set: { if isVoice { showVoiceGuide = $0 } }
            ),
            attachmentAnchor: .rect(.bounds),
            arrowEdge: .bottom
        ) {
            voiceGuidePopover
        }
        .contextMenu {
            if isReturn {
                returnContextMenu
            } else if isVoice {
                voiceContextMenu
            } else {
                ForEach(secondaryActions) { sec in
                    Button(role: sec.style == .destructive ? .destructive : nil) {
                        executeCommand(sec.command)
                    } label: {
                        Label("\(sec.title) (\(sec.subtitle))", systemImage: PadActionVisuals.validSymbol(sec.systemImage))
                    }
                }
            }
        }
        .help(isVoice ? "语音输入 (\(currentVoice.shortLabel)) · 右键切换或查看配置引导" : "\(displayTitle) (\(displaySubtitle))")
        .accessibilityLabel("\(displayTitle) \(displaySubtitle)")
    }

    private func repeatableKey<Label: View>(label: Label, command: PadCommand, cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return label
            .foregroundStyle(Color.primary)
            .background {
                PadKeySurfaceBackground(
                    role: .key,
                    cornerRadius: cornerRadius,
                    isPressed: isRepeatablePressed,
                    isHovered: isRepeatableHovered
                )
            }
            .contentShape(shape)
            .scaleEffect(isRepeatablePressed && !reduceMotion ? 0.96 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isRepeatablePressed)
            .onHover { isRepeatableHovered = $0 }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        isRepeatablePressed = true
                        guard repeatTask == nil else { return }
                        executeCommand(command)
                        repeatTask = Task { @MainActor in
                            do {
                                try await Task.sleep(for: .milliseconds(380))
                                while !Task.isCancelled {
                                    executeCommand(command)
                                    try await Task.sleep(for: .milliseconds(75))
                                }
                            } catch {
                                return
                            }
                        }
                    }
                    .onEnded { _ in
                        isRepeatablePressed = false
                        repeatTask?.cancel()
                        repeatTask = nil
                    }
            )
    }

    private func moreKeyButton(height: CGFloat) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                expandedMode = .moreGrid
            }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.primary.opacity(0.8))
                    .frame(height: 16)
                Text("更多")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.primary.opacity(0.86))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: height)
        }
        .buttonStyle(PadKeyButtonStyle(role: .key, cornerRadius: 12))
        .help("查看全部未固定动作")
        .accessibilityLabel("更多功能")
    }

    private func panelChromeButton(
        icon: String,
        isHighlighted: Bool = false,
        helpText: String,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isHighlighted ? YunPadTheme.brandCobalt : .secondary)
                .frame(width: 24, height: 24)
        }
        .buttonStyle(FloatingGlassToolbarButtonStyle(prominent: false))
        .help(helpText)
        .accessibilityLabel(accessibilityLabel)
    }

    private func toastCapsule(_ toast: FeedbackToast) -> some View {
        HStack(spacing: 6) {
            Image(systemName: toast.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(toast.isError ? .red : .green)
            Text(toast.message)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .floatingGlassSurface(in: Capsule())
        .transition(.opacity)
    }

    // MARK: - Unified Action Dispatch & Codex Threads

    private func loadCodexThreads(more: Bool) {
        codexLoading = true
        codexError = nil
        server.listCodexThreadsLocal(more: more) { rows, hasMore, error in
            codexLoading = false
            codexHasMore = hasMore
            if let error {
                codexError = error
            } else if more {
                let existing = Set(codexThreads.map(\.id))
                codexThreads.append(contentsOf: rows.filter { !existing.contains($0.id) })
            } else {
                codexThreads = rows
            }
            controller.scheduleResize()
        }
    }

    private func handleStripAction(_ item: PadStripItem) {
        if item.id == "recent-chat", profile.kind == .codex {
            if !controller.isExpanded {
                toggleExpanded(true)
            }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                expandedMode = .codexThreads
            }
            return
        }

        let isSensitive = Self.sensitiveActionIDs.contains(item.id)
        if isSensitive {
            let key = ArmedSensitiveAction(id: item.id, bundleID: server.frontmostBundleID)
            guard armedAction == key else {
                armSensitiveAction(key)
                return
            }
            disarmSensitiveAction()
        }

        switch item.action {
        case .archiveThread:
            server.archiveCurrentCodexThreadLocal { ok, message in
                showToast(message, isError: !ok)
            }
        case .shortcut, .smartConfirm, .focusComposer:
            guard let cmd = item.command(extendedKeys: true) else {
                showToast("此操作暂不可用", isError: true)
                return
            }
            executeCommand(cmd)
        }
    }

    private func handleDeckAction(_ item: PadActionCatalogItem) {
        let isSensitive = Self.sensitiveActionIDs.contains(item.id)
        if isSensitive {
            let key = ArmedSensitiveAction(id: item.id, bundleID: server.frontmostBundleID)
            guard armedAction == key else {
                armSensitiveAction(key)
                return
            }
            disarmSensitiveAction()
        }
        executeCommand(item.button.command)
    }

    private func executeCommand(_ command: PadCommand) {
        let reactivated = server.reactivateFrontmostTargetIfNeeded()
        if reactivated {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(80))
                dispatchCommand(command)
            }
        } else {
            dispatchCommand(command)
        }
    }

    private func dispatchCommand(_ command: PadCommand) {
        server.triggerLocal(command) { result in
            if !result.ok {
                showToast(result.message ?? "执行失败，请检查辅助功能权限", isError: true)
            }
        }
    }

    private func armSensitiveAction(_ key: ArmedSensitiveAction) {
        disarmTask?.cancel()
        armedAction = key
        disarmTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .seconds(3))
            } catch {
                return
            }
            if armedAction == key {
                armedAction = nil
            }
        }
    }

    private func disarmSensitiveAction() {
        disarmTask?.cancel()
        disarmTask = nil
        armedAction = nil
    }

    private func showToast(_ message: String, isError: Bool) {
        toastTask?.cancel()
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
            toast = FeedbackToast(message: message, isError: isError)
        }
        toastTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(2500))
            } catch {
                return
            }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                toast = nil
            }
        }
    }

    private func stripIconName(for item: PadStripItem) -> String {
        if item.id.hasPrefix("custom-"), case .shortcut(let shortcut) = item.action {
            return PadActionVisuals.validSymbol(shortcut.iconID)
        }
        return PadActionVisuals.stripSymbol(for: item.id)
    }

    private func stripColorToken(for item: PadStripItem) -> PadActionColorToken {
        let customColor: String? = {
            if case .shortcut(let shortcut) = item.action {
                return shortcut.colorID
            }
            return nil
        }()
        return PadActionVisuals.stripColor(for: item.id, customColorID: customColor)
    }

    private func compactReturnTitle(for shortcut: PadQueueShortcut) -> String {
        switch shortcut {
        case .enter: "回车"
        case .shiftEnter: "⇧回车"
        case .commandEnter: "⌘回车"
        case .optionEnter: "⌥回车"
        case .commandShiftEnter: "⌘⇧回车"
        case .tab: "Tab"
        }
    }

    private func toggleExpanded(_ expanded: Bool) {
        showAppSwitcher = false
        showVoiceGuide = false
        if !expanded {
            controller.setAllowsKeyFocus(false)
        }
        withAnimation(reduceMotion ? nil : .spring(duration: 0.28, bounce: 0.12)) {
            controller.setExpanded(expanded)
        }
    }
}

private struct AppSwitcherDropdownRow: View {
    let app: PadRunningApp
    let isFrontmost: Bool
    let pinned: Bool
    let reordering: Bool
    let pinnedIndex: Int?
    let pinnedCount: Int
    let onActivate: () -> Void
    let onTogglePin: () -> Void
    let onMove: (Int) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            Button {
                guard !reordering else { return }
                onActivate()
            } label: {
                HStack(spacing: 8) {
                    if let data = app.iconPNG, let image = NSImage(data: data) {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 20, height: 20)
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    } else {
                        Image(systemName: "macwindow")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 20)
                    }

                    Text(app.name)
                        .font(.caption.weight(isFrontmost ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if app.isHidden {
                        Text("已隐藏")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                            .fixedSize()
                    }

                    Spacer(minLength: 4)

                    if isFrontmost {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(YunPadTheme.brandCobalt)
                            .accessibilityLabel("当前前台")
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if reordering, let idx = pinnedIndex {
                Button {
                    onMove(-1)
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(idx == 0)
                .foregroundStyle(idx == 0 ? .quaternary : .secondary)
                .accessibilityLabel("上移 \(app.name)")

                Button {
                    onMove(1)
                } label: {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(idx >= pinnedCount - 1)
                .foregroundStyle(idx >= pinnedCount - 1 ? .quaternary : .secondary)
                .accessibilityLabel("下移 \(app.name)")
            } else {
                Button(action: onTogglePin) {
                    Image(systemName: pinned ? "pin.fill" : "pin")
                        .font(.system(size: 10.5))
                        .foregroundStyle(pinned ? Color.orange : Color.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(pinned ? "取消置顶" : "置顶此应用")
                .accessibilityLabel(pinned ? "取消置顶 \(app.name)" : "置顶 \(app.name)")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(rowBackground, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onHover { isHovered = $0 }
        .contextMenu {
            if !reordering {
                Button(action: onTogglePin) {
                    Label(pinned ? "取消置顶" : "置顶", systemImage: pinned ? "pin.slash" : "pin")
                }
            }
        }
    }

    private var rowBackground: Color {
        if isHovered {
            return isFrontmost
                ? YunPadTheme.brandCobalt.opacity(colorScheme == .dark ? 0.24 : 0.16)
                : Color.primary.opacity(0.08)
        }
        return isFrontmost
            ? YunPadTheme.brandCobalt.opacity(colorScheme == .dark ? 0.15 : 0.09)
            : Color.clear
    }
}

private struct CompactPillButtonStyle: ButtonStyle {
    let role: PadKeyRole
    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let shape = Capsule(style: .continuous)
        configuration.label
            .background {
                switch role {
                case .heroPrimary:
                    shape
                        .fill(YunPadTheme.brandGradient)
                        .brightness(configuration.isPressed ? -0.09 : (isHovered ? 0.05 : 0))
                case .destructiveArmed:
                    shape.fill(Color.red.opacity(configuration.isPressed ? 0.82 : (isHovered ? 0.98 : 0.94)))
                case .heroAccent:
                    shape
                        .fill(
                            YunPadTheme.brandCobalt.opacity(
                                colorScheme == .dark
                                    ? (configuration.isPressed ? 0.36 : (isHovered ? 0.30 : 0.24))
                                    : (configuration.isPressed ? 0.24 : (isHovered ? 0.19 : 0.14))
                            )
                        )
                        .overlay {
                            shape.strokeBorder(
                                YunPadTheme.brandCobalt.opacity(colorScheme == .dark ? 0.42 : 0.28),
                                lineWidth: 0.75
                            )
                        }
                case .key:
                    if configuration.isPressed || isHovered {
                        shape.fill(
                            Color.primary.opacity(
                                configuration.isPressed
                                    ? (colorScheme == .dark ? 0.20 : 0.14)
                                    : (colorScheme == .dark ? 0.12 : 0.08)
                            )
                        )
                    }
                }
            }
            .contentShape(shape)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
            .onHover { isHovered = $0 }
    }
}
