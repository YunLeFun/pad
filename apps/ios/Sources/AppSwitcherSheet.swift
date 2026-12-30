import PadClientCore
import PadProtocol
import SwiftUI
import UIKit

struct AppSwitcherSheet: View {
    let client: PadLANClient
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var query = ""
    @State private var reordering = false

    @AppStorage("yunpad.appSwitcher.sort") private var sort = PadAppSort.recent
    @AppStorage("yunpad.appSwitcher.pins") private var pins = PadAppPins()

    private func isFrontmost(_ app: PadRunningApp) -> Bool {
        if app.bundleIdentifier.lowercased().hasPrefix("hwnd:") {
            return app.isFrontmost
        }
        if let frontmost = client.hostFrontmostBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !frontmost.isEmpty {
            return app.bundleIdentifier.caseInsensitiveCompare(frontmost) == .orderedSame
        }
        return app.isFrontmost
    }

    private func appRow(_ app: PadRunningApp) -> some View {
        let pinned = pins.contains(app)
        let frontmost = isFrontmost(app)
        return Button {
            guard !reordering else { return }
            HapticEngine.shared.play(.click)
            client.activateApp(bundleIdentifier: app.bundleIdentifier)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                MacAppIcon(data: app.iconPNG)
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Text(app.name)
                        .font(.body.weight(frontmost ? .semibold : .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    if app.isHidden {
                        Text("已隐藏")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
                Spacer(minLength: 8)
                if pinned && !reordering {
                    Image(systemName: "pin.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("已置顶")
                }
                if frontmost {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(.tint)
                        .accessibilityLabel("当前前台")
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 2, leading: 20, bottom: 2, trailing: 20))
        .contextMenu { pinAction(app) }
        .swipeActions(edge: .leading) { pinAction(app).tint(.orange) }
        .accessibilityIdentifier("yunpad.appSwitcher.row.\(app.bundleIdentifier)")
    }

    @ViewBuilder private func pinAction(_ app: PadRunningApp) -> some View {
        if !reordering {
            let pinned = pins.contains(app)
            Button(pinned ? "取消置顶" : "置顶", systemImage: pinned ? "pin.slash" : "pin") {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                    pins.toggle(app)
                }
            }
        }
    }

    var body: some View {
        let filteredApps = pins.ordered(client.runningApps, by: sort, query: query)
        let pinnedApps = Array(filteredApps.prefix(while: pins.contains))
        var seenPinKeys = Set<String>()
        let uniquePinnedApps = pinnedApps.filter { seenPinKeys.insert(PadAppPins.pinKey(for: $0)).inserted }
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
                    List {
                        // Keep one identity per app as it moves across the pin boundary.
                        ForEach(reordering ? uniquePinnedApps : filteredApps) { app in
                            appRow(app)
                                .moveDisabled(!reordering)
                        }
                        .onMove { offsets, destination in
                            guard reordering else { return }
                            var reordered = uniquePinnedApps
                            reordered.move(fromOffsets: offsets, toOffset: destination)
                            pins.reorderVisiblePins(reordered)
                        }
                    }
                    .environment(\.editMode, .constant(reordering ? .active : .inactive))
                    .listStyle(.plain)
                    .accessibilityIdentifier("yunpad.appSwitcher.list")
                }
            }
            .onChange(of: uniquePinnedApps.count) { _, count in
                if count < 2 { reordering = false }
            }
            .navigationTitle(reordering ? "调整置顶顺序" : "切换应用")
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
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if uniquePinnedApps.count > 1 {
                            Button("调整置顶顺序", systemImage: "arrow.up.arrow.down.circle") {
                                withAnimation { reordering = true }
                            }
                            .accessibilityIdentifier("yunpad.appSwitcher.reorder")
                        }
                        Picker("排序方式", selection: $sort) {
                            Text("最近使用").tag(PadAppSort.recent)
                            Text("按名称排序").tag(PadAppSort.name)
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Label("排序方式", systemImage: "arrow.up.arrow.down")
                    }
                    .disabled(reordering)
                    .accessibilityIdentifier("yunpad.appSwitcher.sort")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        if reordering { withAnimation { reordering = false } }
                        else { dismiss() }
                    }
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
    var size: CGFloat = 32

    var body: some View {
        if let data, let image = UIImage(data: data) {
            Image(uiImage: image)
                .renderingMode(.original)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 7 / 32, style: .continuous))
                .accessibilityHidden(true)
        } else {
            Image(systemName: fallback)
                .font(.system(size: size * 22 / 32))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}
