import AppKit
import PadHostCore
import PadProtocol
import SwiftUI

@MainActor
private final class PairingApprovalPanelController {
    private var panel: NSPanel?

    func update(
        pendingDevice: PadPendingDevice?,
        onApprove: @escaping @MainActor () -> Void,
        onReject: @escaping @MainActor () -> Void
    ) {
        guard let pendingDevice else {
            dismiss()
            return
        }

        let contentView = PairingApprovalView(
            device: pendingDevice,
            onApprove: onApprove,
            onReject: onReject
        )

        if let panel {
            panel.contentView = NSHostingView(rootView: contentView)
            panel.center()
            panel.orderFrontRegardless()
            return
        }

        let hosting = NSHostingView(rootView: contentView)
        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 196),
            styleMask: [.titled, .nonactivatingPanel, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        newPanel.title = "云板设备配对请求"
        newPanel.level = .floating
        newPanel.isFloatingPanel = true
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        newPanel.contentView = hosting
        newPanel.center()
        newPanel.orderFrontRegardless()
        panel = newPanel
    }

    func dismiss() {
        panel?.orderOut(nil)
        panel = nil
    }
}

private struct PairingApprovalView: View {
    let device: PadPendingDevice
    let onApprove: @MainActor () -> Void
    let onReject: @MainActor () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("「\(device.name)」请求控制此 Mac")
                        .font(.headline)
                        .lineLimit(2)
                    Text("请核对 iPhone 上显示的设备码")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Spacer()
                Text(device.shortCode)
                    .font(.system(size: 28, weight: .bold, design: .monospaced))
                    .tracking(4)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Spacer()
            }

            HStack {
                Button("拒绝", role: .cancel) {
                    onReject()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("允许并记住") {
                    onApprove()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .frame(width: 340)
    }
}

@MainActor
private final class ScreenCapturePermissionPanelController {
    private var panel: NSPanel?
    private var pollTask: Task<Void, Never>?

    func present() {
        if MacScreenCaptureProvider().hasScreenCapturePermission {
            dismiss()
            return
        }

        let contentView = ScreenCapturePermissionView(
            onOpenSettings: { [weak self] in
                MacScreenCaptureProvider().requestScreenCapturePermission()
                Self.openScreenCaptureSettings()
                self?.startPollingIfNeeded()
            },
            onDismiss: { [weak self] in
                self?.dismiss()
            }
        )

        if let panel {
            panel.contentView = NSHostingView(rootView: contentView)
            panel.center()
            panel.orderFrontRegardless()
            startPollingIfNeeded()
            return
        }

        let hosting = NSHostingView(rootView: contentView)
        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 224),
            styleMask: [.titled, .nonactivatingPanel, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        newPanel.title = "云板需要屏幕录制权限"
        newPanel.level = .floating
        newPanel.isFloatingPanel = true
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        newPanel.contentView = hosting
        newPanel.center()
        newPanel.orderFrontRegardless()
        panel = newPanel
        startPollingIfNeeded()
    }

    func dismiss() {
        pollTask?.cancel()
        pollTask = nil
        panel?.orderOut(nil)
        panel = nil
    }

    static func openScreenCaptureSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    private func startPollingIfNeeded() {
        guard pollTask == nil else { return }
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled, let self else { return }
                if MacScreenCaptureProvider().hasScreenCapturePermission {
                    self.dismiss()
                    return
                }
            }
        }
    }
}

private struct ScreenCapturePermissionView: View {
    let onOpenSettings: @MainActor () -> Void
    let onDismiss: @MainActor () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "camera.viewfinder")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("开启「屏幕录制」以使用远程截屏与随身看屏")
                        .font(.headline)
                        .lineLimit(2)
                    Text("画面仅在本地局域网加密传输，退出即停止采集并销毁")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("1. 在「系统设置 → 隐私与安全性 → 屏幕录制」中开启「云板」")
                Text("2. 如系统提示需重启云板，重启后在手机端重试即可")
            }
            .font(.callout)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            HStack {
                Button("稍后", role: .cancel) {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("打开系统设置") {
                    onOpenSettings()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .frame(width: 380)
    }
}

@MainActor
final class YunPadMacAppDelegate: NSObject, NSApplicationDelegate {
    let server = PadLANServer()
    private let pairingPanel = PairingApprovalPanelController()
    private let screenCapturePermissionPanel = ScreenCapturePermissionPanelController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        server.onPendingDeviceChanged = { [weak self] pending in
            guard let self else { return }
            self.pairingPanel.update(
                pendingDevice: pending,
                onApprove: { [weak self] in self?.server.approvePendingDevice() },
                onReject: { [weak self] in self?.server.rejectPendingDevice() }
            )
        }
        server.onScreenCapturePermissionRequested = { [weak self] in
            guard let self else { return }
            self.screenCapturePermissionPanel.present()
            ScreenCapturePermissionPanelController.openScreenCaptureSettings()
        }
        server.start()
    }

    private var didFinishCleanup = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !didFinishCleanup else { return .terminateNow }
        pairingPanel.dismiss()
        screenCapturePermissionPanel.dismiss()
        server.stop { [weak self] in
            self?.didFinishCleanup = true
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        pairingPanel.dismiss()
        screenCapturePermissionPanel.dismiss()
    }
}

