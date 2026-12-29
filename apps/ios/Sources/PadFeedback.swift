import PadClientCore
import SwiftUI
import UIKit

/// A press only changes the rendering of the pressed control.
struct PadPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.955 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.15), value: configuration.isPressed)
    }
}

struct LinkDiagnostics: View {
    let client: PadLANClient

    private func milliseconds(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1))) + " ms"
    }

    var body: some View {
        Section {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                VStack(spacing: 12) {
                    LabeledContent("连接策略", value: "自动最优")
                    LabeledContent(
                        "当前通路",
                        value: client.isConnected ? (client.linkInfo?.medium.displayName ?? "本地网络") : "未连接"
                    )
                    if client.isConnected {
                        if let interfaceName = client.linkInfo?.interfaceName, !interfaceName.isEmpty {
                            LabeledContent("本地接口", value: interfaceName)
                        }
                        if let remoteAddress = client.linkInfo?.remoteAddress, !remoteAddress.isEmpty {
                            LabeledContent("电脑地址", value: remoteAddress)
                        }
                        LabeledContent(
                            "点对点扫描",
                            value: client.isBrowsingPausedForLink
                                ? "已自动暂停"
                                : (client.linkInfo?.medium.requiresPeerToPeer == true ? "点对点传输中" : "运行中")
                        )
                        Divider()
                    }
                    LabeledContent("指针与滚动", value: !client.isConnected ? "未连接" : client.usingMotionUDP ? "UDP" : "TCP")
                    if client.isConnected {
                        LabeledContent("点击与按键", value: "TCP")
                    }
                    if client.usingMotionUDP, let report = client.motionTiming {
                        Divider()
                        LabeledContent("往返中位数", value: milliseconds(report.median))
                        LabeledContent("往返 P95", value: milliseconds(report.p95))
                        if let jitter = report.jitter {
                            LabeledContent("抖动", value: milliseconds(jitter))
                        }
                        Text("最近 \(report.count) 个有效回包").font(.caption).foregroundStyle(.secondary)
                    } else if client.usingMotionUDP {
                        Text("在触控区滑动几秒，再回来查看。").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .monospacedDigit()
            }
        } header: {
            Text("连接质量")
        } footer: {
            Text("连接 Mac 时优先使用 USB 或局域网 Wi-Fi，无法连接时会尝试点对点直连（AWDL）。通过 USB 或局域网连接后，云板会自动暂停后台扫描以减少抖动。往返时间统计最近 120 个 UDP 回包，不含重传与屏幕显示延迟。")
        }
    }
}

struct ConnectionStatusPopover: View {
    let client: PadLANClient
    let onRetry: () -> Void
    let onConnectHost: (PadDiscoveredHost) -> Void
    let onDismiss: () -> Void

    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var activeIssue: PadNetworkIssue? {
        guard !client.isConnected else { return client.discoveryIssue }
        if case .failed = client.connectionState, let connectionIssue = client.connectionIssue {
            return connectionIssue
        }
        return client.discoveryIssue ?? client.connectionIssue
    }

    private var symbolName: String {
        guard let issue = activeIssue else {
            if client.isConnected { return "checkmark.circle.fill" }
            if case .connecting = client.connectionState { return "arrow.triangle.2.circlepath" }
            if case .awaitingApproval = client.connectionState { return "lock.badge.clock" }
            return "magnifyingglass"
        }
        switch issue.kind {
        case .localNetworkDenied: return "lock.shield.fill"
        case .transientReset, .networkUnavailable: return "wifi.exclamationmark"
        case .connectionLost, .other:
            return client.discoveryIssue != nil && client.connectionIssue == nil
                ? "wifi.exclamationmark"
                : "exclamationmark.triangle.fill"
        }
    }

    private var symbolColor: Color {
        guard let issue = activeIssue else {
            if client.isConnected { return .green }
            if case .awaitingApproval = client.connectionState { return .yellow }
            return .accentColor
        }
        if case .failed = client.connectionState, client.connectionIssue != nil {
            return .red
        }
        return issue.kind == .localNetworkDenied ? .red : .orange
    }

