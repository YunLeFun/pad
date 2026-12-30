import PadClientCore
import PadProtocol
import SwiftUI

extension ContentView {
    @ViewBuilder func minimalBody(proxy: GeometryProxy, split: Bool) -> some View {
        let compact = isInputFocused || proxy.size.height < 650 || proxy.size.width < 375
        let roomy = proxy.size.width >= 420 && proxy.size.height >= 780
        let margin: CGFloat = proxy.size.width < 375 ? 10 : (roomy ? 16 : 12)
        let gap: CGFloat = compact ? 8 : (roomy ? 12 : 10)
        let catalog = Dictionary(panelActions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        Group {
            if minimalStyle == .touchpad {
                minimalTouchpadLayout(
                    proxy: proxy,
                    split: split,
                    compact: compact,
                    roomy: roomy,
                    margin: margin,
                    gap: gap,
                    catalog: catalog
                )
            } else {
                minimalLargeButtonsLayout(
                    proxy: proxy,
                    split: split,
                    compact: compact,
                    roomy: roomy,
                    margin: margin,
                    gap: gap,
                    catalog: catalog
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, margin)
        .padding(.vertical, max(4, gap - 2))
    }

    var minimalStyleToggleButton: some View {
        Button {
            HapticEngine.shared.play(.click)
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
                minimalStyle = minimalStyle.toggled
            }
        } label: {
            Image(systemName: minimalStyle == .touchpad ? "rectangle.grid.1x2" : "hand.point.up.left")
        }
        .accessibilityLabel(minimalStyle == .touchpad ? "切换为大按钮模式" : "切换为触控板模式")
        .accessibilityIdentifier("yunpad.minimal.styleToggle")
    }

    var minimalExitButton: some View {
        Button("完整") {
            HapticEngine.shared.play(.click)
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
                minimalMode = false
            }
        }
        .accessibilityLabel("退出极简模式")
        .accessibilityIdentifier("yunpad.minimal.exit")
    }

    private func minimalTouchpadLayout(
        proxy: GeometryProxy,
        split: Bool,
        compact: Bool,
        roomy: Bool,
        margin: CGFloat,
        gap: CGFloat,
        catalog: [String: QuickAction]
    ) -> some View {
        let keySpacing = min(gap, 8)
        let visibleUtilityIDs = minimalUtilities.visible(available: Set(catalog.keys))
        let hasUtilities = !visibleUtilityIDs.isEmpty
        let hasStatusNotice = authenticationError != nil
            || client.wakeError != nil
            || draftController.errorMessage != nil
            || draftController.warningMessage != nil
            || archiveSucceeded
            || (!draftController.draftText.isEmpty && !minimalUtilities.order.contains(PadMinimalUtilities.keyboardID))

        let stackHeroes = dynamicTypeSize.isAccessibilitySize || split
        let heroRows = stackHeroes ? 2 : 1
        let utilityRows = dynamicTypeSize.isAccessibilitySize && visibleUtilityIDs.count > 2 ? 2 : (hasUtilities ? 1 : 0)
        let baseUtilityHeight: CGFloat = compact ? 54 : (roomy ? 66 : 62)
        let actualUtilityCellHeight = dynamicTypeSize.isAccessibilitySize ? max(baseUtilityHeight, 64) : baseUtilityHeight
        let utilityBlockHeight: CGFloat = utilityRows == 0
            ? 0
            : CGFloat(utilityRows) * actualUtilityCellHeight + CGFloat(max(0, utilityRows - 1)) * keySpacing
        let minHeroHeight: CGFloat = compact ? 68 : 74
        let minHeroBlockHeight = CGFloat(heroRows) * minHeroHeight + CGFloat(heroRows - 1) * keySpacing
        let minDockHeight = minHeroBlockHeight + (hasUtilities ? utilityBlockHeight + keySpacing : 0)

        let verticalPad = max(4, gap - 2)
        let contentHeight = max(240, proxy.size.height - 2 * verticalPad)
        let portraitSizing = PadMinimalTouchpadSizing.resolvePortrait(
            contentHeight: Double(contentHeight),
            minDockHeight: Double(minDockHeight),
            gap: Double(gap),
            savedRatio: minimalTouchpadHeightRatio,
            dragOffset: Double(minimalResizeOffset)
        )
        let useCustomPortrait = !split && !isInputFocused && !showMinimalInput && portraitSizing.canResize
        let touchpadHeight = CGFloat(portraitSizing.currentExtent)
        let committedTouchpadHeight = CGFloat(portraitSizing.committedExtent)

        func heroHeight(for padHeight: CGFloat) -> CGFloat {
            let dockAvailable = max(minDockHeight, contentHeight - padHeight - gap)
            let heroBlockAvailable = max(minHeroBlockHeight, dockAvailable - (hasUtilities ? utilityBlockHeight + keySpacing : 0))
            return max(minHeroHeight, (heroBlockAvailable - CGFloat(heroRows - 1) * keySpacing) / CGFloat(heroRows))
        }
        let computedHeroHeight = useCustomPortrait
            ? heroHeight(for: touchpadHeight)
            : (compact ? 72 : (roomy ? 88 : 80))
        let tallHero = useCustomPortrait
            && (heroHeight(for: committedTouchpadHeight) - 10) >= 112
            && !dynamicTypeSize.isAccessibilitySize

        let contentWidth = proxy.size.width - 2 * margin - margin
        let splitSizing = PadMinimalTouchpadSizing.resolveSplit(
            contentWidth: Double(contentWidth),
            savedRatio: minimalTouchpadWidthRatio,
            dragOffset: Double(minimalResizeOffset)
        )
        let showPortraitGrip = useCustomPortrait && !hasStatusNotice
        let showSplitGrip = split && !isInputFocused && splitSizing.canResize
        let touchpadWidth = CGFloat(splitSizing.currentExtent)
        let dockWidth = contentWidth - touchpadWidth

        let layout = split ? AnyLayout(HStackLayout(spacing: margin))
                           : AnyLayout(VStackLayout(spacing: gap))
        let connected = client.isConnected && client.pendingApprovalRequest == nil

        return layout {
            if !isInputFocused || proxy.size.height >= (split ? 170 : 290) {
                touchpadSurface(reserveGrip: showPortraitGrip, reserveSideGrip: showSplitGrip, minimal: true)
                    .frame(
                        width: showSplitGrip ? touchpadWidth : nil,
                        height: (useCustomPortrait && !hasStatusNotice) ? touchpadHeight : nil
                    )
                    .frame(
                        minHeight: (useCustomPortrait && !hasStatusNotice) ? nil : 120,
                        maxHeight: (useCustomPortrait && hasStatusNotice) ? touchpadHeight : ((useCustomPortrait && !hasStatusNotice) ? nil : .infinity)
                    )
                    .overlay(alignment: split ? .trailing : .bottom) {
                        if showPortraitGrip {
                            minimalResizeGrip(split: false, total: contentHeight, sizing: portraitSizing)
                        } else if showSplitGrip {
                            minimalResizeGrip(split: true, total: contentWidth, sizing: splitSizing)
                        }
                    }
                    .overlay(alignment: .top) { volumeToastOverlay }
            } else {
                Spacer(minLength: 0)
            }

            VStack(spacing: keySpacing) {
                if showMinimalInput || isInputFocused {
                    minimalInputSection(spacing: keySpacing)
                } else if hasStatusNotice {
                    minimalStatusArea
                }

                if !isInputFocused {
                    if !useCustomPortrait && !split {
                        ScrollView {
                            minimalCoreDock(
                                catalog: catalog,
                                heroHeight: computedHeroHeight,
                                smallHeight: baseUtilityHeight,
                                spacing: keySpacing,
                                stackHeroes: stackHeroes,
                                tallHero: tallHero,
                                connected: connected
                            )
                        }
                        .scrollBounceBehavior(.basedOnSize)
                    } else {
                        minimalCoreDock(
                            catalog: catalog,
                            heroHeight: computedHeroHeight,
                            smallHeight: baseUtilityHeight,
                            spacing: keySpacing,
                            stackHeroes: stackHeroes,
                            tallHero: tallHero,
                            connected: connected
                        )
                    }
                }
            }
            .frame(width: split ? (showSplitGrip ? dockWidth : min(400, proxy.size.width * 0.46)) : nil)
            .layoutPriority(1)
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: hasStatusNotice)
    }

    private func minimalResizeGrip(
        split: Bool,
        total: CGFloat,
        sizing: PadMinimalTouchpadSizing
    ) -> some View {
        let preference = split ? $minimalTouchpadWidthRatio : $minimalTouchpadHeightRatio
        let defaultRatio = split ? 0.0 : PadMinimalStyle.defaultTouchpadHeightRatio
        func commitDrag(_ delta: CGFloat) {
            preference.wrappedValue = sizing.committedRatio(afterDrag: Double(delta), total: Double(total), split: split)
            HapticEngine.shared.play(.caretTick)
        }
        return Capsule()
            .fill(minimalResizeOffset == 0 ? Color.secondary.opacity(0.48) : Color.accentColor)
            .frame(width: split ? 5 : 48, height: split ? 48 : 5)
            .frame(width: split ? sideGripWidth : 84, height: split ? 84 : 32)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .global)
                    .updating($minimalResizeOffset) { value, offset, _ in
                        offset = split ? value.translation.width : value.translation.height
                    }
                    .onEnded { value in
                        let delta = split ? value.translation.width : value.translation.height
                        commitDrag(delta)
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
                    preference.wrappedValue = defaultRatio
                }
                HapticEngine.shared.play(.caretTick)
            }
            .accessibilityElement()
            .accessibilityLabel(split ? "调整极简触控板宽度" : "调整极简触控板高度")
            .accessibilityIdentifier("yunpad.minimal.resize")
            .accessibilityValue("当前占比 \(Int((sizing.currentExtent / max(1, Double(total)) * 100).rounded()))%")
            .accessibilityAdjustableAction { direction in
                let step = total * 0.06
                commitDrag(direction == .increment ? step : -step)
            }
            .accessibilityAction(named: "恢复默认大小") {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
                    preference.wrappedValue = defaultRatio
                }
                HapticEngine.shared.play(.caretTick)
            }
            .accessibilityHint(split ? "左右轻扫调整大小，可在操作菜单中恢复默认" : "上下轻扫调整大小，可在操作菜单中恢复默认")
    }

    private func minimalLargeButtonsLayout(
        proxy: GeometryProxy,
        split: Bool,
        compact: Bool,
        roomy: Bool,
        margin: CGFloat,
        gap: CGFloat,
        catalog: [String: QuickAction]
    ) -> some View {
        let heroHeight: CGFloat = compact ? 74 : (roomy ? 90 : 82)
        let smallHeight: CGFloat = compact ? 56 : (roomy ? 68 : 62)
        let keySpacing = min(gap, 8)
        let connected = client.isConnected && client.pendingApprovalRequest == nil
        let visibleUtilityIDs = minimalUtilities.visible(available: Set(catalog.keys))

        return Group {
            if !client.isConnected {
                let layout = split ? AnyLayout(HStackLayout(spacing: margin))
                                   : AnyLayout(VStackLayout(spacing: gap))
                layout {
                    minimalConnectionCard
                        .frame(minHeight: 160, maxHeight: .infinity)
                        .overlay(alignment: .top) { volumeToastOverlay }

                    VStack(spacing: keySpacing) {
                        if showMinimalInput || isInputFocused {
                            minimalInputSection(spacing: keySpacing)
                        } else {
                            minimalStatusArea
                        }
                        if !isInputFocused {
                            minimalCoreDock(
                                catalog: catalog,
                                heroHeight: heroHeight,
                                smallHeight: smallHeight,
                                spacing: keySpacing,
                                stackHeroes: dynamicTypeSize.isAccessibilitySize || split,
                                connected: false
                            )
                        }
                    }
                    .frame(width: split ? min(380, proxy.size.width * 0.45) : nil)
                    .layoutPriority(1)
                }
            } else if split {
                HStack(spacing: margin) {
                    if !isInputFocused, let voiceItem = catalog["voice-f6"] {
                        minimalGiantVoiceButton(voiceItem)
                            .frame(maxWidth: .infinity, minHeight: 160, maxHeight: .infinity)
                            .overlay(alignment: .top) { volumeToastOverlay }
                            .disabled(!voiceItem.supported || !connected)
                            .opacity(voiceItem.supported && connected ? 1 : 0.45)
                    }

                    VStack(spacing: gap) {
                        if showMinimalInput || isInputFocused {
                            minimalInputSection(spacing: keySpacing)
                        } else {
                            minimalStatusArea
                        }

                        if !isInputFocused {
                            Spacer(minLength: 0)

                            if let returnItem = catalog["return"] {
                                deckButtonView(returnItem, height: heroHeight, hero: true)
                                    .disabled(!returnItem.supported || !connected)
                                    .opacity(returnItem.supported && connected ? 1 : 0.45)
                            }

                            minimalUtilityKeys(
                                ids: visibleUtilityIDs,
                                catalog: catalog,
                                height: smallHeight,
                                spacing: keySpacing,
                                twoByTwo: true,
                                connected: connected
                            )
                        }
                    }
                    .glassGroup()
                    .frame(width: isInputFocused ? nil : min(380, proxy.size.width * 0.45))
                    .layoutPriority(1)
                }
            } else {
                let shortHeight = !isInputFocused && proxy.size.height < 480
                let content = VStack(spacing: gap) {
                    if isInputFocused {
                        Spacer(minLength: 0)
                    } else if let voiceItem = catalog["voice-f6"] {
                        minimalGiantVoiceButton(voiceItem)
                            .frame(maxWidth: .infinity, minHeight: shortHeight ? 132 : 160, maxHeight: .infinity)
                            .overlay(alignment: .top) { volumeToastOverlay }
                            .disabled(!voiceItem.supported || !connected)
                            .opacity(voiceItem.supported && connected ? 1 : 0.45)
                    }

                    if showMinimalInput || isInputFocused {
                        minimalInputSection(spacing: keySpacing)
                    } else {
                        minimalStatusArea
                    }

                    if !isInputFocused {
                        VStack(spacing: keySpacing) {
                            if let returnItem = catalog["return"] {
                                deckButtonView(returnItem, height: heroHeight, hero: true)
                                    .disabled(!returnItem.supported || !connected)
                                    .opacity(returnItem.supported && connected ? 1 : 0.45)
                            }

                            minimalUtilityKeys(
                                ids: visibleUtilityIDs,
                                catalog: catalog,
                                height: smallHeight,
                                spacing: keySpacing,
                                twoByTwo: dynamicTypeSize.isAccessibilitySize,
                                connected: connected
                            )
                        }
                        .glassGroup()
                    }
                }
                if shortHeight {
                    ScrollView { content }
                        .scrollBounceBehavior(.basedOnSize)
                } else {
                    content
                }
            }
        }
    }

    private var minimalConnectionCard: some View {
        let dark = colorScheme == .dark
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return shape
            .fill(Color(.secondarySystemGroupedBackground))
            .overlay(
                shape.strokeBorder(.white.opacity(dark ? 0.12 : 0.7), lineWidth: 0.7)
            )
            .shadow(color: .black.opacity(dark ? 0.24 : 0.07), radius: 14, y: 6)
            .overlay {
                TouchpadConnectionStage(
                    client: client,
                    reserveGrip: false,
                    onConnectHost: { selectHost(.connect($0)) },
                    onRetry: { client.retryDiscovery() },
                    onDisconnect: disconnectHost
                )
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
    }

    @ViewBuilder private var minimalStatusArea: some View {
        inlineNotice
        if !draftController.draftText.isEmpty && !minimalUtilities.order.contains(PadMinimalUtilities.keyboardID) {
            Button {
                HapticEngine.shared.play(.caretTick)
                showMinimalInput = true
                isInputFocused = true
            } label: {
                Label("有未发送草稿 · 轻点查看", systemImage: "keyboard")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .capsuleSurface()
            }
            .buttonStyle(PadPressStyle())
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("yunpad.minimal.draftBanner")
        }
    }

    private func minimalInputSection(spacing: CGFloat) -> some View {
        VStack(spacing: spacing) {
            HStack {
                RelayReturnToggle(pressReturnAfterPaste: $pressReturnAfterPaste)
                Spacer()
                Button {
                    isInputFocused = false
                    showMinimalInput = false
                } label: {
                    Label("收起键盘", systemImage: "keyboard.chevron.compact.down")
                        .font(.subheadline.weight(.medium))
                        .frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 6)

            inputRelayBar(spacing: spacing).glassGroup()
            inlineNotice
        }
    }

    private func minimalCoreDock(
        catalog: [String: QuickAction],
        heroHeight: CGFloat,
        smallHeight: CGFloat,
        spacing: CGFloat,
        stackHeroes: Bool,
        tallHero: Bool = false,
        connected: Bool
    ) -> some View {
        let heroLayout = stackHeroes ? AnyLayout(VStackLayout(spacing: spacing))
                                     : AnyLayout(HStackLayout(spacing: spacing))
        let visibleUtilityIDs = minimalUtilities.visible(available: Set(catalog.keys))
        return VStack(spacing: spacing) {
            heroLayout {
                ForEach(["voice-f6", "return"], id: \.self) { id in
                    if let item = catalog[id] {
                        deckButtonView(item, height: max(58, heroHeight - 10), hero: true, tallHero: tallHero)
                            .disabled(!item.supported || !connected)
                            .opacity(item.supported && connected ? 1 : 0.45)
                    }
                }
            }

            minimalUtilityKeys(
                ids: visibleUtilityIDs,
                catalog: catalog,
                height: smallHeight,
                spacing: spacing,
                twoByTwo: dynamicTypeSize.isAccessibilitySize,
                connected: connected
            )
        }
        .glassGroup()
    }

    @ViewBuilder private func minimalUtilityKeys(
        ids: [String],
        catalog: [String: QuickAction],
        height: CGFloat,
        spacing: CGFloat,
        twoByTwo: Bool,
        connected: Bool
    ) -> some View {
        if ids.isEmpty {
            EmptyView()
        } else if twoByTwo && ids.count > 2 {
            let firstRow = Array(ids.prefix(2))
            let secondRow = Array(ids.dropFirst(2))
            let cellHeight = max(height, 64)
            VStack(spacing: spacing) {
                HStack(spacing: spacing) {
                    ForEach(firstRow, id: \.self) { id in
                        minimalUtilityCell(id: id, catalog: catalog, height: cellHeight, connected: connected)
                    }
                }
                HStack(spacing: spacing) {
                    ForEach(secondRow, id: \.self) { id in
                        minimalUtilityCell(id: id, catalog: catalog, height: cellHeight, connected: connected)
                    }
                    if secondRow.count == 1 {
                        Color.clear
                            .frame(maxWidth: .infinity, maxHeight: 0)
                            .accessibilityHidden(true)
                    }
                }
            }
        } else {
            HStack(spacing: spacing) {
                ForEach(ids, id: \.self) { id in
                    minimalUtilityCell(id: id, catalog: catalog, height: height, connected: connected)
                }
            }
        }
    }

    @ViewBuilder private func minimalUtilityCell(
        id: String,
        catalog: [String: QuickAction],
        height: CGFloat,
        connected: Bool
    ) -> some View {
        if id == PadMinimalUtilities.keyboardID {
            let enabled = client.pendingApprovalRequest == nil
            minimalKeyboardButton(height: height)
                .disabled(!enabled)
                .opacity(enabled ? 1 : 0.45)
        } else if let item = catalog[id] {
            let enabled = item.supported && (connected || (item.button.command == .wakeDisplay && client.pendingApprovalRequest == nil))
            deckButtonView(item, height: height, hero: false)
                .disabled(!enabled)
                .opacity(enabled ? 1 : 0.45)
        }
    }

    var minimalUtilityCandidates: [QuickAction] {
        panelActions.filter { $0.id != "voice-f6" && $0.id != "return" && $0.id != "more" }
    }

    private func minimalKeyboardButton(height: CGFloat) -> some View {
        let hasDraft = !draftController.draftText.isEmpty
        return Button {
            HapticEngine.shared.play(.caretTick)
            showMinimalInput = true
            isInputFocused = true
        } label: {
            VStack(spacing: 3) {
                Image(systemName: "keyboard")
                    .actionTint(.indigo)
                    .font(.system(size: 17, weight: .medium))
                    .frame(height: 20)
                Text("打字")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: height)
            .overlay(alignment: .topTrailing) {
                if hasDraft {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 7, height: 7)
                        .padding(8)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PadPressStyle())
        .keySurface()
        .accessibilityLabel(hasDraft ? "输入文字，有未发送草稿" : "输入文字")
        .accessibilityIdentifier("yunpad.minimal.keyboard")
    }

    private func minimalGiantVoiceButton(_ item: QuickAction) -> some View {
        let button = item.button
        let phone = client.usesPhoneMicrophone(preferred: phoneDictation)
        let listening = phone ? client.phoneMicrophoneRecording : client.voiceInputActive
        let connecting = phone && client.phoneMicrophoneActive && !listening
        let secondaryVoice = !listening
        let subtitle = if listening {
            "轻点结束听写"
        } else if connecting {
            "正在连接 · 轻点取消"
        } else {
            phone ? "轻点开始 · 长按切换麦克风" : "\(client.voiceShortcutLabel) · 轻点开始 · 长按设置"
        }
        let fill = phone ? PhoneMicrophoneIcon.tint(recording: listening) : (listening ? Color.red : Color.accentColor.opacity(0.14))
        let open = {
            HapticEngine.shared.play(.caretTick)
            showVoiceChoices = true
        }
        return VStack(spacing: 14) {
            Group {
                if phone {
                    PhoneMicrophoneIcon(recording: listening)
                } else if !listening, let icon = client.voiceInput?.iconPNG {
                    MacAppIcon(data: icon, fallback: "mic.fill", size: 58)
                } else {
                    Image(systemName: listening ? "waveform" : "mic.fill")
                        .symbolEffect(.variableColor.iterative, options: .repeating, isActive: listening && !reduceMotion)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .font(.system(size: 46, weight: .semibold))
            .frame(height: 54)

            VStack(spacing: 6) {
                Text(heroTitle(button))
                    .font(.title2.weight(.bold))
                    .contentTransition(.opacity)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(secondaryVoice ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.white.opacity(0.85)))
            }
            .multilineTextAlignment(.center)
        }
        .foregroundStyle(secondaryVoice ? Color.primary : Color.white)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .primaryKeySurface(tint: fill, cornerRadius: 28)
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.24 : 0.07), radius: 14, y: 6)
        .scaleEffect(minimalVoicePressed && !reduceMotion ? 0.975 : 1)
        .opacity(minimalVoicePressed ? 0.9 : 1)
        .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: minimalVoicePressed)
        .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: heroTitle(button))
        .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .updating($minimalVoicePressed) { _, pressed, _ in pressed = true }
        )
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
        .accessibilityLabel("语音输入，" + heroTitle(button))
        .accessibilityAction { performHero(button) }
        .accessibilityAction(named: "切换语音方式") { open() }
        .accessibilityHint("长按查看语音快捷键和切换麦克风")
        .accessibilityIdentifier("yunpad.minimal.voiceHero")
        .popover(
            isPresented: $showVoiceChoices,
            attachmentAnchor: .point(.center),
            arrowEdge: verticalSizeClass == .compact ? .trailing : .bottom
        ) {
            keyMenu(voice: true)
                .presentationCompactAdaptation(.popover)
        }
    }
}

