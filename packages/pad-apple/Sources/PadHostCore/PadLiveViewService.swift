import CoreGraphics
import Foundation
import PadProtocol

/// Host-side snapshot pairing client-visible stream metadata with the captured display-point bounds.
public struct PadLiveViewHostSnapshot: Equatable, Sendable {
    public let metadata: PadLiveViewMetadata
    public let globalFrame: CGRect

    public init(metadata: PadLiveViewMetadata, globalFrame: CGRect) {
        self.metadata = metadata
        self.globalFrame = globalFrame
    }
}

/// Asynchronous lifecycle events emitted by an active host live-view session.
public enum PadLiveViewHostEvent: Sendable {
    case metadataUpdated(PadLiveViewHostSnapshot)
    case failed(PadLiveViewFailureReason, String)
    case stopped
}

public enum PadLiveViewProviderError: Error, Equatable, Sendable {
    case permissionDenied
    case targetUnavailable(String)
    case noDisplay
    case encoderFailed(String)
    case streamFailed(String)

    public var reason: PadLiveViewFailureReason {
        switch self {
        case .permissionDenied: .permissionDenied
        case .targetUnavailable: .targetUnavailable
        case .noDisplay: .noDisplay
        case .encoderFailed: .encoderFailed
        case .streamFailed: .streamFailed
        }
    }

    public var userMessage: String {
        switch self {
        case .permissionDenied:
            "Mac 未授予屏幕录制权限"
        case let .targetUnavailable(detail):
            detail.isEmpty ? "目标应用窗口暂不可用" : detail
        case .noDisplay:
            "未检测到可用的显示器"
        case let .encoderFailed(detail):
            detail.isEmpty ? "硬件视频编码启动失败" : detail
        case let .streamFailed(detail):
            detail.isEmpty ? "实时画面采集失败" : detail
        }
    }
}

/// Active host live-view capture and encrypted streaming session.
public protocol PadLiveViewHostSession: AnyObject, Sendable {
    var streamID: String { get }
    var port: UInt16 { get }
    var key: Data { get }
    var currentSnapshot: PadLiveViewHostSnapshot { get }
    func update(config: PadLiveViewConfig) async
    func notifyFrontmostAppChanged() async
    func refreshTargetNow() async
    func requestKeyframe()
    func stop()
}

public extension PadLiveViewHostSession {
    func refreshTargetNow() async {}
}

/// Testable abstraction over macOS ScreenCaptureKit streaming and VideoToolbox H.264 encoding.
public protocol PadLiveViewProviding: Sendable {
    var hasScreenCapturePermission: Bool { get }
    @discardableResult func requestScreenCapturePermission() -> Bool
    func listTargets() async throws -> [PadLiveViewTargetItem]
    func startLiveView(
        streamID: String,
        config: PadLiveViewConfig,
        onEvent: @escaping @Sendable (PadLiveViewHostEvent) -> Void
    ) async throws -> any PadLiveViewHostSession
    func startLiveView(
        streamID: String,
        config: PadLiveViewConfig,
        includePeerToPeer: Bool,
        onEvent: @escaping @Sendable (PadLiveViewHostEvent) -> Void
    ) async throws -> any PadLiveViewHostSession
}

public extension PadLiveViewProviding {
    func startLiveView(
        streamID: String,
        config: PadLiveViewConfig,
        includePeerToPeer: Bool,
        onEvent: @escaping @Sendable (PadLiveViewHostEvent) -> Void
    ) async throws -> any PadLiveViewHostSession {
        try await startLiveView(streamID: streamID, config: config, onEvent: onEvent)
    }
}

/// Guarantees strictly monotonically increasing microsecond PTS values for VideoToolbox.
struct LiveViewH264TimestampTracker: Sendable {
    private var lastSubmittedPTSUs: UInt64 = 0
    private var hasSubmitted = false

    mutating func nextPTS(requestedUs: UInt64) -> UInt64 {
        if !hasSubmitted {
            hasSubmitted = true
            lastSubmittedPTSUs = requestedUs
            return requestedUs
        }
        let next = requestedUs > lastSubmittedPTSUs ? requestedUs : (lastSubmittedPTSUs &+ 1)
        lastSubmittedPTSUs = next
        return next
    }

    mutating func reset() {
        lastSubmittedPTSUs = 0
        hasSubmitted = false
    }
}

/// Unified hard backpressure gate covering both P-frames and IDR keyframes.
struct LiveViewBackpressureGate: Sendable {
    enum Decision: Equatable, Sendable {
        case send
        case drop
    }