    private var titleText: String {
        if let issue = activeIssue { return issue.title }
        switch client.connectionState {
        case let .connected(name): return "已连接 \(name)"
        case let .connecting(name): return "正在连接 \(name)…"
        case let .awaitingApproval(name, _): return "等待 \(name) 确认…"
        case let .failed(message): return PadNetworkIssue.from(message: message, isDiscovery: false).title
        case .disconnected:
            return client.discoveredHosts.isEmpty ? "正在搜索局域网 Mac" : "发现 \(client.discoveredHosts.count) 台 Mac"
        }
    }

    private var guidanceText: String {
        if let issue = activeIssue { return issue.guidance }
        switch client.connectionState {
        case .connected:
            return "当前连接正常。"
        case .connecting:
            return "正在与 Mac 建立本地连接，请稍候。"
        case let .awaitingApproval(_, code):
            return "请在 Mac 弹窗核对设备码 \(code) 并允许连接。"
        case let .failed(message):
            return PadNetworkIssue.from(message: message, isDiscovery: false).guidance
        case .disconnected:
            return client.discoveredHosts.isEmpty
                ? "请确保 Mac 端云板正在运行，并与 iPhone 处于同一局域网。"
                : "可点击下方按钮连接已发现的 Mac，或重新搜索。"
        }
    }