@main
struct YunPadMacApp: App {
    #if DEBUG
    init() {
        if ProcessInfo.processInfo.arguments.contains("--motion-lan-only") {
            UserDefaults.standard.set(true, forKey: "yunpad.localNetworkOnly")
        }
    }
    #endif

    @AppStorage("yunpad.localNetworkOnly") private var localNetworkOnly = false
    @NSApplicationDelegateAdaptor(YunPadMacAppDelegate.self) private var appDelegate
    @State private var accessibilityGranted = MacCGEventInjector.hasAccessibilityPermission
    @State private var screenCaptureGranted = MacScreenCaptureProvider().hasScreenCapturePermission

    private var server: PadLANServer {
        appDelegate.server
    }

    private var menuBarIcon: String {
        if server.pendingDevice != nil {
            return "lock.badge.clock"
        }
        if server.isLiveViewActive {
            return "eye.fill"
        }
        if server.isFocusNavActive {
            return "viewfinder"
        }
        return server.connectedDeviceName == nil ? "hand.tap" : "hand.tap.fill"
    }

    var body: some Scene {
        MenuBarExtra("云板", systemImage: menuBarIcon) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Circle()
                        .fill(server.isRunning ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                    Text(statusText)
                        .font(.headline)
                }

                if let pending = server.pendingDevice {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("待授权：\(pending.name)（\(pending.shortCode)）")
                            .font(.caption.weight(.semibold))
                        HStack {
                            Button("拒绝") {
                                server.rejectPendingDevice()
                            }
                            .controlSize(.small)
                            Spacer()
                            Button("允许并记住") {
                                server.approvePendingDevice()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    .padding(8)
                    .background(Color.yellow.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                if let device = server.connectedDeviceName {
                    LabeledContent("已连接", value: device)
                }
                if let reminder = server.bluetoothReminder {
                    let service = reminder.service
                    VStack(alignment: .leading, spacing: 6) {
                        Label("后台智能提醒 · 实验", systemImage: "bell.badge")
                            .font(.caption.bold())
                        Text(reminder.device + " · " + reminder.status).font(.caption)
                        if !reminder.approved {
                            Text("请核对 iPhone 设置中的蓝牙码").font(.caption)
                            Text(reminder.code).font(.title2.monospacedDigit().bold()).tracking(3)
                        }
                        HStack {
                            Button(reminder.approved ? "关闭提醒" : "拒绝") { server.stopReminder() }
                            if !reminder.approved {
                                Button("号码一致，开启") { server.approveReminder(service: service) }
                                    .buttonStyle(.borderedProminent)
                            }
                        }
                        .controlSize(.small)
                    }
                    .padding(8)
                    .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                }
                if server.isLiveViewActive {
                    HStack(spacing: 8) {
                        Image(systemName: "eye.fill")
                            .foregroundStyle(.indigo)
                        Text("正在随身看屏：\(server.liveViewTargetTitle ?? "桌面")")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Spacer()
                        Button("停止看屏", role: .destructive) {
                            server.stopLiveView()
                        }
                        .controlSize(.small)
                    }
                    .padding(8)
                    .background(Color.indigo.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                if server.isFocusNavActive {
                    HStack(spacing: 8) {
                        Image(systemName: "viewfinder")
                            .foregroundStyle(.blue)
                        Text("焦点导航中：\(server.focusNavCurrentTitle ?? server.frontmostAppName)")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Spacer()
                        Button("停止焦点", role: .destructive) {
                            server.stopFocusNavigation()
                        }
                        .controlSize(.small)
                    }
                    .padding(8)
                    .background(Color.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                if server.configuringMicrophone {
                    Text("请在微信输入法「语音输入」选择「云板 iPhone 麦克风」。设备保留两分钟，期间不采集手机声音。")
                        .font(.caption)
                    Button("结束配置") { server.cancelMicrophoneSetup() }
                } else {
                    Button("配置 iPhone 麦克风") { server.prepareMicrophoneSetup() }
                    if let error = server.microphoneSetupError {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                }
                Toggle("仅用局域网", isOn: $localNetworkOnly)
                    .onChange(of: localNetworkOnly) { _, _ in
                        server.stop()
                        server.start()
                    }
                LabeledContent("前台应用", value: server.frontmostAppName)
                LabeledContent("最近指令", value: server.lastCommandSummary)

                Button("推送验证到 iPhone") {
                    _ = server.requestClientApproval(
                        title: "确认敏感操作",
                        detail: "来自 Mac 云板的面容/触控安全验证请求",
                        requireBiometric: true
                    )
                }
                .disabled(server.connectedDeviceName == nil)
                if let status = server.lastApprovalStatus {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let error = server.lastError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Divider()

                HStack {
                    Text(accessibilityGranted ? "辅助功能已授权" : "辅助功能未授权")
                        .foregroundStyle(accessibilityGranted ? .green : .orange)
                    Spacer()
                    if !accessibilityGranted {
                        Button("去授权") {
                            MacCGEventInjector.requestAccessibilityPermission()
                            refreshAccessibilitySoon()
                        }
                    } else {
                        Button("刷新") {
                            accessibilityGranted = MacCGEventInjector.hasAccessibilityPermission
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(screenCaptureGranted ? "屏幕录制已授权" : "屏幕录制未授权")
                            .foregroundStyle(screenCaptureGranted ? .green : .secondary)
                        Spacer()
                        if !screenCaptureGranted {
                            Button("去授权") {
                                MacScreenCaptureProvider().requestScreenCapturePermission()
                                ScreenCapturePermissionPanelController.openScreenCaptureSettings()
                                refreshScreenCaptureSoon()
                            }
                        } else {
                            Button("刷新") {
                                screenCaptureGranted = MacScreenCaptureProvider().hasScreenCapturePermission
                            }
                        }
                    }
                    if !screenCaptureGranted {
                        Text("开启后支持手机端随身看屏、放大精裁、画圈标注与文字识别")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                if !server.trustedDevices.isEmpty {
                    Divider()
                    Text("已信任设备")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(server.trustedDevices) { device in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(device.name)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                Text(PadDeviceIdentity.shortCode(for: device.id))
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("取消信任") {
                                server.revokeTrustedDevice(id: device.id)
                            }
                            .font(.caption2)
                            .controlSize(.mini)
                        }
                    }
                }

                Divider()

                Text("本地测试触发")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("语音 F6") {
                        server.triggerLocal(.keyTap(keyCode: .f6, modifiers: [], emitModifierFlagsChanged: false))
                    }
                    Button("Fn") {
                        server.triggerLocal(.modifierTap(keyCode: .secondaryFn))
                    }
                    .help("模拟单按 Fn，可能触发系统功能。微信输入法建议使用 F6。")
                    Button("回车 ⏎") {
                        server.triggerLocal(.keyTap(keyCode: .returnKey, modifiers: [], emitModifierFlagsChanged: false))
                    }
                    Button("Tab") {
                        server.triggerLocal(.keyTap(keyCode: .tab, modifiers: [], emitModifierFlagsChanged: false))
                    }
                }

                Divider()

                Button("退出云板") {
                    NSApp.terminate(nil)
                }
                .keyboardShortcut("q")
            }
            .padding(12)
            .frame(width: 296)
            .onAppear {
                accessibilityGranted = MacCGEventInjector.hasAccessibilityPermission
                screenCaptureGranted = MacScreenCaptureProvider().hasScreenCapturePermission
            }
        }
        .menuBarExtraStyle(.window)
    }

    private var statusText: String {
        if let port = server.listeningPort, server.isRunning {
            return "云板运行中 (:\(port))"
        }
        return "正在启动局域网服务…"
    }

    private func refreshAccessibilitySoon() {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            accessibilityGranted = MacCGEventInjector.hasAccessibilityPermission
        }
    }

    private func refreshScreenCaptureSoon() {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            screenCaptureGranted = MacScreenCaptureProvider().hasScreenCapturePermission
        }
    }
}