struct MinimalUtilityEditor: View {
    @Binding var utilities: PadMinimalUtilities
    let actions: [QuickAction]
    let shortcuts: [PadShortcut]

    private var actionMap: [String: QuickAction] {
        Dictionary(actions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private var addableActions: [QuickAction] {
        actions.filter { !utilities.order.contains($0.id) }
    }

    private var showKeyboardInAddable: Bool {
        !utilities.order.contains(PadMinimalUtilities.keyboardID)
    }

    var body: some View {
        List {
            Section("已选按键（\(utilities.order.count)/\(PadMinimalUtilities.maxCount)）") {
                if utilities.order.isEmpty {
                    Text("已隐藏底排辅助键，极简界面仅保留语音输入与回车。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(utilities.order, id: \.self) { id in
                        selectedRow(for: id)
                    }
                    .onMove { utilities.move(fromOffsets: $0, toOffset: $1) }
                }
            }

            Section {
                if showKeyboardInAddable {
                    addRow(
                        id: PadMinimalUtilities.keyboardID,
                        title: "打字",
                        subtitle: "临时输入框",
                        symbol: "keyboard",
                        tint: .indigo
                    )
                }
                ForEach(addableActions) { item in
                    addRow(
                        id: item.id,
                        title: item.button.title,
                        subtitle: item.button.subtitle,
                        symbol: item.button.systemImage,
                        tint: item.tint
                    )
                }
            } header: {
                Text("可添加按键")
            } footer: {
                Text("极简模式的触控板与大按钮样式共用底排辅助键，最多选 \(PadMinimalUtilities.maxCount) 个，可全部移除。拖动右侧手柄可调整顺序。若移除「打字」，有未发送草稿时仍会显示查看入口。")
            }

            Section {
                Button("恢复默认辅助键") {
                    utilities = .init()
                    HapticEngine.shared.play(.caretTick)
                }
                .disabled(utilities == .init())
                .accessibilityIdentifier("yunpad.minimal.utilities.reset")
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("底排辅助键")
    }

    private func selectedRow(for id: String) -> some View {
        let info = describe(id)
        return HStack(spacing: 12) {
            Button {
                utilities.toggle(id)
                HapticEngine.shared.play(.caretTick)
            } label: {
                Image(systemName: "minus.circle.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .red)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("移除" + info.title)
            .accessibilityIdentifier("yunpad.minimal.utilities.remove.\(id)")

            Image(systemName: info.symbol)
                .actionTint(info.tint)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(info.title)
                if let note = info.note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }

    private func addRow(
        id: String,
        title: String,
        subtitle: String,
        symbol: String,
        tint: Color
    ) -> some View {
        Button {
            if utilities.toggle(id) {
                HapticEngine.shared.play(.caretTick)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(utilities.isFull ? Color.secondary.opacity(0.5) : Color.accentColor)
                    .frame(width: 28)

                Image(systemName: symbol)
                    .actionTint(tint)
                    .frame(width: 24)

                Text(title)
                    .foregroundStyle(utilities.isFull ? .secondary : .primary)

                Spacer()

                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(utilities.isFull)
        .opacity(utilities.isFull ? 0.55 : 1)
        .accessibilityLabel("添加" + title)
        .accessibilityIdentifier("yunpad.minimal.utilities.add.\(id)")
    }

    private func describe(_ id: String) -> (title: String, symbol: String, tint: Color, note: String?) {
        if id == PadMinimalUtilities.keyboardID {
            return ("打字", "keyboard", .indigo, "临时输入框")
        }
        if let item = actionMap[id] {
            return (item.button.title, item.button.systemImage, item.tint, item.button.subtitle)
        }
        if id.hasPrefix("custom-") {
            if let shortcut = shortcuts.first(where: { "custom-\($0.id.uuidString)" == id }) {
                return (shortcut.title, shortcut.displayIcon, shortcut.displayColor, "仅 \(shortcut.scopeLabel)")
            }
            return ("已删除的快捷键", "questionmark.square.dashed", .secondary, "可移除")
        }
        return switch id {
        case "focus-composer": ("聚焦输入", "text.cursor", .secondary, "仅 Codex 前台显示")
        case "context-key": ("上下文按键", "app.dashed", .secondary, "当前应用不可用")
        default: (id, "app.dashed", .secondary, "当前应用不可用")
        }
    }
}
