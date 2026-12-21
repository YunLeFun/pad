import AppKit
import Observation
import PadHostCore

/// Tracks macOS Accessibility and Screen Recording authorization state with lifecycle-safe updates.
@MainActor
@Observable
final class PermissionMonitor {
    private(set) var accessibilityGranted: Bool
    private(set) var screenCaptureGranted: Bool

    @ObservationIgnored nonisolated(unsafe) private var activationObserver: NSObjectProtocol?
    @ObservationIgnored private var pollTask: Task<Void, Never>?

    var allGranted: Bool {
        accessibilityGranted && screenCaptureGranted
    }

    init() {
        self.accessibilityGranted = MacCGEventInjector.hasAccessibilityPermission
        self.screenCaptureGranted = MacScreenCaptureProvider().hasScreenCapturePermission
        self.activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    deinit {
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
        }
        pollTask?.cancel()
    }

    func refresh() {
        accessibilityGranted = MacCGEventInjector.hasAccessibilityPermission
        screenCaptureGranted = MacScreenCaptureProvider().hasScreenCapturePermission
    }

    func requestAccessibility() {
        MacCGEventInjector.requestAccessibilityPermission()
        refresh()
        startBoundedPolling(durationSeconds: 30)
    }

    func requestScreenCapture() {
        MacScreenCaptureProvider().requestScreenCapturePermission()
        Self.openScreenCaptureSettings()
        refresh()
        startBoundedPolling(durationSeconds: 30)
    }

    func startBoundedPolling(durationSeconds: Int = 30) {
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            let deadline = ContinuousClock.now.advanced(by: .seconds(durationSeconds))
            while !Task.isCancelled && ContinuousClock.now < deadline {
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled, let self else { return }
                self.refresh()
                if self.allGranted {
                    self.pollTask = nil
                    return
                }
            }
            self?.pollTask = nil
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openScreenCaptureSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}
