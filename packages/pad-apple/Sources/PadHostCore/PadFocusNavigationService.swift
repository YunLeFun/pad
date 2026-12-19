import Foundation
import PadProtocol

/// On-demand macOS accessibility focus navigation provider seam for `PadLANServer`.
public protocol PadFocusNavigationProviding: AnyObject, Sendable {
    @MainActor func start(onStateChange: @escaping @MainActor (PadFocusNavState) -> Void)
    @MainActor func stop()
    @MainActor func refresh()
    @MainActor func move(_ direction: PadFocusDirection)
    @MainActor func jumpToInput()
    @MainActor func activate()
    @MainActor func notifyFrontmostAppChanged()
}

#if os(macOS)
import AppKit
@preconcurrency import ApplicationServices
import CoreGraphics

/// Wrapper confining `AXUIElement` handles strictly to the serial focus-navigation queue.
private final class AXElementBox: @unchecked Sendable {
    let element: AXUIElement
    init(_ element: AXUIElement) { self.element = element }
}

private struct ScannedFocusEntry: Sendable {
    let candidate: PadFocusCandidate
    let element: AXElementBox
}

private struct FocusScanResult: Sendable {
    let status: PadFocusNavStatus
    let appName: String?
    let entries: [ScannedFocusEntry]
    let message: String?
}

@MainActor
private final class FocusHighlightOverlayView: NSView {
    var flashing = false {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let ringRect = bounds.insetBy(dx: 3.5, dy: 3.5)
        guard ringRect.width > 0, ringRect.height > 0 else { return }
        let radius = min(12, max(6, min(ringRect.width, ringRect.height) * 0.22))
        let color = flashing ? NSColor.systemGreen : NSColor.controlAccentColor

        let haloPath = NSBezierPath(roundedRect: ringRect, xRadius: radius, yRadius: radius)
        haloPath.lineWidth = 6.5
        NSColor.black.withAlphaComponent(0.32).setStroke()
        haloPath.stroke()

        let fillPath = NSBezierPath(roundedRect: ringRect, xRadius: radius, yRadius: radius)
        color.withAlphaComponent(flashing ? 0.16 : 0.08).setFill()
        fillPath.fill()

        let strokePath = NSBezierPath(roundedRect: ringRect, xRadius: radius, yRadius: radius)
        strokePath.lineWidth = 3.5
        color.withAlphaComponent(0.95).setStroke()
        strokePath.stroke()
    }
}

@MainActor
private final class FocusHighlightOverlayController {
    private static let ringPadding: CGFloat = 6
    private var panel: NSPanel?
    private var highlightView: FocusHighlightOverlayView?
    private var flashTask: Task<Void, Never>?

    func show(axFrame: CGRect, flashing: Bool = false) {
        guard let cocoaFrame = Self.convertAXRectToCocoa(axFrame) else {
            hide()
            return
        }
        let expanded = cocoaFrame.insetBy(dx: -Self.ringPadding, dy: -Self.ringPadding)
        let panel = ensurePanel()
        highlightView?.flashing = flashing
        panel.setFrame(expanded, display: true)
        panel.orderFrontRegardless()
    }

    func flash(axFrame: CGRect) {
        flashTask?.cancel()
        show(axFrame: axFrame, flashing: true)
        flashTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(160))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.highlightView?.flashing = false
        }
    }

    func hide() {
        flashTask?.cancel()
        flashTask = nil
        panel?.orderOut(nil)
    }

    static func convertAXRectToCocoa(_ axRect: CGRect) -> CGRect? {
        guard axRect.origin.x.isFinite,
              axRect.origin.y.isFinite,
              axRect.width.isFinite,
              axRect.height.isFinite,
              axRect.width > 0,
              axRect.height > 0 else {
            return nil
        }
        // Accessibility uses top-left origin of the primary display (frame.origin == .zero).
        let primaryHeight = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? NSScreen.main?.frame.height
            ?? 0
        guard primaryHeight > 0 else { return nil }
        let cocoaY = primaryHeight - axRect.origin.y - axRect.size.height
        return CGRect(x: axRect.origin.x, y: cocoaY, width: axRect.width, height: axRect.height)
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 40),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = false
        newPanel.ignoresMouseEvents = true
        newPanel.level = .statusBar
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        let view = FocusHighlightOverlayView(frame: newPanel.contentRect(forFrameRect: newPanel.frame))
        view.autoresizingMask = [.width, .height]
        newPanel.contentView = view
        panel = newPanel
        highlightView = view
        return newPanel
    }
}

