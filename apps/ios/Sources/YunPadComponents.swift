import PadClientCore
import PadProtocol
import SwiftUI
import UIKit

extension PadDraftSubmissionController {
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
struct RepeatableDeckButton<Label: View>: View {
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

struct DialogPromptCard: View {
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

struct ApprovalSheet: View {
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


struct AboutYunPad: View {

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
                topic("切换 Mac 与唤醒", "desktopcomputer", [
                    "点右上角电脑图标查看常用设备，长按可快速切换。首次连接的 Mac 完成授权后才会加入列表。左滑可移除本机记录。",
                    "点太阳图标可选择「仅唤醒」，保持当前连接，或选「唤醒并连接」切换到目标 Mac。网络唤醒需要同一局域网支持。",
                    "主面板、快捷栏、更多功能、触控板工具和所选布局按 Mac 分别保存。自定义快捷键定义由所有 Mac 共用。"
                ])
                topic("切换与自定义快捷键", "command", [
                    "轻点 ← 或 → 向 Mac 前台应用发送方向键。在支持方向键翻页的图片预览中，可切换上一张或下一张。",
                    "横滑快捷栏，轻点「切换应用」返回上一个应用；轻点顶部应用名或长按「切换应用」可打开运行中的应用列表并直接切换。「上一标签」和「下一标签」默认发送 ⌃⇧Tab 和 ⌃Tab，Codex 可能切换标签或会话。",
                    "在 Paseo 中，「上一会话」和「下一会话」按左侧工作区顺序切换。「上一标签」和「下一标签」只切换当前窗格内的标签，只有一个标签时画面不变。「最近会话」切回上次使用的工作区。",
                    "在 Codex 中，点「聚焦输入」将光标移回当前会话输入框，保留草稿。点会话标题选择项目和会话。「上一个」「下一个」按最近更新顺序逐个项目切换会话，当前项目置顶不影响顺序，到全部项目的首尾停止。「切回」在最近两个会话间切换。「待处理会话」跳到下一个需要关注的会话。在「设置 → 自定义快捷键 → 添加 Codex 会话快捷键」可添加会话 1 至 9。",
                    "点右上角主机按钮旁的布局图标，进入「布局库」可分别设置 Codex、Paseo 和 Antigravity 的自动切换。离开这些应用后恢复手选布局。Codex 前台时，点「新建会话」发送 ⌘N，工作目录由 Codex 决定。",
                    "在布局菜单中点「编辑主面板」，直接按住主面板按键拖动排序，点减号移除，点末尾的「添加」补回，最后点「完成」保存。长按「更多功能」中的快捷操作可以直接固定到主面板。",
                    "在「更多功能」点「按分类」或「平铺」切换显示方式，按键网格也会同步。点分类标题可收起或展开。点「编辑」，拖动右侧手柄排序，点眼睛隐藏或显示，点「完成」保存。这里的排列独立于主面板。",
                    "在设置的自定义快捷键中添加、修改、排序或删除按钮。Skydive 预设只发送 ⌘D，需要先在 Mac 上配置对应快捷键。"
                ])
                topic("极简模式", "arrow.down.right.and.arrow.up.left", [
                    "点击右上角布局菜单中的「极简模式」，或在「设置」中开启，可收起快捷栏与触控板工具，只保留语音输入、回车和最多 4 个自定义底排辅助键。",
                    "可在「设置 → 极简模式 → 底排辅助键」增减或排序辅助键，也可全部移除只留语音输入与回车。极简界面右上角可一键切换「触控板」与「大按钮」，默认记住上次使用状态，点「完整」随时恢复。",
                    "触控板样式下可拖动触控板边缘短条自由调节触控板与语音/回车按钮的比例，双击短条恢复默认大小。"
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
                    "默认使用焦点触控板。单指短滑移动一格，继续滑动可连跳，反向滑动可回退，抬手即停。轻点触控区即可点击当前控件或聚焦输入框。",
                    "顶部显示控件类型、名称和序号，到达边缘会有震动提示。点右侧图标可切换到方向键，支持轻点、长按连发和轻扫，点中央键确认。云板会记住上次选择。",
                    "点底栏「输入框」可在任意应用中直接跳到并聚焦主输入框，再次点击可在多个输入框间循环；底栏的「上一个 / 下一个」也支持长按连跳。",
                    "切回指针/光标、在 Mac 菜单栏点「停止焦点」、退到后台或断开连接后，高亮框与窗口监听会立即关闭，不留后台开销。"
                ])
                topic("粘贴手机图片和文件", "photo", [
                    "先在 Mac 上点入支持附件的输入框。点输入栏左侧的「＋」打开菜单，或按住「＋」滑到「选照片」再松手，直接打开相册。",
                    "「拍照」无需保存到相册。「粘贴」读取手机剪贴板里的图片。「选文件」一次可选一份不超过 20 MiB 的文件。",
                    "核对预览和应用名，点「粘贴到…」，或点「×」取消。图片可能会压缩。附件不会自动回车，也不会清空文字草稿。"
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
                    "先在 Mac 点入目标输入框。想先检查文字，点云板「输入文字」，再点 iPhone 系统键盘上的麦克风。结束听写后核对草稿，点纸飞机传送。手机键盘回车只换行。此方式无需配置 Mac 输入法。",
                    "用 Mac 系统听写时，可在 Mac「系统设置 → 键盘 → 听写」设置组合键，再到云板「设置 → 自定义快捷键」添加相同组合键。点新建的快捷键，等 Mac 提示后再说，再点一次结束。",
                    "在 Mac 云板点「语音配置」，选择豆包输入法或微信输入法。云板会读取豆包的「免按模式」或微信的开关式语音快捷键。其他听写工具可手动设置，只支持 Mac 收音。",
                    "长按语音按钮切换麦克风。轻点开始，等听写提示出现再说，再点一次结束。即使选了手机麦克风，也能先点「停止 Mac 听写」，等按钮恢复后再用手机收音。",
                    "复制手机文字后，点输入框左侧剪贴板图标直接粘贴，不自动回车，也不影响草稿。沉浸式看屏时点悬浮键盘即可打开输入栏。",
                    "手机收音需 macOS 14.2 或更高版本。在 Mac「隐私与安全性 → 录屏与系统录音 → 仅系统录音」添加所选输入法并重启输入法。此权限也允许它录制其他应用的声音。在 Mac 云板菜单点「iPhone 麦」，再到输入法「语音输入」选择「云板 iPhone 麦克风」。声音加密传给 Mac，单次最长 5 分钟。「停止录音」表示手机已开始收音，请等 Mac 听写就绪再说。",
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
                    "在「更多功能」点「锁屏」可向 Mac 发送 ⌃⌘Q。解锁时请在 Mac 上完成身份验证。",
                    "「熄屏」只让显示器休眠，之后是否锁定或整机睡眠取决于 Mac 系统设置。「睡眠」会暂停任务，确认后整台 Mac 进入睡眠。",
                    "连接时点「亮屏」可点亮屏幕，断开后点「唤醒 Mac」可尝试唤醒并重连上次配对的 Mac，最多等待 24 秒。请让云板保持在前台。此操作不会解锁。",
                    "整机睡眠时，请在 Mac 打开「唤醒以供网络访问」，保持云板运行，并使用支持 Bonjour 睡眠代理的同一局域网。",
                    "开启编程手势后，按住一指约 0.2 秒，另一指点右侧发送 Tab，点左侧发送 Shift + Tab。",
                    "三指按住约 0.36 秒后松开发送回车，三指双拍撤回。四指轻点调用语音，按住后松开取消。五指轻点退格。关闭编程手势可恢复三指中键。"
                ])
                topic("控制 Mac 音量", "speaker.wave.2", [
                    "打开更多功能可使用静音、音量减小和音量增大按钮，音量加减支持长按连发。",
                    "在「设置 → 侧边音量键」选择「调节 Mac 音量」或在更多功能中开启「使用手机音量键控制」后，云板前台且已连接 Mac 时按手机侧边音量键会调节 Mac 音量；切到后台、断开连接或输入文字时会自动恢复手机原音量。"
                ])
                topic("找不到 Mac 或点击无效", "wrench.and.screwdriver", [
                    "云板默认自动在局域网 Wi-Fi、USB 与 Apple 点对点直连 (AWDL) 之间选择最优通路。若暂未发现，请确认 Mac 端云板已打开，并保持两端 Wi-Fi、蓝牙和「本地网络」权限已开启。",
                    "能连接却不能点击时，切回指针模式，并在 Mac 系统设置的隐私与安全性中检查云板的辅助功能权限。",
                    "可在「设置 → 连接与安全」查看当前连接通路、网络接口与抖动。连接 USB 或同一家庭 Wi-Fi 后会自动暂停点对点扫描以降低延迟。"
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

// Bonjour advertises the display name, which may omit the Mac model or OS.
func hostSymbol(_ name: String, isWindows: Bool = false) -> String {
    if isWindows { return "pc" }
    let lower = name.lowercased()
    let model = lower.filter { $0.isLetter }
    if model.contains("macbook") { return "macbook" }
    if model.contains("macmini") { return "macmini" }
    if model.contains("macstudio") { return "macstudio" }
    if model.contains("macpro") { return "macpro.gen3" }
    if model.contains("windows") || model.contains("winpc") || model.contains("desktop") || lower.hasSuffix("-pc") {
        return "pc"
    }
    return "laptopcomputer"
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
