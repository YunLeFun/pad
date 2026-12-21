import AppKit
import Observation
import PadHostCore
import SwiftUI

private final class FloatingPadPanel: NSPanel {
    var allowsKeyFocus = false
    override var canBecomeKey: Bool { allowsKeyFocus }
    override var canBecomeMain: Bool { false }
}

/// Manages the borderless, non-activating Floating Pad utility panel on macOS.
@MainActor
@Observable
final class FloatingPadController {
    private static let expandedKey = "yunpad.floatingPadExpanded"
    private static let originXKey = "yunpad.floatingPadOriginX"
    private static let originYKey = "yunpad.floatingPadOriginY"

    private(set) var isVisible = false
    private(set) var isExpanded: Bool
    let store: FloatingPadStore
    let shortcutEditor = ShortcutEditorPanelController()

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var panel: FloatingPadPanel?
    @ObservationIgnored private var hostingView: NSHostingView<FloatingPadView>?
    @ObservationIgnored private var suppressMoveSave = false
    @ObservationIgnored nonisolated(unsafe) private var moveObserver: NSObjectProtocol?

    var currentPanelFrame: NSRect? {
        panel?.frame
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isExpanded = defaults.bool(forKey: Self.expandedKey)
        self.store = FloatingPadStore(defaults: defaults)
    }

    deinit {
        if let moveObserver {
            NotificationCenter.default.removeObserver(moveObserver)
        }
    }

    func toggle(server: PadLANServer, permissions: PermissionMonitor) {
        if isVisible {
            hide()
        } else {
            show(server: server, permissions: permissions)
        }
    }

    func show(server: PadLANServer, permissions: PermissionMonitor) {
        if let panel {
            resizeToFitContent()
            panel.orderFrontRegardless()
            isVisible = true
            return
        }

        let view = FloatingPadView(
            server: server,
            permissions: permissions,
            controller: self,
            store: store
        )
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = [.intrinsicContentSize]
        hosting.layoutSubtreeIfNeeded()
        let initialSize = hosting.fittingSize

        let newPanel = FloatingPadPanel(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = false
        newPanel.level = .floating
        newPanel.isFloatingPanel = true
        newPanel.hidesOnDeactivate = false
        newPanel.becomesKeyOnlyIfNeeded = true
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.isMovableByWindowBackground = true
        newPanel.isReleasedWhenClosed = false
        newPanel.contentView = hosting
        newPanel.setContentSize(initialSize)

        suppressMoveSave = true
        placePanel(newPanel, size: initialSize)
        suppressMoveSave = false

        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: newPanel,
            queue: .main
        ) { [weak self, weak newPanel] _ in
            MainActor.assumeIsolated {
                guard let self, let newPanel, !self.suppressMoveSave else { return }
                self.defaults.set(Double(newPanel.frame.origin.x), forKey: Self.originXKey)
                self.defaults.set(Double(newPanel.frame.origin.y), forKey: Self.originYKey)
            }
        }

        newPanel.orderFrontRegardless()
        panel = newPanel
        hostingView = hosting
        isVisible = true
    }

    func hide() {
        shortcutEditor.dismiss()
        if let moveObserver {
            NotificationCenter.default.removeObserver(moveObserver)
            self.moveObserver = nil
        }
        panel?.orderOut(nil)
        panel = nil
        hostingView = nil
        isVisible = false
    }

    func setAllowsKeyFocus(_ allowed: Bool) {
        panel?.allowsKeyFocus = allowed
        if !allowed, panel?.isKeyWindow == true {
            panel?.resignKey()
        }
    }

    func setExpanded(_ expanded: Bool) {
        guard isExpanded != expanded else { return }
        isExpanded = expanded
        defaults.set(expanded, forKey: Self.expandedKey)
        scheduleResize()
    }

    func scheduleResize() {
        Task { @MainActor [weak self] in
            await Task.yield()
            self?.resizeToFitContent()
        }
    }

    /// Resizes the borderless NSPanel to its hosted content size while preserving the nearest vertical edge anchor.
    func resizeToFitContent() {
        guard let panel, let hostingView else { return }
        hostingView.layoutSubtreeIfNeeded()
        let newSize = hostingView.fittingSize
        guard newSize.width > 1, newSize.height > 1 else { return }

        let oldFrame = panel.frame
        let screen = bestScreen(for: oldFrame)
        let visible = screen.visibleFrame
        let isInUpperHalf = oldFrame.midY >= visible.midY

        let desiredY = isInUpperHalf ? (oldFrame.maxY - newSize.height) : oldFrame.minY
        let desiredOrigin = NSPoint(x: oldFrame.origin.x, y: desiredY)
        let clampedOrigin = clampOrigin(desiredOrigin, size: newSize, within: visible)
        let nextFrame = NSRect(origin: clampedOrigin, size: newSize)

        guard nextFrame != oldFrame else { return }
        suppressMoveSave = true
        panel.setFrame(nextFrame, display: true, animate: false)
        suppressMoveSave = false
    }

    private func placePanel(_ panel: NSPanel, size: NSSize) {
        let hasSavedOrigin = defaults.object(forKey: Self.originXKey) != nil
            && defaults.object(forKey: Self.originYKey) != nil

        if hasSavedOrigin {
            let saved = NSPoint(
                x: defaults.double(forKey: Self.originXKey),
                y: defaults.double(forKey: Self.originYKey)
            )
            let targetScreen = bestScreen(for: NSRect(origin: saved, size: size))
            let clamped = clampOrigin(saved, size: size, within: targetScreen.visibleFrame)
            panel.setFrameOrigin(clamped)
            return
        }

        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let origin = NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.minY + 48
        )
        panel.setFrameOrigin(clampOrigin(origin, size: size, within: visible))
    }

    private func bestScreen(for rect: NSRect) -> NSScreen {
        let screens = NSScreen.screens
        let center = NSPoint(x: rect.midX, y: rect.midY)
        if let containing = screens.first(where: { $0.frame.contains(center) }) {
            return containing
        }
        return screens.min { lhs, rhs in
            distanceSquared(from: center, to: lhs.visibleFrame) < distanceSquared(from: center, to: rhs.visibleFrame)
        } ?? NSScreen.main ?? screens[0]
    }

    private func distanceSquared(from point: NSPoint, to rect: NSRect) -> CGFloat {
        let clampedX = min(max(point.x, rect.minX), rect.maxX)
        let clampedY = min(max(point.y, rect.minY), rect.maxY)
        let dx = point.x - clampedX
        let dy = point.y - clampedY
        return dx * dx + dy * dy
    }

    private func clampOrigin(_ origin: NSPoint, size: NSSize, within visible: NSRect) -> NSPoint {
        let maxX = max(visible.minX, visible.maxX - size.width)
        let maxY = max(visible.minY, visible.maxY - size.height)
        return NSPoint(
            x: min(max(origin.x, visible.minX), maxX),
            y: min(max(origin.y, visible.minY), maxY)
        )
    }
}