    private var technicalDetails: String? {
        var lines: [String] = []
        if let connectionIssue = client.connectionIssue,
           !connectionIssue.technicalDetail.isEmpty,
           connectionIssue.technicalDetail != connectionIssue.guidance {
            lines.append("连接：\(connectionIssue.technicalDetail)")
        }
        if let discoveryIssue = client.discoveryIssue,
           !discoveryIssue.technicalDetail.isEmpty,
           discoveryIssue.technicalDetail != discoveryIssue.guidance {
            lines.append("搜索：\(discoveryIssue.technicalDetail)")
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    private var rememberedMatch: PadDiscoveredHost? {
        guard !client.isConnected,
              let name = client.lastConnectedHostName else { return nil }
        return client.discoveredHosts.first { $0.name == name }
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
                .frame(width: 296, height: 280)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: symbolName)
                    .font(.headline)
                    .foregroundStyle(symbolColor)
                Text(titleText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }

            Text(guidanceText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if activeIssue?.suggestsOpenSettings == true {
                VStack(spacing: 8) {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                        onDismiss()
                    } label: {
                        Text("前往系统设置")
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    retryButton(title: "重试搜索", prominent: false)
                }
            } else if let match = rememberedMatch {
                VStack(spacing: 8) {
                    Button {
                        onConnectHost(match)
                        onDismiss()
                    } label: {
                        Text("重新连接 \(match.name)")
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    retryButton(title: "重新搜索电脑", prominent: false)
                }
            } else if !client.isConnected || client.discoveryIssue != nil {
                retryButton(title: "重试搜索", prominent: true)
            }

            if let details = technicalDetails {
                DisclosureGroup("技术详情") {
                    Text(details)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 296, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: client.isRefreshingDiscovery)
    }

    @ViewBuilder
    private func retryButton(title: String, prominent: Bool) -> some View {
        let button = Button {
            HapticEngine.shared.play(.caretTick)
            onRetry()
        } label: {
            Group {
                if client.isRefreshingDiscovery {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在搜索…")
                    }
                } else {
                    Text(title)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 36)
        }
        .controlSize(.small)
        .disabled(client.isRefreshingDiscovery)
        .accessibilityIdentifier("yunpad.status.retry")

        if prominent {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered)
        }
    }
}

struct TouchpadConnectionStage: View {
    let client: PadLANClient
    let reserveGrip: Bool
    let onConnectHost: (PadDiscoveredHost) -> Void
    let onRetry: () -> Void
    let onDisconnect: () -> Void

    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private var orderedHosts: [PadDiscoveredHost] {
        guard let lastName = client.lastConnectedHostName else { return client.discoveredHosts }
        var hosts = client.discoveredHosts
        if let index = hosts.firstIndex(where: { $0.name == lastName }) {
            let match = hosts.remove(at: index)
            hosts.insert(match, at: 0)
        }
        return hosts
    }

    private var activeIssue: PadNetworkIssue? {
        if case .failed = client.connectionState {
            return client.connectionIssue ?? client.discoveryIssue
        }
        return client.discoveryIssue
    }

    private func formattedDeviceCode(_ code: String) -> String {
        guard code.count == 6 else { return code }
        let midpoint = code.index(code.startIndex, offsetBy: 3)
        return "\(code[..<midpoint]) \(code[midpoint...])"
    }

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < 185
            let ultraCompact = proxy.size.height < 145
            Group {
                switch client.connectionState {
                case _ where client.wakeAttempt != nil:
                    connectingView(hostName: client.wakeTargetName ?? "Mac", compact: compact)
                case let .awaitingApproval(hostName, deviceCode):
                    pairingView(hostName: hostName, deviceCode: deviceCode, compact: compact)
                case let .connecting(hostName):
                    connectingView(hostName: hostName, compact: compact)
                case .disconnected, .failed:
                    if !orderedHosts.isEmpty {
                        hostSelectionView(hosts: orderedHosts, compact: compact, ultraCompact: ultraCompact)
                    } else if let issue = activeIssue {
                        issueView(issue: issue, compact: compact, ultraCompact: ultraCompact)
                    } else {
                        searchingView(compact: compact)
                    }
                case .connected:
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, reserveGrip ? 26 : 14)
        }
    }

    private func pairingView(hostName: String, deviceCode: String, compact: Bool) -> some View {
        VStack(spacing: compact ? 8 : 12) {
            if !compact {
                HStack(spacing: 8) {
                    Image(systemName: "iphone")
                    Image(systemName: "chevron.right.2")
                        .font(.caption)
                        .symbolEffect(.pulse, isActive: !reduceMotion)
                    Image(systemName: hostSymbol(hostName, isWindows: client.isConnectedHostWindows))
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }

            Text(formattedDeviceCode(deviceCode))
                .font(.system(compact ? .title2 : .title, design: .monospaced).weight(.semibold))
                .tracking(3)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 20)
                .padding(.vertical, compact ? 6 : 10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(.white.opacity(colorScheme == .dark ? 0.14 : 0.6), lineWidth: 0.7)
                )

            Text("在「\(hostName)」弹窗核对设备码并允许")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)

            Button("取消") { onDisconnect() }
                .controlSize(.small)
                .padButtonStyle()
                .buttonBorderShape(.capsule)
                .accessibilityIdentifier("yunpad.pairing.cancel")
        }
    }

    private func connectingView(hostName: String, compact: Bool) -> some View {
        VStack(spacing: compact ? 8 : 12) {
            ProgressView()
                .controlSize(.regular)

            Text(client.wakeAttempt.map { "正在唤醒并连接 \(hostName) · \($0)/3" } ?? "正在连接 \(hostName)…")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Button("取消") { onDisconnect() }
                .controlSize(.small)
                .padButtonStyle()
                .buttonBorderShape(.capsule)
        }
    }

    @ViewBuilder
    private func hostSelectionView(hosts: [PadDiscoveredHost], compact: Bool, ultraCompact: Bool) -> some View {
        if hosts.count == 1, let host = hosts.first {
            Button {
                HapticEngine.shared.play(.click)
                onConnectHost(host)
            } label: {
                VStack(spacing: compact ? 6 : 10) {
                    if !ultraCompact {
                        Image(systemName: hostSymbol(host.name, isWindows: host.isWindows))
                            .font(.system(size: compact ? 24 : 30, weight: .light))
                            .foregroundStyle(Color.accentColor)
                    }

                    Text(host.name)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if case .failed = client.connectionState, let title = client.connectionIssue?.title {
                        Text(title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Text("轻点连接")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .capsuleSurface()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(PadPressStyle())
            .accessibilityLabel("连接 \(host.name)")
            .accessibilityIdentifier("yunpad.host.\(host.name)")
        } else {
            VStack(spacing: compact ? 8 : 12) {
                Text(activeIssue?.title ?? "选择要连接的 Mac")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                ViewThatFits(in: .horizontal) {
                    hostChipsRow(hosts: hosts)
                    ScrollView(.horizontal, showsIndicators: false) {
                        hostChipsRow(hosts: hosts)
                            .padding(.horizontal, 4)
                    }
                }
            }
        }
    }

    private func hostChipsRow(hosts: [PadDiscoveredHost]) -> some View {
        HStack(spacing: 10) {
            ForEach(hosts) { host in
                Button {
                    HapticEngine.shared.play(.click)
                    onConnectHost(host)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: hostSymbol(host.name, isWindows: host.isWindows))
                            .foregroundStyle(host.name == client.lastConnectedHostName ? Color.accentColor : Color.secondary)
                        Text(host.name)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                    }
                    .frame(minHeight: 44)
                }
                .padButtonStyle()
                .buttonBorderShape(.capsule)
                .accessibilityLabel("连接 \(host.name)")
                .accessibilityIdentifier("yunpad.host.\(host.name)")
            }
        }
    }

    private func issueView(issue: PadNetworkIssue, compact: Bool, ultraCompact: Bool) -> some View {
        VStack(spacing: compact ? 6 : 10) {
            if !ultraCompact {
                Image(systemName: issue.kind == .localNetworkDenied ? "lock.shield" : "wifi.exclamationmark")
                    .font(.system(size: compact ? 22 : 26, weight: .light))
                    .foregroundStyle(issue.kind == .localNetworkDenied ? Color.orange : Color.secondary)
            }

            Text(issue.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            if !compact {
                Text(issue.guidance)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }

            if issue.suggestsOpenSettings {
                HStack(spacing: 8) {
                    Button("前往系统设置") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                    }
                    .controlSize(.small)
                    .padButtonStyle(prominent: true)
                    .buttonBorderShape(.capsule)

                    Button("重试搜索") {
                        HapticEngine.shared.play(.caretTick)
                        onRetry()
                    }
                        .controlSize(.small)
                        .padButtonStyle()
                        .buttonBorderShape(.capsule)
                        .accessibilityIdentifier("yunpad.stage.retry")
                }
            } else {
                Button("重试搜索") {
                    HapticEngine.shared.play(.caretTick)
                    onRetry()
                }
                    .controlSize(.small)
                    .padButtonStyle()
                    .buttonBorderShape(.capsule)
                    .accessibilityIdentifier("yunpad.stage.retry")
            }
        }
    }

    private func searchingView(compact: Bool) -> some View {
        VStack(spacing: compact ? 6 : 10) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: compact ? 22 : 26, weight: .light))
                .foregroundStyle(.secondary)
                .symbolEffect(.variableColor.iterative.reversing, isActive: !reduceMotion)

            Text("正在搜索局域网 Mac…")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if client.canWakeMac, let name = client.lastConnectedHostName {
                Button("唤醒 \(name)", systemImage: "sun.max.fill") { client.wakeMac() }
                    .lineLimit(1)
                    .controlSize(.small)
                    .padButtonStyle()
                    .buttonBorderShape(.capsule)
            } else if !compact {
                Text("请确认 Mac 端云板已打开")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
    }
}

struct CloudBadge: View {
    @State private var taps = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            taps += 1
            HapticEngine.shared.play(taps == 5 ? .voiceTrigger : .caretTick)
            if taps > 5 { taps = 0 }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(.blue.gradient)
                Image(systemName: taps == 5 ? "cloud.moon.fill" : "waveform")
                    .foregroundStyle(.white, .yellow)
                    .font(.title2.bold())
                    .symbolEffect(.bounce, options: .nonRepeating, value: reduceMotion ? 0 : taps)
                if taps == 5 {
                    ForEach(0..<5, id: \.self) { i in
                        Image(systemName: "sparkle")
                            .font(.system(size: 9)).foregroundStyle(.yellow)
                            .offset(y: -20).rotationEffect(.degrees(Double(i) * 72))
                    }
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(width: 52, height: 52)
            .animation(reduceMotion ? nil : .bouncy(duration: 0.46), value: taps == 5)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(taps == 5 ? "今晚，云朵替你值班" : "云板图标")
        .accessibilityIdentifier("yunpad.about.cloud")
    }
}

enum HostSelection {
    case connect(PadDiscoveredHost)
    case connectSaved(PadSavedHost)
    case connectDirect(host: String, port: UInt16, name: String?)
    case wake(PadSavedHost)
}

struct HostPicker: View {
    let client: PadLANClient
    let layoutName: String
    let select: (HostSelection) -> Void
    let disconnect: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var removing: PadSavedHost?
    @State private var directHost = ""
    @State private var directPort = ""
    @State private var directName = ""
    @State private var hasCompletedManualScan = false

    private var nearby: [PadDiscoveredHost] {
        let names = Set(client.savedHosts.map(\.name))
        return client.discoveredHosts.filter { !names.contains($0.name) }
    }

    private var parsedDirectPort: UInt16? {
        guard let value = UInt16(directPort.trimmingCharacters(in: .whitespacesAndNewlines)), value > 0 else {
            return nil
        }
        return value
    }

    private var canConnectDirect: Bool {
        !directHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && parsedDirectPort != nil
    }

    var body: some View {
        NavigationStack {
            List {
                if !client.savedHosts.isEmpty {
                    Section {
                        ForEach(client.savedHosts) { host in
                            savedRow(host)
                                .swipeActions {
                                    Button("移除", role: .destructive) { removing = host }
                                }
                        }
                    } header: {
                        Text("常用设备")
                    } footer: {
                        if let notice = client.standaloneWakeNotice { Text(notice) }
                        Text("每台电脑分别保存按键布局。长按首页电脑图标可快速切换，左滑可移除记录。")
                    }
                }
                Section {
                    ForEach(nearby) { host in
                        Button { select(.connect(host)) } label: {
                            HStack {
                                Label(host.name, systemImage: hostSymbol(host.name, isWindows: host.isWindows))
                                Spacer()
                                Text(host.isWindows ? "Windows" : "Mac")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    if nearby.isEmpty {
                        nearbyEmptyState
                    }
                    Button {
                        HapticEngine.shared.play(.caretTick)
                        client.retryDiscovery()
                    } label: {
                        if client.isRefreshingDiscovery {
                            HStack(spacing: 8) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("正在搜索…")
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            HStack {
                                Label("重新搜索", systemImage: "arrow.clockwise")
                                Spacer()
                                if hasCompletedManualScan && nearby.isEmpty && client.discoveryIssue == nil {
                                    Text("未发现新设备")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                    .disabled(client.isRefreshingDiscovery)
                    .accessibilityIdentifier("yunpad.hostPicker.retry")
                } header: {
                    HStack(spacing: 6) {
                        Text("附近的电脑（Mac / Windows）")
                        if client.isRefreshingDiscovery {
                            ProgressView()
                                .controlSize(.mini)
                        }
                    }
                }
                Section {
                    TextField("IP 地址或主机名（如 192.168.1.20）", text: $directHost)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("端口号（见 Windows 托盘连接信息）", text: $directPort)
                        .keyboardType(.numberPad)
                    TextField("备注名称（可选）", text: $directName)
                    Button {
                        guard let port = parsedDirectPort else { return }
                        select(.connectDirect(
                            host: directHost,
                            port: port,
                            name: directName.isEmpty ? nil : directName
                        ))
                    } label: {
                        Label("直连此电脑", systemImage: "cable.connector.horizontal")
                    }
                    .disabled(!canConnectDirect)
                } header: {
                    Text("手动直连（Windows / 跨网段）")
                } footer: {
                    Text("当路由器开启 AP 隔离或防火墙拦截 mDNS 发现时，可输入电脑的局域网 IP 和端口直接连接。")
                }
                if client.activeSessionID != nil || client.wakeAttempt != nil {
                    Button(client.isConnected ? "断开连接" : "取消连接", role: .destructive) {
                        disconnect()
                    }
                }
            }
            .refreshable {
                HapticEngine.shared.play(.caretTick)
                await client.refreshDiscovery()
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: client.isRefreshingDiscovery)
            .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: nearby.map(\.id))
            .onChange(of: client.isRefreshingDiscovery) { oldValue, newValue in
                if oldValue && !newValue {
                    hasCompletedManualScan = true
                    if !nearby.isEmpty || client.savedHosts.contains(where: { saved in
                        client.discoveredHosts.contains(where: { $0.name == saved.name })
                    }) {
                        HapticEngine.shared.play(.click)
                    }
                }
            }
            .onAppear { client.setHostPickerOpen(true) }
            .onDisappear { client.setHostPickerOpen(false) }
            .navigationTitle("连接电脑")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .alert("移除常用设备？", isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }
            ), presenting: removing) { host in
                Button("移除", role: .destructive) {
                    if client.isConnected, client.layoutHostID == host.id { disconnect() }
                    client.forget(host)
                }
                Button("取消", role: .cancel) {}
            } message: { host in
                Text("将从这台 iPhone 移除 \(host.name) 的连接记录并断开与它的连接。电脑端的信任设置不变。")
            }
        }
    }

    @ViewBuilder
    private var nearbyEmptyState: some View {
        if client.isRefreshingDiscovery {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text("正在搜索附近的电脑…")
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
        } else if let issue = client.discoveryIssue {
            VStack(alignment: .leading, spacing: 6) {
                Label {
                    Text(issue.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                } icon: {
                    Image(systemName: issue.kind == .localNetworkDenied ? "lock.shield.fill" : "wifi.exclamationmark")
                        .foregroundStyle(issue.kind == .localNetworkDenied ? .red : .orange)
                }
                Text(issue.guidance)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if issue.suggestsOpenSettings {
                    Button("前往系统设置") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .padding(.top, 2)
                }
            }
            .padding(.vertical, 4)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text(client.savedHosts.isEmpty ? "暂未发现附近的电脑" : "暂未发现其他电脑")
                    .foregroundStyle(.secondary)
                if client.discoveredHosts.isEmpty {
                    Text("请确认电脑端云板已打开，并允许手机访问「本地网络」。连接 Mac 时也可使用 USB，或开启两端的 Wi-Fi 和蓝牙进行点对点直连。")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func savedRow(_ host: PadSavedHost) -> some View {
        let current = client.isConnected && client.layoutHostID == host.id
        let live = client.discoveredHosts.first { $0.name == host.name }
        let isWindows = host.isWindows || live?.isWindows == true || (current && client.isConnectedHostWindows)
        let platformLabel = isWindows ? "Windows" : "Mac"
        let waking = client.standaloneWakeID == host.id || client.wakeTargetName == host.name
        let statusText: String = if current {
            "\(platformLabel) · 已连接 · \(layoutName)"
        } else if waking {
            "\(platformLabel) · 正在唤醒…"
        } else if let directHost = host.directHost, let directPort = host.directPort, host.isDirect {
            "\(platformLabel) · 直连 · \(directHost):\(directPort)"
        } else if live != nil {
            "\(platformLabel) · 已发现"
        } else {
            "\(platformLabel) · \(client.isRefreshingDiscovery ? "正在搜索…" : "离线")"
        }
        return HStack(spacing: 12) {
            Image(systemName: hostSymbol(host.name, isWindows: isWindows))
                .font(.title3).foregroundStyle(current ? Color.accentColor : .secondary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(host.name).font(.body.weight(.medium))
                Text(statusText)
                    .font(.caption).foregroundStyle(.secondary)
                if current, let app = client.hostFrontmostApp {
                    Text("前台应用 · " + app).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if current {
                Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
            } else {
                if live != nil || host.isDirect {
                    Button(client.isConnected ? "切换" : "连接") {
                        if host.isDirect {
                            select(.connectSaved(host))
                        } else if let live {
                            select(.connect(live))
                        } else {
                            select(.connectSaved(host))
                        }
                    }
                    .buttonStyle(.bordered)
                }
                if !host.isDirect {
                    Menu {
                        Button("仅唤醒", systemImage: "sun.max") { client.wakeOnly(host) }
                            .disabled(client.standaloneWakeID != nil || client.wakeAttempt != nil)
                        Button("唤醒并连接", systemImage: "bolt.horizontal") { select(.wake(host)) }
                    } label: {
                        if live == nil {
                            Label("唤醒", systemImage: "sun.max")
                        } else {
                            Image(systemName: "sun.max").frame(minWidth: 32, minHeight: 32)
                        }
                    }
                    .accessibilityLabel("唤醒 \(host.name)")
                    .buttonStyle(.bordered)
                    .disabled(client.wakeTargetName == host.name)
                }
            }
        }
        .controlSize(.small)
        .padding(.vertical, 3)
        .accessibilityIdentifier("yunpad.host.\(host.id)")
    }
}