    let maxInFlightFrames: Int
    private(set) var inFlightFrames = 0
    private(set) var needsKeyframeRecovery = false
    private(set) var awaitingRecoveryIDR = false

    init(maxInFlightFrames: Int = 2) {
        self.maxInFlightFrames = max(1, maxInFlightFrames)
    }

    mutating func admitVideoFrame(isKeyframe: Bool) -> Decision {
        if inFlightFrames >= maxInFlightFrames {
            needsKeyframeRecovery = true
            awaitingRecoveryIDR = true
            return .drop
        }
        if awaitingRecoveryIDR && !isKeyframe {
            return .drop
        }
        if isKeyframe {
            awaitingRecoveryIDR = false
        }
        inFlightFrames += 1
        return .send
    }

    /// Returns true when the queue has drained and exactly one recovery IDR should be requested.
    mutating func markFrameCompleted() -> Bool {
        inFlightFrames = max(0, inFlightFrames - 1)
        if inFlightFrames == 0 && needsKeyframeRecovery {
            needsKeyframeRecovery = false
            return true
        }
        return false
    }

    mutating func reset() {
        inFlightFrames = 0
        needsKeyframeRecovery = false
        awaitingRecoveryIDR = false
    }
}

#if os(macOS)
import AppKit
@preconcurrency import ScreenCaptureKit

struct ResolvedCaptureTarget {
    let filter: SCContentFilter
    let sourceRect: CGRect?
    let globalFrame: CGRect
    let outputWidth: Int
    let outputHeight: Int
    let metadata: PadLiveViewMetadata
}

enum TargetResolutionResult {
    case ready(ResolvedCaptureTarget)
    case paused(PadLiveViewMetadata, globalFrame: CGRect)
    case unavailable(String)
}

/// Live macOS provider backed by `ScreenCaptureKit` (`SCStream`) and `VideoToolbox` hardware H.264 encoding.
public struct MacLiveViewProvider: PadLiveViewProviding {
    public init() {}

    public var hasScreenCapturePermission: Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    public func requestScreenCapturePermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    public func listTargets() async throws -> [PadLiveViewTargetItem] {
        guard hasScreenCapturePermission else {
            throw PadLiveViewProviderError.permissionDenied
        }

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        } catch {
            throw PadLiveViewProviderError.streamFailed("获取窗口列表失败：\(error.localizedDescription)")
        }

        let ownBundleID = Bundle.main.bundleIdentifier
        let frontmostBundleID = await MainActor.run { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
        let displayNames = await MainActor.run { Self.displayNamesByID() }
        let mainDisplayID = CGMainDisplayID()

        var items: [PadLiveViewTargetItem] = []
        var windowCandidates: [PadLiveViewTargetItem] = []
        var owners: [UInt32: pid_t] = [:]

        for window in content.windows {
            guard window.windowLayer == 0 else { continue }
            guard window.frame.width >= 120, window.frame.height >= 80 else { continue }
            let app = window.owningApplication
            let bundleID = app?.bundleIdentifier
            if let ownBundleID, bundleID == ownBundleID { continue }
            let appName = app?.applicationName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let windowTitle = window.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let displayTitle: String
            if !appName.isEmpty {
                displayTitle = appName
            } else if !windowTitle.isEmpty {
                displayTitle = windowTitle
            } else {
                continue
            }
            let subtitle: String? = (!windowTitle.isEmpty && windowTitle != displayTitle)
                ? String(windowTitle.prefix(64))
                : nil
            let isFrontmost = (bundleID != nil && bundleID == frontmostBundleID)
            let isMinimized = !window.isOnScreen
            let target = PadLiveViewTarget.window(windowID: window.windowID, bundleID: bundleID)
            owners[window.windowID] = app?.processID
            windowCandidates.append(
                PadLiveViewTargetItem(
                    id: "win:\(window.windowID)",
                    target: target,
                    title: String(displayTitle.prefix(48)),
                    subtitle: subtitle,
                    bundleID: bundleID,
                    windowID: window.windowID,
                    displayID: nil,
                    isFrontmost: isFrontmost,
                    isMinimized: isMinimized
                )
            )
        }

        windowCandidates.sort { lhs, rhs in
            if lhs.isFrontmost != rhs.isFrontmost { return lhs.isFrontmost }
            if lhs.isMinimized != rhs.isMinimized { return !lhs.isMinimized }
            let titleOrder = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            return (lhs.windowID ?? 0) < (rhs.windowID ?? 0)
        }

        let sortedDisplays = content.displays.sorted { lhs, rhs in
            let lPrimary = lhs.displayID == mainDisplayID
            let rPrimary = rhs.displayID == mainDisplayID
            if lPrimary != rPrimary { return lPrimary }
            return lhs.displayID < rhs.displayID
        }

        let maxWindowCount = max(0, PadLiveViewLimits.maxTargets - sortedDisplays.count)
        let windows = windowCandidates.prefix(maxWindowCount)
        let icons = await MainActor.run { [owners] in
            var thumbnails: [pid_t: Data] = [:]
            let processes = Set(windows.compactMap { $0.windowID.flatMap { owners[$0] } })
            for pid in processes {
                guard let icon = NSRunningApplication(processIdentifier: pid)?.icon,
                      let png = PadLANServer.thumbnail(icon),
                      png.count <= PadLiveViewLimits.maxTargetIconBytes else { continue }
                thumbnails[pid] = png
            }
            return thumbnails
        }
        for var window in windows {
            window.iconPNG = window.windowID.flatMap { owners[$0] }.flatMap { icons[$0] }
            items.append(window)
        }

        for display in sortedDisplays {
            let name = displayNames[display.displayID] ?? (display.displayID == mainDisplayID ? "主显示器" : "显示器 \(display.displayID)")
            let mode = CGDisplayCopyDisplayMode(display.displayID)
            let pw = mode?.pixelWidth ?? display.width
            let ph = mode?.pixelHeight ?? display.height
            items.append(
                PadLiveViewTargetItem(
                    id: "display:\(display.displayID)",
                    target: .display(displayID: display.displayID),
                    title: name,
                    subtitle: "\(pw) × \(ph)",
                    bundleID: nil,
                    windowID: nil,
                    displayID: display.displayID,
                    isFrontmost: false,
                    isMinimized: false
                )
            )
        }

        return Array(items.prefix(PadLiveViewLimits.maxTargets))
    }