private func focusAXObserverCallback(
    _: AXObserver,
    _: AXUIElement,
    _: CFString,
    refcon: UnsafeMutableRawPointer?
) {
    guard let refcon else { return }
    let observer = Unmanaged<FocusAXWindowObserver>.fromOpaque(refcon).takeUnretainedValue()
    MainActor.assumeIsolated {
        observer.handleNotification()
    }
}

/// On-demand Accessibility observer tracking window/sheet changes only while Focus mode is active.
@MainActor
private final class FocusAXWindowObserver {
    private static let notifications: [String] = [
        kAXFocusedWindowChangedNotification,
        kAXMainWindowChangedNotification,
        kAXSheetCreatedNotification,
        kAXWindowMovedNotification,
        kAXWindowResizedNotification,
        kAXWindowMiniaturizedNotification,
        kAXWindowDeminiaturizedNotification,
    ]

    private var observer: AXObserver?
    private var observedPID: pid_t?
    private var onWindowChange: (@MainActor () -> Void)?

    func attach(to pid: pid_t, onWindowChange: @escaping @MainActor () -> Void) {
        self.onWindowChange = onWindowChange
        if observedPID == pid, observer != nil {
            return
        }
        detach()
        var created: AXObserver?
        guard AXObserverCreate(pid, focusAXObserverCallback, &created) == .success,
              let created else {
            return
        }
        let appElement = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for name in Self.notifications {
            _ = AXObserverAddNotification(created, appElement, name as CFString, refcon)
        }
        let source = AXObserverGetRunLoopSource(created)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        observer = created
        observedPID = pid
    }

    func detach() {
        if let observer {
            let source = AXObserverGetRunLoopSource(observer)
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode)
        }
        observer = nil
        observedPID = nil
        onWindowChange = nil
    }

    func handleNotification() {
        onWindowChange?()
    }
}

/// On-demand macOS accessibility scanner, spatial navigator, activator, and non-activating overlay.
public final class MacFocusNavigationService: PadFocusNavigationProviding, @unchecked Sendable {
    private static let scanDeadlineDuration: Duration = .milliseconds(450)
    private static let maxVisitedNodes = 1_200
    private static let maxTitleLength = 48

    private let scanQueue = DispatchQueue(label: "fun.yunle.pad.focusnav", qos: .userInteractive)
    @MainActor private let overlay = FocusHighlightOverlayController()
    @MainActor private var windowObserver: FocusAXWindowObserver?

    @MainActor private var isActive = false
    @MainActor private var generation: UInt64 = 0
    @MainActor private var entries: [ScannedFocusEntry] = []
    @MainActor private var selectedIndex: Int?
    @MainActor private var currentAppName: String?
    @MainActor private var onStateChange: (@MainActor (PadFocusNavState) -> Void)?
    @MainActor private var refreshTask: Task<Void, Never>?

    public init() {}

    @MainActor
    public func start(onStateChange: @escaping @MainActor (PadFocusNavState) -> Void) {
        self.onStateChange = onStateChange
        isActive = true
        refreshTask?.cancel()
        refreshTask = nil
        performScan(preserveSelection: false)
    }

    @MainActor
    public func stop() {
        isActive = false
        generation &+= 1
        refreshTask?.cancel()
        refreshTask = nil
        entries = []
        selectedIndex = nil
        currentAppName = nil
        onStateChange = nil
        windowObserver?.detach()
        windowObserver = nil
        overlay.hide()
    }

