import SwiftUI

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