    public func startLiveView(
        streamID: String,
        config: PadLiveViewConfig,
        onEvent: @escaping @Sendable (PadLiveViewHostEvent) -> Void
    ) async throws -> any PadLiveViewHostSession {
        try await startLiveView(
            streamID: streamID,
            config: config,
            includePeerToPeer: false,
            onEvent: onEvent
        )
    }

    public func startLiveView(
        streamID: String,
        config: PadLiveViewConfig,
        includePeerToPeer: Bool,
        onEvent: @escaping @Sendable (PadLiveViewHostEvent) -> Void
    ) async throws -> any PadLiveViewHostSession {
        guard hasScreenCapturePermission else {
            throw PadLiveViewProviderError.permissionDenied
        }

        let sanitizedConfig = config.sanitized()
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        } catch {
            throw PadLiveViewProviderError.streamFailed("获取屏幕内容失败：\(error.localizedDescription)")
        }

        guard !content.displays.isEmpty else {
            throw PadLiveViewProviderError.noDisplay
        }

        let resolution = await Self.resolveTarget(
            streamID: streamID,
            config: sanitizedConfig,
            content: content
        )

        let initialSnapshot: PadLiveViewHostSnapshot
        let initialResolved: ResolvedCaptureTarget?
        switch resolution {
        case let .ready(resolved):
            initialResolved = resolved
            initialSnapshot = PadLiveViewHostSnapshot(metadata: resolved.metadata, globalFrame: resolved.globalFrame)
        case let .paused(metadata, globalFrame):
            initialResolved = nil
            initialSnapshot = PadLiveViewHostSnapshot(metadata: metadata, globalFrame: globalFrame)
        case let .unavailable(message):
            throw PadLiveViewProviderError.targetUnavailable(message)
        }