    @MainActor
    public func refresh() {
        guard isActive else { return }
        refreshTask?.cancel()
        refreshTask = nil
        performScan(preserveSelection: true)
    }

    @MainActor
    public func move(_ direction: PadFocusDirection) {
        guard isActive else { return }
        let candidates = entries.map(\.candidate)
        guard !candidates.isEmpty else {
            refresh()
            return
        }
        let current = selectedIndex ?? PadFocusNavigationEngine.initialSelectionIndex(in: candidates) ?? 0
        if let next = PadFocusNavigationEngine.nextIndex(from: current, direction: direction, in: candidates) {
            selectedIndex = next
            updateOverlayAndPublish(flashing: false)
        } else if let summary = currentSummary() {
            onStateChange?(PadFocusNavState(
                status: .active,
                appName: currentAppName,
                current: summary,
                boundaryHit: true
            ))
        }
    }

    @MainActor
    public func jumpToInput() {
        guard isActive else { return }
        let candidates = entries.map(\.candidate)
        guard let target = PadFocusNavigationEngine.nextTextInputIndex(from: selectedIndex, in: candidates) else {
            if let current = currentSummary() {
                onStateChange?(PadFocusNavState(
                    status: .active,
                    appName: currentAppName,
                    current: current,
                    message: "当前窗口未发现输入框",
                    boundaryHit: true
                ))
            }
            return
        }
        selectedIndex = target
        updateOverlayAndPublish(flashing: true)
        let entry = entries[target]
        scanQueue.async {
            _ = Self.activateElement(entry.element.element, role: .textInput, fallbackFrame: entry.candidate.frame)
        }
    }

    @MainActor
    public func activate() {
        guard isActive,
              let index = selectedIndex,
              entries.indices.contains(index) else {
            return
        }
        let entry = entries[index]
        let expectedGen = generation
        overlay.flash(axFrame: entry.candidate.frame)
        scanQueue.async { [weak self] in
            let activated = Self.activateElement(entry.element.element, role: entry.candidate.role, fallbackFrame: entry.candidate.frame)
            guard activated else { return }
            Task { @MainActor [weak self] in
                guard let self, self.isActive, self.generation == expectedGen else { return }
                self.scheduleRefresh(after: .milliseconds(260))
            }
        }
    }

    @MainActor
    public func notifyFrontmostAppChanged() {
        guard isActive else { return }
        overlay.hide()
        scheduleRefresh(after: .milliseconds(180))
    }

