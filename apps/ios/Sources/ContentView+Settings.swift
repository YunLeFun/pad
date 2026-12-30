import PadClientCore
import PadProtocol
import SwiftUI

extension ContentView {
    @ViewBuilder var reminderSettings: some View {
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

    func keyMenu(voice: Bool) -> some View {
        ViewThatFits(in: .vertical) {
            keyMenuContents(voice: voice)
            ScrollView { keyMenuContents(voice: voice) }
                .frame(width: 280, height: 185)
        }
    }

    var voiceSetupGuide: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label {
                let name = client.voiceInput?.name ?? "语音输入"
                ViewThatFits(in: .horizontal) {
                    Text("\(name) · \(client.voiceShortcutLabel)").lineLimit(1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name)
                        Text(client.voiceShortcutLabel).foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline.weight(.semibold))
            } icon: {
                MacAppIcon(data: client.voiceInput?.iconPNG, fallback: "mic.fill", size: 24)
            }
            if let input = client.voiceInput, input.shortcut == nil {
                Text("请在 Mac 云板「语音配置」中重新读取或手动设置快捷键。")
                    .foregroundStyle(.orange)
            } else if client.isConnected && client.voiceInput == nil {
                Text("当前主机使用 F6。更新 Mac 端云板后可自动读取输入法快捷键。")
            } else if client.voiceInput != nil {
                Text("可在 Mac 云板「语音配置」中切换听写工具或更改快捷键。")
            } else {
                Text("在 Mac 云板「语音配置」选择豆包或微信输入法，自动读取语音开关键。")
            }
            Text("点入 Mac 输入框，轻点语音键，等听写提示出现再说，再点一次结束。")
                .foregroundStyle(.secondary)
            if phoneDictation {
                if client.voiceInput != nil && !client.supportsPhoneMicrophone {
                    Text("手机收音需要在 Mac 云板配置豆包输入法或微信输入法。")
                        .foregroundStyle(.orange)
                } else {
                    Text("需 macOS 14.2 以上。为所选输入法开启「仅系统录音」并重启它。在 Mac 云板点「iPhone 麦」，再到输入法选择「云板 iPhone 麦克风」。")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .font(.footnote)
        .fixedSize(horizontal: false, vertical: true)
    }

    func keyMenuContents(voice: Bool) -> some View {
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

    func openReturnChoices() {
        returnSession = client.activeSessionID
        returnApp = client.hostFrontmostBundleID
        HapticEngine.shared.play(.caretTick)
        showReturnChoices = true
    }

    @ViewBuilder var returnMenu: some View {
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
                        Text(PadActionVisuals.adaptedLegend(shortcut.rawValue, isWindows: isWindowsHost).replacingOccurrences(of: "↩", with: "⏎"))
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

    @ViewBuilder var gestureSettings: some View {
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

    func returnPicker(_ title: String, selection: Binding<PadQueueShortcut>, pin: Bool = false) -> some View {
        Picker(title, selection: selection) {
            ForEach(PadQueueShortcut.allCases, id: \.self) { key in
                Text(pin && key == .enter ? "不置顶" : key.displayName).tag(key)
            }
        }
    }

    var inputSettings: some View {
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
                Text(phoneDictation ? "声音加密传至 Mac，不更改系统默认输入。单次最长 5 分钟。" : "想先核对文字，可点「输入文字」，用 iPhone 系统键盘听写，再点纸飞机传送。")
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

    var settings: some View {
        NavigationStack {
            Form {
                ActionPaletteSettings()
                Section {
                    Toggle("极简模式", isOn: $minimalMode)
                        .accessibilityIdentifier("yunpad.settings.minimalMode")
                    Picker("极简样式", selection: $minimalStyle) {
                        Text("触控板").tag(PadMinimalStyle.touchpad)
                        Text("大按钮").tag(PadMinimalStyle.largeButtons)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("yunpad.settings.minimalStyle")
                    NavigationLink {
                        MinimalUtilityEditor(
                            utilities: $minimalUtilities,
                            actions: minimalUtilityCandidates,
                            shortcuts: shortcuts
                        )
                    } label: {
                        LabeledContent {
                            Text(minimalUtilities.order.isEmpty ? "不显示" : "\(minimalUtilities.order.count)/\(PadMinimalUtilities.maxCount) 个")
                                .foregroundStyle(.secondary)
                        } label: {
                            Label("底排辅助键", systemImage: "square.grid.2x2")
                        }
                    }
                    .accessibilityIdentifier("yunpad.settings.minimalUtilities")
                    Button("恢复默认触控板大小") {
                        minimalTouchpadHeightRatio = PadMinimalStyle.defaultTouchpadHeightRatio
                        minimalTouchpadWidthRatio = 0
                        HapticEngine.shared.play(.caretTick)
                    }
                    .disabled(
                        minimalTouchpadHeightRatio == PadMinimalStyle.defaultTouchpadHeightRatio &&
                        minimalTouchpadWidthRatio <= 0
                    )
                    .accessibilityIdentifier("yunpad.settings.minimalResetSize")
                } header: {
                    Text("极简模式")
                } footer: {
                    Text("仅保留语音输入、回车与 0–\(PadMinimalUtilities.maxCount) 个自定义辅助键，并暂停应用自动切换布局。在极简界面右上角可随时切换「触控板」与「大按钮」，默认记住上次状态。")
                }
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

    var shortcutBinding: Binding<[PadShortcut]> {
        Binding(get: { shortcuts }, set: { items in
            if let data = try? JSONEncoder().encode(items) {
                shortcuts = items
                shortcutData = data
            }
        })
    }

    var moreFunctions: some View {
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
            perform(button)
            showMore = false
        } volume: {
            volumeSection
        } gestures: {
            gestureSettings
        }
    }

    var volumeSection: some View {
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

    func volumeButtonLabel(title: String, systemImage: String) -> some View {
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
}