        return try await MacLiveViewSession.create(
            streamID: streamID,
            config: sanitizedConfig,
            initialResolved: initialResolved,
            initialSnapshot: initialSnapshot,
            includePeerToPeer: includePeerToPeer,
            onEvent: onEvent
        )
    }

    @MainActor
    static func displayNamesByID() -> [UInt32: String] {
        var names: [UInt32: String] = [:]
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                continue
            }
            let name = screen.localizedName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty {
                names[number.uint32Value] = name
            }
        }
        return names
    }

    @MainActor
    static func displayScaleFactorsByID() -> [UInt32: CGFloat] {
        var scales: [UInt32: CGFloat] = [:]
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                continue
            }
            scales[number.uint32Value] = max(1, screen.backingScaleFactor)
        }
        return scales
    }

    static func resolveTarget(
        streamID: String,
        config: PadLiveViewConfig,
        content: SCShareableContent
    ) async -> TargetResolutionResult {
        let ownBundleID = Bundle.main.bundleIdentifier
        let mainDisplayID = CGMainDisplayID()
        let frontmost = await MainActor.run { () -> (bundleID: String?, name: String?) in
            let app = NSWorkspace.shared.frontmostApplication
            return (app?.bundleIdentifier, app?.localizedName)
        }
        let scaleFactors = await MainActor.run { displayScaleFactorsByID() }
        let displayNames = await MainActor.run { displayNamesByID() }

        func pickDisplay(for frame: CGRect?) -> SCDisplay {
            if let frame, !frame.isEmpty {
                var bestDisplay: SCDisplay?
                var bestArea: CGFloat = 0
                for display in content.displays {
                    let intersection = display.frame.intersection(frame)
                    guard !intersection.isNull, !intersection.isEmpty else { continue }
                    let area = intersection.width * intersection.height
                    if area > bestArea {
                        bestArea = area
                        bestDisplay = display
                    }
                }
                if let bestDisplay { return bestDisplay }
            }
            return content.displays.first(where: { $0.displayID == mainDisplayID }) ?? content.displays[0]
        }

        func makeDimensions(sourcePoints: CGSize, displayID: UInt32) -> (Int, Int) {
            let scale = scaleFactors[displayID] ?? 2.0
            let rawW = max(2.0, sourcePoints.width * scale)
            let rawH = max(2.0, sourcePoints.height * scale)
            let maxW = CGFloat(config.maxPixelWidth)
            let maxH = CGFloat(config.maxPixelHeight)
            let fitScale = min(1.0, min(maxW / rawW, maxH / rawH))
            let evenW = max(2, Int((rawW * fitScale).rounded()) & ~1)
            let evenH = max(2, Int((rawH * fitScale).rounded()) & ~1)
            return (evenW, evenH)
        }

        func resolveDisplay(_ displayID: UInt32?, target: PadLiveViewTarget) -> TargetResolutionResult {
            guard !content.displays.isEmpty else { return .unavailable("未检测到可用显示器") }
            let display: SCDisplay
            if let explicitDisplayID = displayID {
                guard let match = content.displays.first(where: { $0.displayID == explicitDisplayID }) else {
                    return .unavailable("目标显示器已断开")
                }
                display = match
            } else {
                display = content.displays.first(where: { $0.displayID == mainDisplayID }) ?? content.displays[0]
            }
            let (outW, outH) = makeDimensions(sourcePoints: display.frame.size, displayID: display.displayID)
            let title = displayNames[display.displayID] ?? (display.displayID == mainDisplayID ? "主显示器" : "显示器 \(display.displayID)")
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let metadata = PadLiveViewMetadata(
                streamID: streamID,
                target: target,
                resolvedTitle: title,
                resolvedBundleID: nil,
                resolvedWindowID: nil,
                resolvedDisplayID: display.displayID,
                sourcePixelWidth: outW,
                sourcePixelHeight: outH,
                status: .streaming,
                statusMessage: nil
            )
            return .ready(
                ResolvedCaptureTarget(
                    filter: filter,
                    sourceRect: nil,
                    globalFrame: display.frame,
                    outputWidth: outW,
                    outputHeight: outH,
                    metadata: metadata
                )
            )
        }

        func resolveApplication(_ bundleID: String, target: PadLiveViewTarget) -> TargetResolutionResult {
            guard let scApp = content.applications.first(where: { $0.bundleIdentifier == bundleID }) else {
                return .unavailable("未找到正在运行的目标应用")
            }
            let appWindows = content.windows.filter {
                $0.owningApplication?.bundleIdentifier == bundleID
                    && $0.windowLayer == 0
                    && $0.frame.width >= 100
                    && $0.frame.height >= 60
            }
            let onScreenWindows = appWindows.filter { $0.isOnScreen }
            guard let primaryWindow = onScreenWindows.max(by: { ($0.frame.width * $0.frame.height) < ($1.frame.width * $1.frame.height) }) else {
                let fallbackDisplay = pickDisplay(for: appWindows.first?.frame)
                let (outW, outH) = makeDimensions(sourcePoints: CGSize(width: 1280, height: 800), displayID: fallbackDisplay.displayID)
                let metadata = PadLiveViewMetadata(
                    streamID: streamID,
                    target: target,
                    resolvedTitle: scApp.applicationName,
                    resolvedBundleID: bundleID,
                    resolvedWindowID: appWindows.first?.windowID,
                    resolvedDisplayID: fallbackDisplay.displayID,
                    sourcePixelWidth: outW,
                    sourcePixelHeight: outH,
                    status: .pausedMinimized,
                    statusMessage: "窗口已最小化或位于其他桌面空间"
                )
                return .paused(metadata, globalFrame: appWindows.first?.frame ?? fallbackDisplay.frame)
            }

            let display = pickDisplay(for: primaryWindow.frame)
            let clipped = primaryWindow.frame.intersection(display.frame)
            let globalFrame = (!clipped.isNull && clipped.width >= 40 && clipped.height >= 40) ? clipped : display.frame
            let localRect = CGRect(
                x: globalFrame.minX - display.frame.minX,
                y: globalFrame.minY - display.frame.minY,
                width: globalFrame.width,
                height: globalFrame.height
            )
            let (outW, outH) = makeDimensions(sourcePoints: globalFrame.size, displayID: display.displayID)
            let filter = SCContentFilter(display: display, including: [scApp], exceptingWindows: [])
            let metadata = PadLiveViewMetadata(
                streamID: streamID,
                target: target,
                resolvedTitle: scApp.applicationName,
                resolvedBundleID: bundleID,
                resolvedWindowID: primaryWindow.windowID,
                resolvedDisplayID: display.displayID,
                sourcePixelWidth: outW,
                sourcePixelHeight: outH,
                status: .streaming,
                statusMessage: nil
            )
            return .ready(
                ResolvedCaptureTarget(
                    filter: filter,
                    sourceRect: localRect,
                    globalFrame: globalFrame,
                    outputWidth: outW,
                    outputHeight: outH,
                    metadata: metadata
                )
            )
        }

        switch config.target {
        case .followFrontmost:
            if let bid = frontmost.bundleID, bid != ownBundleID {
                let appResult = resolveApplication(bid, target: .followFrontmost)
                if case .ready = appResult { return appResult }
            }
            if let topWindow = content.windows.first(where: {
                $0.windowLayer == 0
                    && $0.isOnScreen
                    && $0.frame.width >= 120
                    && $0.frame.height >= 80
                    && $0.owningApplication?.bundleIdentifier != ownBundleID
            }), let bid = topWindow.owningApplication?.bundleIdentifier {
                let appResult = resolveApplication(bid, target: .followFrontmost)
                if case .ready = appResult { return appResult }
            }
            return resolveDisplay(nil, target: .followFrontmost)

        case let .application(bundleID):
            return resolveApplication(bundleID, target: config.target)

        case let .window(windowID, fallbackBundleID):
            guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
                return .unavailable("目标窗口已关闭")
            }
            let appName = window.owningApplication?.applicationName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let winTitle = window.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let title = !appName.isEmpty ? appName : (winTitle.isEmpty ? "窗口" : winTitle)
            let bundleID = window.owningApplication?.bundleIdentifier ?? fallbackBundleID
            let display = pickDisplay(for: window.frame)
            guard window.isOnScreen else {
                let (outW, outH) = makeDimensions(sourcePoints: window.frame.size, displayID: display.displayID)
                let metadata = PadLiveViewMetadata(
                    streamID: streamID,
                    target: config.target,
                    resolvedTitle: title,
                    resolvedBundleID: bundleID,
                    resolvedWindowID: window.windowID,
                    resolvedDisplayID: display.displayID,
                    sourcePixelWidth: outW,
                    sourcePixelHeight: outH,
                    status: .pausedMinimized,
                    statusMessage: "窗口已最小化或隐藏"
                )
                return .paused(metadata, globalFrame: window.frame)
            }
            let (outW, outH) = makeDimensions(sourcePoints: window.frame.size, displayID: display.displayID)
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let metadata = PadLiveViewMetadata(
                streamID: streamID,
                target: config.target,
                resolvedTitle: title,
                resolvedBundleID: bundleID,
                resolvedWindowID: window.windowID,
                resolvedDisplayID: display.displayID,
                sourcePixelWidth: outW,
                sourcePixelHeight: outH,
                status: .streaming,
                statusMessage: nil
            )
            return .ready(
                ResolvedCaptureTarget(
                    filter: filter,
                    sourceRect: nil,
                    globalFrame: window.frame,
                    outputWidth: outW,
                    outputHeight: outH,
                    metadata: metadata
                )
            )

        case let .display(displayID):
            return resolveDisplay(displayID, target: config.target)
        }
    }
}

#endif