    @MainActor
    private func scheduleRefresh(after delay: Duration) {
        refreshTask?.cancel()
        let expectedGen = generation
        refreshTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard let self, !Task.isCancelled, self.isActive, self.generation == expectedGen else { return }
            self.performScan(preserveSelection: true)
        }
    }

    @MainActor
    private func performScan(preserveSelection: Bool) {
        generation &+= 1
        let scanGen = generation
        let previousCandidate = preserveSelection ? selectedIndex.flatMap { entries.indices.contains($0) ? entries[$0].candidate : nil } : nil

        guard AXIsProcessTrusted() else {
            entries = []
            selectedIndex = nil
            currentAppName = nil
            windowObserver?.detach()
            windowObserver = nil
            overlay.hide()
            onStateChange?(PadFocusNavState(
                status: .permissionDenied,
                message: "Mac 未授予辅助功能权限，请在菜单栏「云板」中授权"
            ))
            return
        }

        let frontApp = NSWorkspace.shared.frontmostApplication
        let ownBundleID = Bundle.main.bundleIdentifier?.lowercased()
        let appBundleID = frontApp?.bundleIdentifier?.lowercased()
        let pid = frontApp?.processIdentifier
        let appName = frontApp?.localizedName

        guard let pid, appBundleID != ownBundleID else {
            entries = []
            selectedIndex = nil
            currentAppName = appName
            windowObserver?.detach()
            windowObserver = nil
            overlay.hide()
            onStateChange?(PadFocusNavState(
                status: .unavailable,
                appName: appName,
                message: "请先切换到需要操作的应用窗口"
            ))
            return
        }

        let observer = windowObserver ?? FocusAXWindowObserver()
        windowObserver = observer
        observer.attach(to: pid) { [weak self] in
            guard let self, self.isActive else { return }
            self.overlay.hide()
            self.scheduleRefresh(after: .milliseconds(160))
        }

        scanQueue.async { [weak self] in
            let result = Self.scanApplication(pid: pid, appName: appName)
            Task { @MainActor [weak self] in
                guard let self, self.isActive, self.generation == scanGen else { return }
                self.currentAppName = result.appName
                self.entries = result.entries
                guard result.status == .active, !result.entries.isEmpty else {
                    self.selectedIndex = nil
                    self.overlay.hide()
                    self.onStateChange?(PadFocusNavState(
                        status: result.status,
                        appName: result.appName,
                        current: nil,
                        message: result.message
                    ))
                    return
                }
                let candidates = result.entries.map(\.candidate)
                self.selectedIndex = PadFocusNavigationEngine.matchPreviousSelection(
                    previous: previousCandidate,
                    in: candidates
                )
                self.updateOverlayAndPublish(flashing: false)
            }
        }
    }

    @MainActor
    private func currentSummary() -> PadFocusElementSummary? {
        guard let index = selectedIndex, entries.indices.contains(index) else { return nil }
        let candidate = entries[index].candidate
        return PadFocusElementSummary(
            title: candidate.title,
            role: candidate.role,
            index: index,
            totalCount: entries.count,
            isEnabled: candidate.isEnabled
        )
    }

    @MainActor
    private func updateOverlayAndPublish(flashing: Bool) {
        guard let index = selectedIndex,
              entries.indices.contains(index),
              let summary = currentSummary() else {
            overlay.hide()
            onStateChange?(PadFocusNavState(status: .empty, appName: currentAppName, message: "未发现可操作控件"))
            return
        }
        let frame = entries[index].candidate.frame
        if flashing {
            overlay.flash(axFrame: frame)
        } else {
            overlay.show(axFrame: frame)
        }
        onStateChange?(PadFocusNavState(status: .active, appName: currentAppName, current: summary))
    }

    // MARK: - Background AX Scanning & Activation (strictly on scanQueue)

    private static func scanApplication(pid: pid_t, appName: String?) -> FocusScanResult {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)

        let window = elementAttribute(app, kAXFocusedWindowAttribute)
            ?? elementAttribute(app, kAXMainWindowAttribute)
            ?? (attribute(app, kAXWindowsAttribute) as? [AXUIElement])?.first

        guard let window else {
            return FocusScanResult(
                status: .empty,
                appName: appName,
                entries: [],
                message: "当前应用没有可扫描的活动窗口"
            )
        }

        // Prefer attached sheet/dialog so confirmation buttons are immediately reachable.
        let root: AXUIElement
        if let sheets = attribute(window, "AXSheets") as? [AXUIElement], let sheet = sheets.last {
            root = sheet
        } else {
            root = window
        }

        let windowBounds = rectAttribute(root)
        let defaultButton = elementAttribute(root, kAXDefaultButtonAttribute)
            ?? elementAttribute(window, kAXDefaultButtonAttribute)
        let focusedElement = elementAttribute(app, kAXFocusedUIElementAttribute)

        var rawEntries: [ScannedFocusEntry] = []
        var visited = 0
        var queue: [AXUIElement] = [root]
        var cursor = 0
        let deadline = ContinuousClock.now + scanDeadlineDuration

        while cursor < queue.count, visited < maxVisitedNodes, ContinuousClock.now < deadline {
            let node = queue[cursor]
            cursor += 1
            visited += 1

            let roleName = stringAttribute(node, kAXRoleAttribute) ?? ""
            if roleName == "AXWebArea" {
                let webAdded = collectWebAreaElements(
                    from: node,
                    windowBounds: windowBounds,
                    defaultButton: defaultButton,
                    focusedElement: focusedElement,
                    into: &rawEntries
                )
                if webAdded > 0 {
                    continue
                }
            }

            if let entry = makeEntryIfFocusable(
                node: node,
                roleName: roleName,
                indexSeed: rawEntries.count,
                defaultButton: defaultButton,
                focusedElement: focusedElement
            ) {
                rawEntries.append(entry)
                // Avoid descending into simple leaf controls to keep scan fast and reduce noise.
                if isLeafControl(role: roleName) {
                    continue
                }
            }

            if visited < maxVisitedNodes,
               let children = visibleChildren(of: node),
               !children.isEmpty {
                let remaining = maxVisitedNodes - queue.count
                if remaining > 0 {
                    queue.append(contentsOf: children.prefix(remaining))
                }
            }
        }

        guard !rawEntries.isEmpty else {
            return FocusScanResult(
                status: .empty,
                appName: appName,
                entries: [],
                message: "未在当前窗口找到可交互控件"
            )
        }

        var entryByID: [String: ScannedFocusEntry] = [:]
        entryByID.reserveCapacity(rawEntries.count)
        for entry in rawEntries {
            entryByID[entry.candidate.id] = entry
        }

        let sortedCandidates = PadFocusNavigationEngine.deduplicateAndSort(
            rawEntries.map(\.candidate),
            windowBounds: windowBounds
        )
        let sortedEntries = sortedCandidates.compactMap { entryByID[$0.id] }

        if sortedEntries.isEmpty {
            return FocusScanResult(
                status: .empty,
                appName: appName,
                entries: [],
                message: "未在当前窗口找到可交互控件"
            )
        }

        return FocusScanResult(status: .active, appName: appName, entries: sortedEntries, message: nil)
    }

    private static func collectWebAreaElements(
        from webArea: AXUIElement,
        windowBounds: CGRect?,
        defaultButton: AXUIElement?,
        focusedElement: AXUIElement?,
        into entries: inout [ScannedFocusEntry]
    ) -> Int {
        let queries: [(key: String, limit: Int)] = [
            ("AXControlSearchKey", 120),
            ("AXTextFieldSearchKey", 32),
            ("AXLinkSearchKey", 40),
        ]
        var added = 0
        for spec in queries {
            let query: [String: Any] = [
                "AXSearchKey": spec.key,
                "AXDirection": "AXDirectionNext",
                "AXResultsLimit": spec.limit,
            ]
            var value: CFTypeRef?
            guard AXUIElementCopyParameterizedAttributeValue(
                webArea,
                "AXUIElementsForSearchPredicate" as CFString,
                query as CFDictionary,
                &value
            ) == .success, let elements = value as? [AXUIElement] else {
                continue
            }
            for node in elements {
                let roleName = stringAttribute(node, kAXRoleAttribute) ?? ""
                if let entry = makeEntryIfFocusable(
                    node: node,
                    roleName: roleName,
                    indexSeed: entries.count,
                    defaultButton: defaultButton,
                    focusedElement: focusedElement
                ) {
                    if let windowBounds {
                        let overlap = entry.candidate.frame.intersection(windowBounds.insetBy(dx: -4, dy: -4))
                        guard !overlap.isNull, overlap.width * overlap.height >= 16 else { continue }
                    }
                    entries.append(entry)
                    added += 1
                }
            }
        }
        return added
    }

    private static func makeEntryIfFocusable(
        node: AXUIElement,
        roleName: String,
        indexSeed: Int,
        defaultButton: AXUIElement?,
        focusedElement: AXUIElement?
    ) -> ScannedFocusEntry? {
        let subroleName = stringAttribute(node, kAXSubroleAttribute) ?? ""
        var role = mapRole(roleName: roleName, subroleName: subroleName)

        guard let frame = rectAttribute(node), frame.width >= 8, frame.height >= 8 else {
            return nil
        }

        let actions = actionNames(of: node)
        if role == nil {
            // Accept custom pressable elements that are not giant container backdrops.
            if actions.contains(kAXPressAction),
               frame.width <= 900,
               frame.height <= 240,
               !isContainerRole(roleName) {
                role = .other
            } else {
                return nil
            }
        }

        guard let resolvedRole = role else { return nil }
        let enabled = (attribute(node, kAXEnabledAttribute) as? Bool) ?? true
        let title = extractTitle(from: node, role: resolvedRole)
        let isDefault = defaultButton.map { CFEqual($0, node) } ?? false
        let isFocused = focusedElement.map { CFEqual($0, node) } ?? ((attribute(node, kAXFocusedAttribute) as? Bool) == true)

        let candidate = PadFocusCandidate(
            id: "ax-\(indexSeed)",
            title: title,
            role: resolvedRole,
            frame: frame,
            isEnabled: enabled,
            isSystemFocused: isFocused,
            isDefaultAction: isDefault
        )
        return ScannedFocusEntry(candidate: candidate, element: AXElementBox(node))
    }

    private static func activateElement(
        _ element: AXUIElement,
        role: PadFocusElementRole,
        fallbackFrame: CGRect
    ) -> Bool {
        let currentFrame = rectAttribute(element) ?? fallbackFrame

        if role.isTextInput {
            if AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success {
                for _ in 0..<6 {
                    usleep(12_000)
                    if (attribute(element, kAXFocusedAttribute) as? Bool) == true {
                        return true
                    }
                }
            }
            return postLeftClick(at: CGPoint(x: currentFrame.midX, y: currentFrame.midY))
        }

        let actions = actionNames(of: element)
        if actions.contains(kAXPressAction),
           AXUIElementPerformAction(element, kAXPressAction as CFString) == .success {
            return true
        }
        return postLeftClick(at: CGPoint(x: currentFrame.midX, y: currentFrame.midY))
    }

    private static func postLeftClick(at point: CGPoint) -> Bool {
        let clamped = clampToDisplays(point)
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: clamped, mouseButton: .left),
              let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: clamped, mouseButton: .left) else {
            return false
        }
        down.setIntegerValueField(.mouseEventClickState, value: 1)
        up.setIntegerValueField(.mouseEventClickState, value: 1)
        down.post(tap: .cghidEventTap)
        usleep(12_000)
        up.post(tap: .cghidEventTap)
        return true
    }

    private static func clampToDisplays(_ point: CGPoint) -> CGPoint {
        var displayCount: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &displayCount) == .success, displayCount > 0 else {
            return point
        }
        var displays = Array<CGDirectDisplayID>(repeating: 0, count: Int(displayCount))
        guard CGGetActiveDisplayList(displayCount, &displays, &displayCount) == .success else {
            return point
        }
        let union = displays.reduce(CGRect.null) { $0.union(CGDisplayBounds($1)) }
        guard !union.isNull else { return point }
        return CGPoint(
            x: min(max(point.x, union.minX + 1), union.maxX - 1),
            y: min(max(point.y, union.minY + 1), union.maxY - 1)
        )
    }

    private static func mapRole(roleName: String, subroleName: String) -> PadFocusElementRole? {
        switch roleName {
        case kAXButtonRole:
            return .button
        case kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, "AXSearchField":
            return .textInput
        case "AXLink":
            return .link
        case kAXCheckBoxRole, "AXSwitch":
            return .checkbox
        case kAXRadioButtonRole:
            return subroleName == "AXTabButton" ? .tab : .radioButton
        case kAXPopUpButtonRole, kAXMenuButtonRole:
            return .popUpButton
        case "AXTab":
            return .tab
        case kAXMenuItemRole:
            return .menuItem
        case kAXSliderRole:
            return .slider
        default:
            if subroleName == "AXTabButton" { return .tab }
            if subroleName == "AXSwitch" || subroleName == "AXToggle" { return .checkbox }
            return nil
        }
    }

    private static func isLeafControl(role: String) -> Bool {
        switch role {
        case kAXButtonRole,
             kAXTextFieldRole,
             kAXTextAreaRole,
             kAXCheckBoxRole,
             kAXRadioButtonRole,
             kAXPopUpButtonRole,
             kAXSliderRole,
             "AXLink":
            return true
        default:
            return false
        }
    }

    private static func isContainerRole(_ role: String) -> Bool {
        switch role {
        case kAXWindowRole,
             kAXGroupRole,
             kAXScrollAreaRole,
             kAXSplitGroupRole,
             kAXToolbarRole,
             kAXSheetRole,
             "AXWebArea":
            return true
        default:
            return false
        }
    }

    private static func extractTitle(from node: AXUIElement, role: PadFocusElementRole) -> String {
        let candidates: [String?] = [
            stringAttribute(node, kAXTitleAttribute),
            stringAttribute(node, kAXDescriptionAttribute),
            stringAttribute(node, kAXHelpAttribute),
            stringAttribute(node, kAXPlaceholderValueAttribute),
            role == .textInput ? nil : shortValueString(from: node),
            firstStaticTextChild(of: node),
        ]
        for raw in candidates {
            if let cleaned = cleanTitle(raw) {
                return cleaned
            }
        }
        return role.displayName
    }

    private static func shortValueString(from node: AXUIElement) -> String? {
        guard let str = attribute(node, kAXValueAttribute) as? String else { return nil }
        return str.count <= 48 ? str : nil
    }

    private static func firstStaticTextChild(of node: AXUIElement) -> String? {
        guard let children = attribute(node, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
        for child in children.prefix(6) {
            if stringAttribute(child, kAXRoleAttribute) == kAXStaticTextRole {
                if let val = stringAttribute(child, kAXValueAttribute), let cleaned = cleanTitle(val) {
                    return cleaned
                }
                if let title = stringAttribute(child, kAXTitleAttribute), let cleaned = cleanTitle(title) {
                    return cleaned
                }
            }
        }
        return nil
    }

    private static func cleanTitle(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let singleLine = raw
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !singleLine.isEmpty else { return nil }
        if singleLine.count > maxTitleLength {
            return String(singleLine.prefix(maxTitleLength - 1)) + "…"
        }
        return singleLine
    }

    private static func visibleChildren(of node: AXUIElement) -> [AXUIElement]? {
        if let visible = attribute(node, kAXVisibleChildrenAttribute) as? [AXUIElement], !visible.isEmpty {
            return visible
        }
        return attribute(node, kAXChildrenAttribute) as? [AXUIElement]
    }

    private static func actionNames(of node: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(node, &names) == .success,
              let list = names as? [String] else {
            return []
        }
        return list
    }

    private static func rectAttribute(_ node: AXUIElement) -> CGRect? {
        var posValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, kAXPositionAttribute as CFString, &posValue) == .success,
              AXUIElementCopyAttributeValue(node, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let posAX = posValue, CFGetTypeID(posAX) == AXValueGetTypeID(),
              let sizeAX = sizeValue, CFGetTypeID(sizeAX) == AXValueGetTypeID() else {
            return nil
        }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posAX as! AXValue, .cgPoint, &origin),
              AXValueGetValue(sizeAX as! AXValue, .cgSize, &size) else {
            return nil
        }
        return CGRect(origin: origin, size: size)
    }

    private static func elementAttribute(_ node: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(node, name), CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return (value as! AXUIElement)
    }

    private static func stringAttribute(_ node: AXUIElement, _ name: String) -> String? {
        attribute(node, name) as? String
    }

    private static func attribute(_ node: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, name as CFString, &value) == .success else {
            return nil
        }
        return value
    }
}
#endif
