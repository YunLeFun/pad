import PadClientCore
import PadProtocol
import SwiftUI
import UIKit

struct AppSwitcherSheet: View {
    let client: PadLANClient
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var filteredApps: [PadRunningApp] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return client.runningApps }
        return client.runningApps.filter { app in
            app.name.localizedCaseInsensitiveContains(trimmed)
                || app.bundleIdentifier.localizedCaseInsensitiveContains(trimmed)
        }
    }

    private func isFrontmost(_ app: PadRunningApp) -> Bool {
        if let frontmost = client.hostFrontmostBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !frontmost.isEmpty {
            return app.bundleIdentifier.caseInsensitiveCompare(frontmost) == .orderedSame
        }
        return app.isFrontmost
    }

    var body: some View {
        NavigationStack {
            Group {
                if client.isLoadingRunningApps && client.runningApps.isEmpty {
                    ProgressView("正在读取 Mac 应用…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if filteredApps.isEmpty {
                    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        ContentUnavailableView(
                            "暂无可切换的应用",
                            systemImage: "macwindow",
                            description: Text("请确认 Mac 端已打开常规应用。")
                        )
                    } else {
                        ContentUnavailableView.search(text: query)
                    }
                } else {
                    List(filteredApps) { app in
                        let frontmost = isFrontmost(app)
                        Button {
                            HapticEngine.shared.play(.click)
                            client.activateApp(bundleIdentifier: app.bundleIdentifier)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                MacAppIcon(data: app.iconPNG)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(app.name)
                                        .font(.body.weight(frontmost ? .semibold : .regular))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    if app.isHidden {
                                        Text("已隐藏")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 8)
                                if frontmost {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.tint)
                                        .accessibilityLabel("当前前台")
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("yunpad.appSwitcher.row.\(app.bundleIdentifier)")
                    }
                    .listStyle(.insetGrouped)
                    .accessibilityIdentifier("yunpad.appSwitcher.list")
                }
            }
            .navigationTitle("切换应用")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $query,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "搜索运行中的应用"
            )
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        client.requestRunningApps()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(client.isLoadingRunningApps || !client.isConnected)
                    .accessibilityLabel("刷新应用列表")
                    .accessibilityIdentifier("yunpad.appSwitcher.refresh")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .accessibilityIdentifier("yunpad.appSwitcher.done")
                }
            }
            .task {
                client.requestRunningApps()
            }
            .onChange(of: client.isConnected) { _, connected in
                if !connected { dismiss() }
            }
        }
    }
}

struct MacAppIcon: View {
    let data: Data?
    var fallback = "app.dashed"

    var body: some View {
        if let data, let image = UIImage(data: data) {
            Image(uiImage: image)
                .renderingMode(.original)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
        } else {
            Image(systemName: fallback)
                .font(.system(size: 22))
                .foregroundStyle(.secondary)
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
        }
    }
}
