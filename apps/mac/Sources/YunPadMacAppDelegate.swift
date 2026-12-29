import AppKit
import PadHostCore

/// Coordinates menu bar server lifecycle and floating approval panels.
@MainActor
final class YunPadMacAppDelegate: NSObject, NSApplicationDelegate {
    let server = PadLANServer()
    let permissions = PermissionMonitor()
    let floatingPad = FloatingPadController()

    private let pairingPanel = PairingApprovalPanelController()
    private let reminderPanel = BluetoothReminderApprovalPanelController()
    private let screenCapturePermissionPanel = ScreenCapturePermissionPanelController()

    private enum CleanupState {
        case idle
        case inProgress
        case finished
    }
    private var cleanupState: CleanupState = .idle

    func applicationDidFinishLaunching(_ notification: Notification) {
        server.onPendingDeviceChanged = { [weak self] pending in
            guard let self else { return }
            self.pairingPanel.update(
                pendingDevice: pending,
                onApprove: { [weak self] id in self?.server.approvePendingDevice(id: id) },
                onReject: { [weak self] id in self?.server.rejectPendingDevice(id: id) }
            )
        }
        server.onBluetoothReminderChanged = { [weak self] reminder in
            guard let self else { return }
            self.reminderPanel.update(
                reminder: reminder,
                onApprove: { [weak self] service in self?.server.approveReminder(service: service) },
                onReject: { [weak self] in self?.server.stopReminder() }
            )
        }
        server.onScreenCapturePermissionRequested = { [weak self] in
            // Show the explanatory panel without also jumping straight into System Settings.
            self?.screenCapturePermissionPanel.present()
        }
        server.start()
        #if !DEBUG
        MacUpdates.shared.startUpdater()
        #endif
    }

    func bringPairingPanelToFront() {
        pairingPanel.bringToFront()
    }

    func bringReminderPanelToFront() {
        reminderPanel.bringToFront()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            handleDeepLink(url)
        }
    }

    private func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "yunpad",
              url.host?.lowercased() == "pad" else {
            return
        }
        switch url.path.lowercased() {
        case "", "/", "/toggle":
            floatingPad.toggle(server: server, permissions: permissions)
        case "/show":
            floatingPad.show(server: server, permissions: permissions)
        case "/hide":
            floatingPad.hide()
        default:
            break
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        switch cleanupState {
        case .finished:
            return .terminateNow
        case .inProgress:
            return .terminateLater
        case .idle:
            cleanupState = .inProgress
            pairingPanel.dismiss()
            reminderPanel.dismiss()
            screenCapturePermissionPanel.dismiss()
            floatingPad.hide()
            permissions.stopPolling()
            server.stop { [weak self] in
                self?.cleanupState = .finished
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        pairingPanel.dismiss()
        reminderPanel.dismiss()
        screenCapturePermissionPanel.dismiss()
        floatingPad.hide()
        permissions.stopPolling()
    }
}
