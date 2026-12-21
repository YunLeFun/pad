import AppKit
import PadHostCore
import PadProtocol
import SwiftUI

/// Helper configuring non-activating floating utility panels with fitting-size updates.
@MainActor
private enum FloatingPanelPresenter {
    static func updateOrCreate<Content: View>(
        existing: inout NSPanel?,
        title: String,
        rootView: Content
    ) {
        let hosting = NSHostingView(rootView: rootView)
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize

        if let panel = existing {
            panel.title = title
            panel.contentView = hosting
            panel.setContentSize(size)
            panel.orderFrontRegardless()
            return
        }

        let newPanel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .nonactivatingPanel, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        newPanel.title = title
        newPanel.level = .floating
        newPanel.isFloatingPanel = true
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        newPanel.contentView = hosting
        newPanel.setContentSize(size)
        newPanel.center()
        newPanel.orderFrontRegardless()
        existing = newPanel
    }

    static func bringToFront(_ panel: NSPanel?) {
        guard let panel else { return }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    static func dismiss(_ panel: inout NSPanel?) {
        panel?.orderOut(nil)
        panel = nil
    }
}

@MainActor
final class PairingApprovalPanelController {
    private var panel: NSPanel?

    func update(
        pendingDevice: PadPendingDevice?,
        onApprove: @escaping @MainActor (UUID) -> Void,
        onReject: @escaping @MainActor (UUID) -> Void
    ) {
        guard let pendingDevice else {
            dismiss()
            return
        }

        let requestID = pendingDevice.id
        let view = PairingApprovalView(
            device: pendingDevice,
            onApprove: { onApprove(requestID) },
            onReject: { onReject(requestID) }
        )
        FloatingPanelPresenter.updateOrCreate(
            existing: &panel,
            title: "云板设备配对请求",
            rootView: view
        )
    }

    func bringToFront() {
        FloatingPanelPresenter.bringToFront(panel)
    }

    func dismiss() {
        FloatingPanelPresenter.dismiss(&panel)
    }
}

private struct PairingApprovalView: View {
    let device: PadPendingDevice
    let onApprove: @MainActor () -> Void
    let onReject: @MainActor () -> Void

    private var safeName: String {
        YunPadFormatters.sanitizedDeviceName(device.name, maxLength: 36)
    }

    var body: some View {
        ApprovalPanelLayout(
            icon: "iphone.gen3.radiowaves.left.and.right",
            iconTint: YunPadTheme.brandCobalt,
            title: "「\(safeName)」请求控制此 Mac",
            subtitle: "请确认 iPhone 上显示的 6 位设备码与此一致"
        ) {
            VerificationCodeView(code: device.shortCode, tint: YunPadTheme.brandCobalt)
        } footer: {
            Button("拒绝", role: .cancel) {
                onReject()
            }
            .keyboardShortcut(.cancelAction)

            Spacer()

            Button("允许并记住") {
                onApprove()
            }
            .approvalPrimaryButtonStyle()
        }
    }
}

@MainActor
final class BluetoothReminderApprovalPanelController {
    private var panel: NSPanel?

    func update(
        reminder: BluetoothReminderHost?,
        onApprove: @escaping @MainActor (UUID) -> Void,
        onReject: @escaping @MainActor () -> Void
    ) {
        guard let reminder, !reminder.approved else {
            dismiss()
            return
        }

        let service = reminder.service
        let view = BluetoothReminderApprovalView(
            deviceName: reminder.device,
            code: reminder.code,
            onApprove: { onApprove(service) },
            onReject: onReject
        )
        FloatingPanelPresenter.updateOrCreate(
            existing: &panel,
            title: "后台智能提醒蓝牙配对",
            rootView: view
        )
    }

    func bringToFront() {
        FloatingPanelPresenter.bringToFront(panel)
    }

    func dismiss() {
        FloatingPanelPresenter.dismiss(&panel)
    }
}

private struct BluetoothReminderApprovalView: View {
    let deviceName: String
    let code: String
    let onApprove: @MainActor () -> Void
    let onReject: @MainActor () -> Void

    private var safeName: String {
        YunPadFormatters.sanitizedDeviceName(deviceName, maxLength: 36)
    }

    var body: some View {
        ApprovalPanelLayout(
            icon: "bell.badge.fill",
            iconTint: YunPadTheme.brandCobalt,
            title: "「\(safeName)」请求开启后台智能提醒",
            subtitle: "请核对 iPhone 云板设置中显示的 6 位蓝牙码"
        ) {
            VerificationCodeView(code: code, tint: YunPadTheme.brandCobalt)
        } footer: {
            Button("拒绝", role: .cancel) {
                onReject()
            }
            .keyboardShortcut(.cancelAction)

            Spacer()

            Button("号码一致，开启") {
                onApprove()
            }
            .approvalPrimaryButtonStyle()
        }
    }
}

@MainActor
final class ScreenCapturePermissionPanelController {
    private var panel: NSPanel?
    private var pollTask: Task<Void, Never>?

    func present() {
        if MacScreenCaptureProvider().hasScreenCapturePermission {
            dismiss()
            return
        }

        let view = ScreenCapturePermissionView(
            onOpenSettings: { [weak self] in
                MacScreenCaptureProvider().requestScreenCapturePermission()
                PermissionMonitor.openScreenCaptureSettings()
                self?.startPollingIfNeeded()
            },
            onDismiss: { [weak self] in
                self?.dismiss()
            }
        )
        FloatingPanelPresenter.updateOrCreate(
            existing: &panel,
            title: "云板需要屏幕录制权限",
            rootView: view
        )
        startPollingIfNeeded()
    }

    func dismiss() {
        pollTask?.cancel()
        pollTask = nil
        FloatingPanelPresenter.dismiss(&panel)
    }

    private func startPollingIfNeeded() {
        guard pollTask == nil else { return }
        pollTask = Task { @MainActor [weak self] in
            let deadline = ContinuousClock.now.advanced(by: .seconds(120))
            while !Task.isCancelled && ContinuousClock.now < deadline {
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled, let self else { return }
                if MacScreenCaptureProvider().hasScreenCapturePermission {
                    self.dismiss()
                    return
                }
            }
            self?.pollTask = nil
        }
    }
}

private struct ScreenCapturePermissionView: View {
    let onOpenSettings: @MainActor () -> Void
    let onDismiss: @MainActor () -> Void

    var body: some View {
        ApprovalPanelLayout(
            icon: "camera.viewfinder",
            iconTint: YunPadTheme.brandCobalt,
            title: "开启「屏幕录制」以使用随身看屏与截屏",
            subtitle: "随身看屏走独立加密通道，关闭即停止采集；截屏仅在本地局域网传输"
        ) {
            VStack(alignment: .leading, spacing: 6) {
                Text("1. 在「系统设置 → 隐私与安全性 → 屏幕录制」中开启「云板」")
                Text("2. 如系统提示需重启云板，重启后在手机端重试即可")
            }
            .font(.callout)
            .foregroundStyle(.primary)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        } footer: {
            Button("稍后", role: .cancel) {
                onDismiss()
            }
            .keyboardShortcut(.cancelAction)

            Spacer()

            Button("打开系统设置") {
                onOpenSettings()
            }
            .approvalPrimaryButtonStyle()
        }
    }
}
