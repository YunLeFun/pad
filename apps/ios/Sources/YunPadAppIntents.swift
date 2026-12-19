import AppIntents
import Observation
import PadClientCore
import SwiftUI

/// Bridges App Intent triggers (Action Button / Shortcuts) into the active SwiftUI scene.
@MainActor
@Observable
final class YunPadActionBridge {
    static let shared = YunPadActionBridge()

    @ObservationIgnored private var queue = PadPendingExternalActionQueue()
    private(set) var revision: UInt64 = 0

    private init() {}

    func enqueue(_ action: PadActionButtonAction) {
        queue.enqueue(action, now: Date().timeIntervalSinceReferenceDate)
        revision &+= 1
    }

    func consumeIfReady(
        isSceneActive: Bool,
        isConnected: Bool,
        hasPendingApproval: Bool,
        phoneDictation: Bool
    ) -> PadResolvedExternalAction? {
        queue.consumeIfReady(
            now: Date().timeIntervalSinceReferenceDate,
            isSceneActive: isSceneActive,
            isConnected: isConnected,
            hasPendingApproval: hasPendingApproval,
            phoneDictation: phoneDictation
        )
    }

    func pruneExpired() {
        queue.pruneExpired(now: Date().timeIntervalSinceReferenceDate)
    }

}

enum YunPadVoiceTriggerMode: String, AppEnum, Sendable {
    case current
    case macVoice
    case phoneDictation

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "语音方式"
    static let caseDisplayRepresentations: [YunPadVoiceTriggerMode: DisplayRepresentation] = [
        .current: "跟随云板设置",
        .macVoice: "Mac 语音（F6）",
        .phoneDictation: "iPhone 麦克风"
    ]

    var action: PadActionButtonAction {
        switch self {
        case .current: .voice
        case .macVoice: .macVoice
        case .phoneDictation: .phoneDictation
        }
    }
}

struct TriggerYunPadVoiceInputIntent: AppIntent {
    static let title: LocalizedStringResource = "触发云板语音输入"
    static let description = IntentDescription("使用 Mac 或 iPhone 麦克风，在 Mac 上触发语音输入（F6）。")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "语音方式", default: .current)
    var mode: YunPadVoiceTriggerMode

    init() {}

    init(mode: YunPadVoiceTriggerMode) {
        self.mode = mode
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        YunPadActionBridge.shared.enqueue(mode.action)
        return .result()
    }
}

struct RunYunPadActionButtonIntent: AppIntent {
    static let title: LocalizedStringResource = "执行云板操作按钮动作"
    static let description = IntentDescription("按云板「设置 → 语音、回车与文字 → 操作按钮与快捷指令」中选择的动作执行，默认触发语音输入。")
    static let openAppWhenRun: Bool = true

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        let raw = UserDefaults.standard.string(forKey: PadActionButtonAction.storageKey)
        let action = raw.flatMap(PadActionButtonAction.init(rawValue:)) ?? .voice
        YunPadActionBridge.shared.enqueue(action)
        return .result()
    }
}

struct YunPadAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: TriggerYunPadVoiceInputIntent(),
            phrases: [
                "用 \(.applicationName) 语音输入",
                "在 \(.applicationName) 开始语音输入"
            ],
            shortTitle: "语音输入",
            systemImageName: "mic.fill"
        )
        AppShortcut(
            intent: RunYunPadActionButtonIntent(),
            phrases: [
                "执行 \(.applicationName) 操作按钮",
                "运行 \(.applicationName) 快捷动作"
            ],
            shortTitle: "操作按钮动作",
            systemImageName: "bolt.circle.fill"
        )
    }
}

extension PadActionButtonAction {
    var displayName: String {
        switch self {
        case .voice: "语音输入（跟随默认）"
        case .macVoice: "Mac 语音（F6）"
        case .phoneDictation: "iPhone 麦克风"
        case .returnKey: "发送回车"
        case .undo: "撤回"
        case .liveView: "打开随身看屏"
        case .screenCapture: "打开远程截屏"
        }
    }

    var shortDisplayName: String {
        switch self {
        case .voice: "语音输入"
        case .macVoice: "Mac 语音"
        case .phoneDictation: "iPhone 麦克风"
        case .returnKey: "发送回车"
        case .undo: "撤回"
        case .liveView: "随身看屏"
        case .screenCapture: "远程截屏"
        }
    }

    func subtitle(phoneDictation: Bool) -> String {
        switch self {
        case .voice:
            phoneDictation ? "当前默认：用 iPhone 麦克风触发 Mac 听写" : "当前默认：向 Mac 发送 F6"
        case .macVoice:
            "向 Mac 发送 F6 开始或结束语音输入"
        case .phoneDictation:
            "将 iPhone 声音传至 Mac，触发微信输入法听写"
        case .returnKey:
            "使用主面板当前的回车按键设置"
        case .undo:
            "向 Mac 发送撤回（⌘Z 或当前应用对应按键）"
        case .liveView:
            "切换到随身看屏实时查看目标窗口"
        case .screenCapture:
            "定格 Mac 当前屏幕进行框选与标注"
        }
    }

    var systemImage: String {
        switch self {
        case .voice: "mic.fill"
        case .macVoice: "waveform"
        case .phoneDictation: "iphone"
        case .returnKey: "return"
        case .undo: "arrow.uturn.backward"
        case .liveView: "display"
        case .screenCapture: "camera.viewfinder"
        }
    }
}

struct ActionButtonSettingsView: View {
    @Binding var action: PadActionButtonAction
    let phoneDictation: Bool

    var body: some View {
        Form {
            Section {
                ForEach(PadActionButtonAction.allCases) { item in
                    Button {
                        action = item
                        HapticEngine.shared.play(.keyTap)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.systemImage)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(item == action ? Color.accentColor : Color.secondary)
                                .frame(width: 28)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.displayName)
                                    .font(.body)
                                    .foregroundStyle(.primary)
                                Text(item.subtitle(phoneDictation: phoneDictation))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            if item == action {
                                Image(systemName: "checkmark")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.tint)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("yunpad.actionButton.\(item.rawValue)")
                    .accessibilityAddTraits(item == action ? .isSelected : [])
                }
            } header: {
                Text("操作按钮动作")
            } footer: {
                Text("在快捷指令中绑定「执行云板操作按钮动作」后，可随时在此切换动作，无需重新修改系统设置。")
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("1. 打开系统「设置 → 操作按钮」，滑动到「快捷指令」。")
                    Text("2. 搜索「云板」，选择「语音输入」或「操作按钮动作」。")
                    Text("3. 若只想在云板前台生效，可在快捷指令 App 中先添加「获取当前 App」，判断为「云板」时执行上述动作，否则执行静音等常用操作。")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 4)

                ShortcutsLink()
                    .shortcutsLinkStyle(.automatic)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 4)
            } header: {
                Text("绑定到 iPhone 操作按钮")
            }
        }
        .navigationTitle("操作按钮与快捷指令")
    }
}
