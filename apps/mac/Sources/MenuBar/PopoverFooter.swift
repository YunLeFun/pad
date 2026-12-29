import Sparkle
import SwiftUI

#if !DEBUG
@MainActor
enum MacUpdates {
    static let shared = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil
    )
}

private struct UpdateMenu: View {
    private let updater = MacUpdates.shared.updater
    @State private var canCheck = false
    @State private var automatic = MacUpdates.shared.updater.automaticallyChecksForUpdates
    @State private var download = MacUpdates.shared.updater.automaticallyDownloadsUpdates

    var body: some View {
        Menu("更新") {
            Button("检查更新…") { updater.checkForUpdates() }
                .disabled(!canCheck)
            Divider()
            Toggle("自动检查更新", isOn: $automatic)
                .onChange(of: automatic) { _, value in updater.automaticallyChecksForUpdates = value }
            Toggle("自动下载并安装", isOn: $download)
                .disabled(!automatic)
                .onChange(of: download) { _, value in updater.automaticallyDownloadsUpdates = value }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .font(.caption)
        .onReceive(updater.publisher(for: \.canCheckForUpdates)) { canCheck = $0 }
    }
}
#endif

/// Minimal footer displaying the dynamic app version and Quit shortcut.
struct PopoverFooter: View {
    let onQuit: () -> Void

    private var versionString: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        if let short, !short.isEmpty {
            return "v\(short)"
        }
        return "v0.1"
    }

    var body: some View {
        HStack {
            Text(versionString)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)

            #if !DEBUG
            UpdateMenu()
            #endif
            Spacer()

            Button(action: onQuit) {
                HStack(spacing: 4) {
                    Text("退出云板")
                        .font(.caption)
                    Text("⌘Q")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .keyboardShortcut("q")
        }
    }
}
