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
import CoreMedia
import IOKit.pwr_mgt
import Network
import PadLiveViewTransport
@preconcurrency import ScreenCaptureKit
import VideoToolbox

private final class PixelBufferBox: @unchecked Sendable {
    let buffer: CVPixelBuffer
    let width: Int
    let height: Int
    let timestampUs: UInt64

    init(buffer: CVPixelBuffer, width: Int, height: Int, timestampUs: UInt64) {
        self.buffer = buffer
        self.width = width
        self.height = height
        self.timestampUs = timestampUs
    }
}

fileprivate struct ResolvedCaptureTarget {
    let filter: SCContentFilter
    let sourceRect: CGRect?
    let globalFrame: CGRect
    let outputWidth: Int
    let outputHeight: Int
    let metadata: PadLiveViewMetadata
}

fileprivate enum TargetResolutionResult {
    case ready(ResolvedCaptureTarget)
    case paused(PadLiveViewMetadata, globalFrame: CGRect)
    case unavailable(String)
}

/// Installs `NWListener` handlers before `start(queue:)` and forwards connections safely
/// once the owning `MacLiveViewSession` finishes initialization.
private final class LiveViewListenerBridge: @unchecked Sendable {
    private let lock = NSLock()
    private var attached = false
    private var cancelled = false
    private var bufferedConnections: [NWConnection] = []
    private var onNewConnection: (@Sendable (NWConnection) -> Void)?
    private var onStateUpdate: (@Sendable (NWListener.State) -> Void)?

    func handleNewConnection(_ connection: NWConnection) {
        enum Action {
            case forward(@Sendable (NWConnection) -> Void)
            case buffer
            case cancel
        }
        let action: Action = lock.withLock {
            if cancelled { return .cancel }
            if attached, let handler = onNewConnection { return .forward(handler) }
            guard bufferedConnections.count < 4 else { return .cancel }
            bufferedConnections.append(connection)
            return .buffer
        }
        switch action {
        case let .forward(handler):
            handler(connection)
        case .buffer:
            break
        case .cancel:
            connection.cancel()
        }
    }

    func handleStateUpdate(_ state: NWListener.State) {
        let handler = lock.withLock { onStateUpdate }
        handler?(state)
    }

    func attach(
        onNewConnection: @escaping @Sendable (NWConnection) -> Void,
        onStateUpdate: @escaping @Sendable (NWListener.State) -> Void
    ) {
        let pending: [NWConnection] = lock.withLock {
            self.onNewConnection = onNewConnection
            self.onStateUpdate = onStateUpdate
            attached = true
            let drained = bufferedConnections
            bufferedConnections.removeAll()
            return cancelled ? [] : drained
        }
        for connection in pending {
            onNewConnection(connection)
        }
    }

    func cancel() {
        let pending: [NWConnection] = lock.withLock {
            cancelled = true
            onNewConnection = nil
            onStateUpdate = nil
            let drained = bufferedConnections
            bufferedConnections.removeAll()
            return drained
        }
        for connection in pending {
            connection.cancel()
        }
    }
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
            onEvent: onEvent
        )
    }

    @MainActor
    fileprivate static func displayNamesByID() -> [UInt32: String] {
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
    fileprivate static func displayScaleFactorsByID() -> [UInt32: CGFloat] {
        var scales: [UInt32: CGFloat] = [:]
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                continue
            }
            scales[number.uint32Value] = max(1, screen.backingScaleFactor)
        }
        return scales
    }

    fileprivate static func resolveTarget(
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

private final class LiveViewStreamOutput: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let onSample: @Sendable (CMSampleBuffer) -> Void
    private let onStopError: @Sendable (Error) -> Void

    init(
        onSample: @escaping @Sendable (CMSampleBuffer) -> Void,
        onStopError: @escaping @Sendable (Error) -> Void
    ) {
        self.onSample = onSample
        self.onStopError = onStopError
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        onSample(sampleBuffer)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStopError(error)
    }
}

/// Hardware H.264 encoder with single-slot pending frame coalescing, strictly monotonic PTS,
/// deterministic invalidation, and atomic SPS/PPS + IDR output pairing.
private final class LiveViewH264Encoder: @unchecked Sendable {
    private let encodeQueue: DispatchQueue
    private let stateLock = NSLock()
    private var onEncodedUnit: (@Sendable (_ config: LiveViewPacket?, _ video: LiveViewPacket) -> Void)?
    private var onError: (@Sendable (String) -> Void)?

    // Single-slot bounded queue so slow encoding never accumulates CVPixelBuffers.
    private struct PendingRequest {
        let box: PixelBufferBox
        let bitrate: Int
        let maxFPS: Int
    }

    private var pendingRequest: PendingRequest?
    private var encodeDrainScheduled = false
    private var invalidated = false

    // Accessed strictly on `encodeQueue`.
    private var compressionSession: VTCompressionSession?
    private var currentWidth: Int = 0
    private var currentHeight: Int = 0
    private var currentBitrate: Int = 0
    private var currentFPS: Int = 0
    private var sequence: UInt64 = 0
    private var forceNextKeyframe = true
    private var lastFrameBox: PixelBufferBox?
    private var timestampTracker = LiveViewH264TimestampTracker()
    private var consecutiveEncodeFailures = 0

    init(encodeQueue: DispatchQueue) {
        self.encodeQueue = encodeQueue
    }

    func setCallbacks(
        onEncodedUnit: @escaping @Sendable (_ config: LiveViewPacket?, _ video: LiveViewPacket) -> Void,
        onError: @escaping @Sendable (String) -> Void
    ) {
        stateLock.withLock {
            self.onEncodedUnit = onEncodedUnit
            self.onError = onError
        }
    }

    func configure(width: Int, height: Int, bitrate: Int, maxFPS: Int) {
        encodeQueue.async {
            guard !self.isInvalidated else { return }
            self.configureOnQueue(width: width, height: height, bitrate: bitrate, maxFPS: maxFPS)
        }
    }

    func submit(pixelBuffer: CVPixelBuffer, timestampUs: UInt64, width: Int, height: Int, bitrate: Int, maxFPS: Int) {
        let box = PixelBufferBox(buffer: pixelBuffer, width: width, height: height, timestampUs: timestampUs)
        let shouldSchedule = stateLock.withLock { () -> Bool in
            guard !invalidated else { return false }
            pendingRequest = PendingRequest(box: box, bitrate: bitrate, maxFPS: maxFPS)
            if encodeDrainScheduled {
                return false
            }
            encodeDrainScheduled = true
            return true
        }
        guard shouldSchedule else { return }
        encodeQueue.async {
            self.drainPendingOnQueue()
        }
    }

    func requestKeyframe(bitrate: Int, maxFPS: Int) {
        encodeQueue.async {
            guard !self.isInvalidated else { return }
            self.forceNextKeyframe = true
            if let last = self.lastFrameBox {
                self.encodeOnQueue(box: last, bitrate: bitrate, maxFPS: maxFPS, forceKeyframe: true)
            }
        }
    }

    func clearCachedFrames() {
        stateLock.withLock {
            pendingRequest = nil
        }
        encodeQueue.async {
            self.lastFrameBox = nil
            self.forceNextKeyframe = true
            self.timestampTracker.reset()
        }
    }

    func invalidate() {
        let alreadyInvalidated = stateLock.withLock { () -> Bool in
            if invalidated { return true }
            invalidated = true
            pendingRequest = nil
            onEncodedUnit = nil
            onError = nil
            return false
        }
        guard !alreadyInvalidated else { return }
        // Strong capture ensures VTCompressionSessionInvalidate always runs even if session drops references.
        encodeQueue.async {
            if let session = self.compressionSession {
                VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
                VTCompressionSessionInvalidate(session)
                self.compressionSession = nil
            }
            self.lastFrameBox = nil
            self.currentWidth = 0
            self.currentHeight = 0
            self.timestampTracker.reset()
        }
    }

    private var isInvalidated: Bool {
        stateLock.withLock { invalidated }
    }

    private func drainPendingOnQueue() {
        while true {
            let next = stateLock.withLock { () -> PendingRequest? in
                if invalidated {
                    pendingRequest = nil
                    encodeDrainScheduled = false
                    return nil
                }
                guard let req = pendingRequest else {
                    encodeDrainScheduled = false
                    return nil
                }
                pendingRequest = nil
                return req
            }
            guard let next else { return }
            lastFrameBox = next.box
            encodeOnQueue(box: next.box, bitrate: next.bitrate, maxFPS: next.maxFPS, forceKeyframe: forceNextKeyframe)
        }
    }

    private func emitError(_ message: String) {
        let handler = stateLock.withLock { onError }
        handler?(message)
    }

    private func configureOnQueue(width: Int, height: Int, bitrate: Int, maxFPS: Int) {
        let evenW = max(2, width & ~1)
        let evenH = max(2, height & ~1)
        if let session = compressionSession, currentWidth == evenW, currentHeight == evenH {
            if currentBitrate != bitrate {
                currentBitrate = bitrate
                VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: bitrate as CFNumber)
                let bytesPerSec = max(125_000, bitrate / 8 * 3 / 2)
                VTSessionSetProperty(
                    session,
                    key: kVTCompressionPropertyKey_DataRateLimits,
                    value: [bytesPerSec, 1] as CFArray
                )
            }
            if currentFPS != maxFPS {
                currentFPS = maxFPS
                VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: maxFPS as CFNumber)
                VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: (maxFPS * 4) as CFNumber)
            }
            return
        }

        if let old = compressionSession {
            VTCompressionSessionInvalidate(old)
            compressionSession = nil
            timestampTracker.reset()
        }

        let encoderSpec: CFDictionary = [
            kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: kCFBooleanTrue!,
        ] as CFDictionary

        var sessionOut: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil,
            width: Int32(evenW),
            height: Int32(evenH),
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: encoderSpec,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &sessionOut
        )
        guard status == noErr, let session = sessionOut else {
            emitError("创建硬件视频编码器失败 (\(status))")
            return
        }

        let propertyChecks: [(CFString, CFTypeRef)] = [
            (kVTCompressionPropertyKey_RealTime, kCFBooleanTrue!),
            (kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_Main_AutoLevel),
            (kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse!),
            (kVTCompressionPropertyKey_AverageBitRate, bitrate as CFNumber),
            (kVTCompressionPropertyKey_ExpectedFrameRate, maxFPS as CFNumber),
            (kVTCompressionPropertyKey_MaxKeyFrameInterval, (maxFPS * 4) as CFNumber),
            (kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, 4.0 as CFNumber),
        ]
        for (key, value) in propertyChecks {
            let propStatus = VTSessionSetProperty(session, key: key, value: value)
            if propStatus != noErr,
               key == kVTCompressionPropertyKey_RealTime || key == kVTCompressionPropertyKey_AllowFrameReordering {
                VTCompressionSessionInvalidate(session)
                emitError("配置硬件视频编码器失败 (\(propStatus))")
                return
            }
        }
        let bytesPerSec = max(125_000, bitrate / 8 * 3 / 2)
        VTSessionSetProperty(
            session,
            key: kVTCompressionPropertyKey_DataRateLimits,
            value: [bytesPerSec, 1] as CFArray
        )

        let prepareStatus = VTCompressionSessionPrepareToEncodeFrames(session)
        guard prepareStatus == noErr else {
            VTCompressionSessionInvalidate(session)
            emitError("准备硬件视频编码器失败 (\(prepareStatus))")
            return
        }

        compressionSession = session
        currentWidth = evenW
        currentHeight = evenH
        currentBitrate = bitrate
        currentFPS = maxFPS
        consecutiveEncodeFailures = 0
        forceNextKeyframe = true
        timestampTracker.reset()
    }

    private func encodeOnQueue(box: PixelBufferBox, bitrate: Int, maxFPS: Int, forceKeyframe: Bool) {
        configureOnQueue(width: box.width, height: box.height, bitrate: bitrate, maxFPS: maxFPS)
        guard let session = compressionSession else { return }

        let monotonicPTSUs = timestampTracker.nextPTS(requestedUs: box.timestampUs)
        let pts = CMTime(value: Int64(bitPattern: monotonicPTSUs & 0x7FFF_FFFF_FFFF_FFFF), timescale: 1_000_000)
        var frameProperties: CFDictionary?
        if forceKeyframe {
            frameProperties = [kVTEncodeFrameOptionKey_ForceKeyFrame: kCFBooleanTrue!] as CFDictionary
            forceNextKeyframe = false
        }

        let widthU16 = UInt16(clamping: currentWidth)
        let heightU16 = UInt16(clamping: currentHeight)

        let status = VTCompressionSessionEncodeFrame(
            session,
            imageBuffer: box.buffer,
            presentationTimeStamp: pts,
            duration: .invalid,
            frameProperties: frameProperties,
            infoFlagsOut: nil
        ) { [weak self] callbackStatus, _, sampleBuffer in
            guard let self, !self.isInvalidated else { return }
            guard callbackStatus == noErr, let sampleBuffer else {
                self.encodeQueue.async {
                    self.recordEncodeFailure(status: callbackStatus)
                }
                return
            }
            self.handleEncodedSample(
                sampleBuffer,
                width: widthU16,
                height: heightU16,
                timestampUs: monotonicPTSUs
            )
        }
        if status != noErr {
            recordEncodeFailure(status: status)
        }
    }

    private func recordEncodeFailure(status: OSStatus) {
        consecutiveEncodeFailures += 1
        forceNextKeyframe = true
        if consecutiveEncodeFailures >= 3 {
            emitError("硬件视频编码持续失败 (\(status))")
        }
    }

    private func handleEncodedSample(
        _ sampleBuffer: CMSampleBuffer,
        width: UInt16,
        height: UInt16,
        timestampUs: UInt64
    ) {
        encodeQueue.async {
            self.consecutiveEncodeFailures = 0
        }
        let isKeyframe: Bool = {
            guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]],
                  let first = attachments.first else {
                return true
            }
            let notSync = (first[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false
            return !notSync
        }()

        var configPacket: LiveViewPacket?
        if isKeyframe,
           let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer),
           let paramSets = Self.extractParameterSets(from: formatDescription) {
            sequence &+= 1
            configPacket = LiveViewPacket(
                kind: .h264Config,
                isKeyframe: true,
                width: width,
                height: height,
                sequence: sequence,
                timestampUs: timestampUs,
                payload: paramSets.encode()
            )
        }

        guard let avccData = Self.extractAVCCData(from: sampleBuffer), !avccData.isEmpty else {
            return
        }
        sequence &+= 1
        let videoPacket = LiveViewPacket(
            kind: .h264VideoFrame,
            isKeyframe: isKeyframe,
            width: width,
            height: height,
            sequence: sequence,
            timestampUs: timestampUs,
            payload: avccData
        )
        let handler = stateLock.withLock { onEncodedUnit }
        handler?(configPacket, videoPacket)
    }

    private static func extractParameterSets(from format: CMFormatDescription) -> LiveViewH264ParameterSets? {
        var count = 0
        var nalHeaderLength: Int32 = 0
        let countStatus = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
            format,
            parameterSetIndex: 0,
            parameterSetPointerOut: nil,
            parameterSetSizeOut: nil,
            parameterSetCountOut: &count,
            nalUnitHeaderLengthOut: &nalHeaderLength
        )
        guard countStatus == noErr, count >= 2 else { return nil }

        var sets: [Data] = []
        sets.reserveCapacity(count)
        for index in 0..<count {
            var ptr: UnsafePointer<UInt8>?
            var size = 0
            let status = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                format,
                parameterSetIndex: index,
                parameterSetPointerOut: &ptr,
                parameterSetSizeOut: &size,
                parameterSetCountOut: nil,
                nalUnitHeaderLengthOut: nil
            )
            guard status == noErr, let ptr, size > 0 else { return nil }
            sets.append(Data(bytes: ptr, count: size))
        }
        guard sets.count >= 2 else { return nil }
        return LiveViewH264ParameterSets(sps: [sets[0]], pps: Array(sets.dropFirst()))
    }

    private static func extractAVCCData(from sampleBuffer: CMSampleBuffer) -> Data? {
        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return nil }
        let totalLength = CMBlockBufferGetDataLength(blockBuffer)
        guard totalLength > 0, totalLength <= PadLiveViewLimits.maxPacketBytes - 64 else { return nil }
        var data = Data(count: totalLength)
        let status = data.withUnsafeMutableBytes { rawBuffer -> OSStatus in
            guard let base = rawBuffer.baseAddress else { return kCMBlockBufferBadPointerParameterErr }
            return CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0, dataLength: totalLength, destination: base)
        }
        return status == kCMBlockBufferNoErr ? data : nil
    }
}

/// Manages one ephemeral authenticated TCP listener, serialized ScreenCaptureKit stream,
/// sleep assertion, and hardware H.264 encoder.
final class MacLiveViewSession: PadLiveViewHostSession, @unchecked Sendable {
    let streamID: String
    let port: UInt16
    let key: Data

    private let wire: LiveViewWire
    private let listener: NWListener
    private let listenerBridge: LiveViewListenerBridge
    private let listenerQueue = DispatchQueue(label: "fun.yunle.pad.liveview.net", qos: .userInteractive)
    private let captureQueue = DispatchQueue(label: "fun.yunle.pad.liveview.capture", qos: .userInteractive)
    private let encodeQueue = DispatchQueue(label: "fun.yunle.pad.liveview.encode", qos: .userInteractive)
    private let encoder: LiveViewH264Encoder
    private let onEvent: @Sendable (PadLiveViewHostEvent) -> Void

    private let stateLock = NSLock()
    private var _snapshot: PadLiveViewHostSnapshot
    private var _config: PadLiveViewConfig
    private var _stopped = false
    private var _pendingPeers: [ObjectIdentifier: NWConnection] = [:]
    private var _authorizedPeer: NWConnection?
    private var _backpressure = LiveViewBackpressureGate(maxInFlightFrames: 2)
    private var _establishmentTimeoutTask: Task<Void, Never>?
    private var _stream: SCStream?
    private var _streamOutput: LiveViewStreamOutput?
    private var _currentDisplayID: UInt32
    private var _currentWindowID: UInt32?
    private var _currentBundleID: String?
    private var _currentSourceRect: CGRect?
    private var _outputWidth: Int
    private var _outputHeight: Int
    private var _appliedMaxFPS: Int
    private var _appliedShowsCursor: Bool
    private var _appliedBitrate: Int
    private var _sleepAssertionID: IOPMAssertionID = 0
    private var _hasSleepAssertion = false
    private var _geometryTask: Task<Void, Never>?
    private var _hasStartedStream = false
    private var _isStreamingReady = false

    // Serialized capture coordinator state.
    private var _reconcileRunning = false
    private var _reconcileDirty = false
    private var _reconcileForceFilter = false
    private var _reconcileGeneration: UInt64 = 0

    var currentSnapshot: PadLiveViewHostSnapshot {
        stateLock.withLock { _snapshot }
    }

    private init(
        streamID: String,
        port: UInt16,
        key: Data,
        wire: LiveViewWire,
        listener: NWListener,
        listenerBridge: LiveViewListenerBridge,
        config: PadLiveViewConfig,
        initialResolved: ResolvedCaptureTarget?,
        initialSnapshot: PadLiveViewHostSnapshot,
        onEvent: @escaping @Sendable (PadLiveViewHostEvent) -> Void
    ) {
        self.streamID = streamID
        self.port = port
        self.key = key
        self.wire = wire
        self.listener = listener
        self.listenerBridge = listenerBridge
        self.encoder = LiveViewH264Encoder(encodeQueue: encodeQueue)
        self._config = config
        self._snapshot = initialSnapshot
        self._currentDisplayID = initialSnapshot.metadata.resolvedDisplayID
        self._currentWindowID = initialSnapshot.metadata.resolvedWindowID
        self._currentBundleID = initialSnapshot.metadata.resolvedBundleID
        self._currentSourceRect = initialResolved?.sourceRect
        self._outputWidth = initialResolved?.outputWidth ?? initialSnapshot.metadata.sourcePixelWidth
        self._outputHeight = initialResolved?.outputHeight ?? initialSnapshot.metadata.sourcePixelHeight
        self._appliedMaxFPS = config.maxFPS
        self._appliedShowsCursor = config.showsCursor
        self._appliedBitrate = config.quality.targetBitrate
        self.onEvent = onEvent

        self.encoder.setCallbacks(
            onEncodedUnit: { [weak self] configPacket, videoPacket in
                self?.sendEncodedUnit(configPacket: configPacket, videoPacket: videoPacket)
            },
            onError: { [weak self] message in
                guard let self else { return }
                self.onEvent(.failed(.encoderFailed, message))
                self.stop()
            }
        )
    }

    deinit {
        stop()
    }

    fileprivate static func create(
        streamID: String,
        config: PadLiveViewConfig,
        initialResolved: ResolvedCaptureTarget?,
        initialSnapshot: PadLiveViewHostSnapshot,
        onEvent: @escaping @Sendable (PadLiveViewHostEvent) -> Void
    ) async throws -> MacLiveViewSession {
        let key = LiveViewWire.newKey()
        let wire = LiveViewWire(key: key)
        let listener: NWListener
        do {
            listener = try NWListener(using: LiveViewWire.parameters())
        } catch {
            throw PadLiveViewProviderError.streamFailed("启动画面传输端口失败：\(error.localizedDescription)")
        }

        let bridge = LiveViewListenerBridge()
        let listenQueue = DispatchQueue(label: "fun.yunle.pad.liveview.listen", qos: .userInteractive)

        // Install handlers BEFORE calling listener.start(queue:) per Network.framework contract.
        listener.newConnectionHandler = { connection in
            bridge.handleNewConnection(connection)
        }

        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            final class ResumeFlag: @unchecked Sendable {
                private let lock = NSLock()
                private var resumed = false
                func claim() -> Bool {
                    lock.withLock {
                        if resumed { return false }
                        resumed = true
                        return true
                    }
                }
            }
            let flag = ResumeFlag()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let port = listener.port?.rawValue, flag.claim() {
                        continuation.resume(returning: port)
                        return
                    }
                case let .failed(error):
                    if flag.claim() {
                        bridge.cancel()
                        listener.cancel()
                        continuation.resume(throwing: PadLiveViewProviderError.streamFailed("监听端口失败：\(error.localizedDescription)"))
                        return
                    }
                case .cancelled:
                    if flag.claim() {
                        bridge.cancel()
                        continuation.resume(throwing: PadLiveViewProviderError.streamFailed("监听端口已取消"))
                        return
                    }
                default:
                    break
                }
                bridge.handleStateUpdate(state)
            }
            listener.start(queue: listenQueue)
        }

        let session = MacLiveViewSession(
            streamID: streamID,
            port: port,
            key: key,
            wire: wire,
            listener: listener,
            listenerBridge: bridge,
            config: config,
            initialResolved: initialResolved,
            initialSnapshot: initialSnapshot,
            onEvent: onEvent
        )
        session.attachListenerHandlers(initialResolved: initialResolved)
        session.startEstablishmentTimeout()
        return session
    }

    private func attachListenerHandlers(initialResolved: ResolvedCaptureTarget?) {
        let initialBox = Box(initialResolved)
        listenerBridge.attach(
            onNewConnection: { [weak self] connection in
                self?.acceptPeer(connection, initialResolved: initialBox.value)
            },
            onStateUpdate: { [weak self] state in
                if case let .failed(error) = state {
                    self?.onEvent(.failed(.streamFailed, "画面连接中断：\(error.localizedDescription)"))
                    self?.stop()
                }
            }
        )
    }

    private func startEstablishmentTimeout() {
        let task = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(10))
            } catch {
                return
            }
            guard let self else { return }
            let timedOut = self.stateLock.withLock { () -> Bool in
                !self._stopped && self._authorizedPeer == nil
            }
            if timedOut {
                self.onEvent(.failed(.streamFailed, "等待画面通道连接超时"))
                self.stop()
            }
        }
        stateLock.withLock {
            _establishmentTimeoutTask?.cancel()
            if _stopped {
                task.cancel()
            } else {
                _establishmentTimeoutTask = task
            }
        }
    }

    private final class Box<T>: @unchecked Sendable {
        let value: T
        init(_ value: T) { self.value = value }
    }

    private func acceptPeer(_ connection: NWConnection, initialResolved: ResolvedCaptureTarget?) {
        let shouldReject = stateLock.withLock { () -> Bool in
            if _stopped || _authorizedPeer != nil || _pendingPeers.count >= 4 {
                return true
            }
            _pendingPeers[ObjectIdentifier(connection)] = connection
            return false
        }
        if shouldReject {
            connection.cancel()
            return
        }

        // Install stateUpdateHandler before calling connection.start(queue:).
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                guard let self else { return }
                let wasActive = self.stateLock.withLock { !self._stopped && self._authorizedPeer === connection }
                if wasActive {
                    self.stop()
                } else {
                    self.dropPeer(connection)
                }
            default:
                break
            }
        }

        connection.start(queue: listenerQueue)
        connection.receive(
            minimumIncompleteLength: LiveViewWire.handshakeLength,
            maximumLength: LiveViewWire.handshakeLength
        ) { [weak self] data, _, _, error in
            guard let self else {
                connection.cancel()
                return
            }
            guard error == nil, let data, self.wire.verifyAuthHandshake(data, streamID: self.streamID) else {
                self.dropPeer(connection)
                return
            }
            let acceptedTimeout: (Bool, Task<Void, Never>?) = self.stateLock.withLock {
                guard !self._stopped, self._authorizedPeer == nil else {
                    return (false, nil)
                }
                self._pendingPeers.removeValue(forKey: ObjectIdentifier(connection))
                self._authorizedPeer = connection
                let timeout = self._establishmentTimeoutTask
                self._establishmentTimeoutTask = nil
                return (true, timeout)
            }
            acceptedTimeout.1?.cancel()
            guard acceptedTimeout.0 else {
                connection.cancel()
                return
            }

            self.watchPeerEOF(connection)
            self.acquireSleepAssertion()
            self.startGeometryLoop()
            self.scheduleReconcile(forceFilterUpdate: true, preferredInitial: initialResolved)
        }

        listenerQueue.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self else { return }
            let stillPending = self.stateLock.withLock {
                self._pendingPeers[ObjectIdentifier(connection)] != nil
            }
            if stillPending {
                self.dropPeer(connection)
            }
        }
    }

    private func watchPeerEOF(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64) { [weak self] _, _, isComplete, error in
            guard let self else { return }
            let stillActive = self.stateLock.withLock { !self._stopped && self._authorizedPeer === connection }
            guard stillActive else { return }
            if error != nil || isComplete {
                self.stop()
                return
            }
            self.watchPeerEOF(connection)
        }
    }

    private func dropPeer(_ connection: NWConnection) {
        stateLock.withLock {
            _pendingPeers.removeValue(forKey: ObjectIdentifier(connection))
            if _authorizedPeer === connection {
                _authorizedPeer = nil
            }
        }
        connection.cancel()
    }

    func update(config: PadLiveViewConfig) async {
        let sanitized = config.sanitized()
        let previousConfig = stateLock.withLock { () -> PadLiveViewConfig? in
            guard !_stopped else { return nil }
            let old = _config
            _config = sanitized
            _reconcileGeneration &+= 1
            return old
        }
        guard let previousConfig else { return }
        let targetChanged = previousConfig.target != sanitized.target
        scheduleReconcile(forceFilterUpdate: targetChanged, preferredInitial: nil)
    }

    func notifyFrontmostAppChanged() async {
        let shouldRefresh = stateLock.withLock { () -> Bool in
            !_stopped && _config.target == .followFrontmost
        }
        guard shouldRefresh else { return }
        scheduleReconcile(forceFilterUpdate: true, preferredInitial: nil)
    }

    func refreshTargetNow() async {
        let isActive = stateLock.withLock { !_stopped && _authorizedPeer != nil }
        guard isActive else { return }
        scheduleReconcile(forceFilterUpdate: true, preferredInitial: nil)
    }

    func requestKeyframe() {
        let (isStopped, isReady, bitrate, maxFPS) = stateLock.withLock {
            (_stopped, _isStreamingReady, _config.quality.targetBitrate, _config.maxFPS)
        }
        guard !isStopped, isReady else { return }
        encoder.requestKeyframe(bitrate: bitrate, maxFPS: maxFPS)
    }

    func stop() {
        let resources = stateLock.withLock { () -> (Bool, [NWConnection], SCStream?, Task<Void, Never>?, Task<Void, Never>?, IOPMAssertionID, Bool) in
            if _stopped {
                return (true, [], nil, nil, nil, 0, false)
            }
            _stopped = true
            _isStreamingReady = false
            _reconcileGeneration &+= 1
            _reconcileDirty = false
            var conns = Array(_pendingPeers.values)
            if let auth = _authorizedPeer { conns.append(auth) }
            _pendingPeers.removeAll()
            _authorizedPeer = nil
            _backpressure.reset()
            let stream = _stream
            _stream = nil
            _streamOutput = nil
            _hasStartedStream = false
            let geoTask = _geometryTask
            _geometryTask = nil
            let estTask = _establishmentTimeoutTask
            _establishmentTimeoutTask = nil
            let assertion = _sleepAssertionID
            let hasAssertion = _hasSleepAssertion
            _hasSleepAssertion = false
            _sleepAssertionID = 0
            return (false, conns, stream, geoTask, estTask, assertion, hasAssertion)
        }
        guard !resources.0 else { return }

        resources.3?.cancel()
        resources.4?.cancel()
        listenerBridge.cancel()
        listener.cancel()
        for conn in resources.1 {
            conn.cancel()
        }
        encoder.invalidate()
        if resources.6 {
            IOPMAssertionRelease(resources.5)
        }
        if let stream = resources.2 {
            Task {
                try? await stream.stopCapture()
            }
        }
        onEvent(.stopped)
    }

    private func acquireSleepAssertion() {
        stateLock.withLock {
            guard !_stopped, !_hasSleepAssertion else { return }
            var id: IOPMAssertionID = 0
            let status = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "YunPad 随身看屏进行中" as CFString,
                &id
            )
            if status == kIOReturnSuccess {
                _sleepAssertionID = id
                _hasSleepAssertion = true
            }
        }
    }

    private func startGeometryLoop() {
        let task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.0))
                guard !Task.isCancelled, let self else { return }
                let stopped = self.stateLock.withLock { self._stopped }
                guard !stopped else { return }
                self.scheduleReconcile(forceFilterUpdate: false, preferredInitial: nil)
            }
        }
        stateLock.withLock {
            _geometryTask?.cancel()
            _geometryTask = _stopped ? nil : task
            if _stopped { task.cancel() }
        }
    }

    /// Single-flight serialized capture reconciler preventing concurrent `SCStream` creation.
    private func scheduleReconcile(forceFilterUpdate: Bool, preferredInitial: ResolvedCaptureTarget?) {
        let shouldStart = stateLock.withLock { () -> Bool in
            guard !_stopped else { return false }
            if forceFilterUpdate {
                _reconcileForceFilter = true
            }
            if _reconcileRunning {
                _reconcileDirty = true
                return false
            }
            _reconcileRunning = true
            _reconcileDirty = false
            return true
        }
        guard shouldStart else { return }

        let initialBox = Box(preferredInitial)
        Task { [weak self] in
            guard let self else { return }
            var pendingInitial = initialBox.value
            while true {
                let (stopped, config, force, generation) = self.stateLock.withLock { () -> (Bool, PadLiveViewConfig, Bool, UInt64) in
                    let f = self._reconcileForceFilter
                    self._reconcileForceFilter = false
                    return (self._stopped, self._config, f, self._reconcileGeneration)
                }
                if stopped {
                    self.stateLock.withLock { self._reconcileRunning = false }
                    return
                }

                await self.runReconcileStep(
                    config: config,
                    forceFilterUpdate: force,
                    generation: generation,
                    preferredInitial: pendingInitial
                )
                pendingInitial = nil

                let keepRunning = self.stateLock.withLock { () -> Bool in
                    if self._stopped || !self._reconcileDirty {
                        self._reconcileRunning = false
                        self._reconcileDirty = false
                        return false
                    }
                    self._reconcileDirty = false
                    return true
                }
                if !keepRunning { return }
            }
        }
    }

    private func runReconcileStep(
        config: PadLiveViewConfig,
        forceFilterUpdate: Bool,
        generation: UInt64,
        preferredInitial: ResolvedCaptureTarget?
    ) async {
        let result: TargetResolutionResult
        if let preferredInitial, forceFilterUpdate {
            result = .ready(preferredInitial)
        } else {
            let content: SCShareableContent
            do {
                content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            } catch {
                return
            }
            guard isCurrentReconcile(generation: generation) else { return }
            result = await MacLiveViewProvider.resolveTarget(
                streamID: streamID,
                config: config,
                content: content
            )
            guard isCurrentReconcile(generation: generation) else { return }
        }

        switch result {
        case let .ready(resolved):
            let prev = stateLock.withLock {
                (
                    _snapshot,
                    _currentDisplayID,
                    _currentWindowID,
                    _currentBundleID,
                    _currentSourceRect,
                    _outputWidth,
                    _outputHeight,
                    _appliedMaxFPS,
                    _appliedShowsCursor,
                    _appliedBitrate,
                    _hasStartedStream
                )
            }
            let needsUpdate = forceFilterUpdate
                || !prev.10
                || prev.1 != resolved.metadata.resolvedDisplayID
                || prev.2 != resolved.metadata.resolvedWindowID
                || prev.3 != resolved.metadata.resolvedBundleID
                || prev.4 != resolved.sourceRect
                || prev.5 != resolved.outputWidth
                || prev.6 != resolved.outputHeight
                || prev.7 != config.maxFPS
                || prev.8 != config.showsCursor
                || prev.9 != config.quality.targetBitrate
            if needsUpdate {
                await startOrUpdateStream(with: resolved, config: config, generation: generation)
            } else {
                let updated = PadLiveViewHostSnapshot(metadata: resolved.metadata, globalFrame: resolved.globalFrame)
                let changed = stateLock.withLock { () -> Bool in
                    guard !_stopped, _reconcileGeneration == generation else { return false }
                    _isStreamingReady = true
                    guard _snapshot != updated else { return false }
                    _snapshot = updated
                    return true
                }
                if changed {
                    onEvent(.metadataUpdated(updated))
                }
            }

        case let .paused(metadata, globalFrame):
            await suspendActiveStream()
            guard isCurrentReconcile(generation: generation) else { return }
            let updated = PadLiveViewHostSnapshot(metadata: metadata, globalFrame: globalFrame)
            let changed = stateLock.withLock { () -> Bool in
                guard !_stopped, _reconcileGeneration == generation, _snapshot != updated else { return false }
                _snapshot = updated
                return true
            }
            if changed {
                onEvent(.metadataUpdated(updated))
            }

        case let .unavailable(message):
            await suspendActiveStream()
            guard isCurrentReconcile(generation: generation) else { return }
            let current = stateLock.withLock { _snapshot }
            let unavailableMeta = PadLiveViewMetadata(
                streamID: streamID,
                target: config.target,
                resolvedTitle: current.metadata.resolvedTitle,
                resolvedBundleID: current.metadata.resolvedBundleID,
                resolvedWindowID: current.metadata.resolvedWindowID,
                resolvedDisplayID: current.metadata.resolvedDisplayID,
                sourcePixelWidth: current.metadata.sourcePixelWidth,
                sourcePixelHeight: current.metadata.sourcePixelHeight,
                status: .targetUnavailable,
                statusMessage: message
            )
            let updated = PadLiveViewHostSnapshot(metadata: unavailableMeta, globalFrame: current.globalFrame)
            let changed = stateLock.withLock { () -> Bool in
                guard !_stopped, _reconcileGeneration == generation, _snapshot != updated else { return false }
                _snapshot = updated
                return true
            }
            if changed {
                onEvent(.metadataUpdated(updated))
            }
        }
    }

    private func isCurrentReconcile(generation: UInt64) -> Bool {
        stateLock.withLock { !_stopped && _reconcileGeneration == generation }
    }

    private func suspendActiveStream() async {
        let oldStream = stateLock.withLock { () -> SCStream? in
            _isStreamingReady = false
            _hasStartedStream = false
            let stream = _stream
            _stream = nil
            _streamOutput = nil
            return stream
        }
        encoder.clearCachedFrames()
        if let oldStream {
            try? await oldStream.stopCapture()
        }
    }

    private func startOrUpdateStream(
        with resolved: ResolvedCaptureTarget,
        config: PadLiveViewConfig,
        generation: UInt64
    ) async {
        guard isCurrentReconcile(generation: generation) else { return }

        let streamConfig = SCStreamConfiguration()
        streamConfig.width = resolved.outputWidth
        streamConfig.height = resolved.outputHeight
        streamConfig.showsCursor = config.showsCursor
        streamConfig.capturesAudio = false
        streamConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(config.maxFPS))
        streamConfig.queueDepth = 3
        streamConfig.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        if let sourceRect = resolved.sourceRect, sourceRect.width >= 2, sourceRect.height >= 2 {
            streamConfig.sourceRect = sourceRect
        }

        encoder.configure(
            width: resolved.outputWidth,
            height: resolved.outputHeight,
            bitrate: config.quality.targetBitrate,
            maxFPS: config.maxFPS
        )

        let existingStream = stateLock.withLock { _stream }
        if let existingStream {
            do {
                try await existingStream.updateContentFilter(resolved.filter)
                try await existingStream.updateConfiguration(streamConfig)
                guard isCurrentReconcile(generation: generation) else { return }
                applyResolvedSnapshot(resolved, config: config)
                requestKeyframe()
                return
            } catch {
                try? await existingStream.stopCapture()
                stateLock.withLock {
                    if _stream === existingStream {
                        _stream = nil
                        _streamOutput = nil
                        _hasStartedStream = false
                        _isStreamingReady = false
                    }
                }
            }
        }

        await startNewStream(filter: resolved.filter, streamConfig: streamConfig, resolved: resolved, config: config, generation: generation)
    }

    private func startNewStream(
        filter: SCContentFilter,
        streamConfig: SCStreamConfiguration,
        resolved: ResolvedCaptureTarget,
        config: PadLiveViewConfig,
        generation: UInt64
    ) async {
        guard isCurrentReconcile(generation: generation) else { return }

        let output = LiveViewStreamOutput(
            onSample: { [weak self] sampleBuffer in
                self?.handleCapturedSample(sampleBuffer)
            },
            onStopError: { [weak self] error in
                guard let self else { return }
                let stillActive = self.stateLock.withLock { !self._stopped }
                guard stillActive else { return }
                self.onEvent(.failed(.streamFailed, "屏幕采集已中断：\(error.localizedDescription)"))
                self.stop()
            }
        )
        let stream = SCStream(filter: filter, configuration: streamConfig, delegate: output)
        do {
            try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: captureQueue)
            try await stream.startCapture()
        } catch {
            if isCurrentReconcile(generation: generation) {
                onEvent(.failed(.streamFailed, "启动实时采集失败：\(error.localizedDescription)"))
                stop()
            }
            return
        }

        let previousStream: SCStream? = stateLock.withLock {
            guard !_stopped, _reconcileGeneration == generation else {
                return stream
            }
            let old = _stream
            _stream = stream
            _streamOutput = output
            _hasStartedStream = true
            _isStreamingReady = true
            return old
        }
        if let previousStream {
            try? await previousStream.stopCapture()
            if previousStream === stream {
                return
            }
        }

        applyResolvedSnapshot(resolved, config: config)
    }

    private func applyResolvedSnapshot(_ resolved: ResolvedCaptureTarget, config: PadLiveViewConfig) {
        let snapshot = PadLiveViewHostSnapshot(metadata: resolved.metadata, globalFrame: resolved.globalFrame)
        let changed = stateLock.withLock { () -> Bool in
            _currentDisplayID = resolved.metadata.resolvedDisplayID
            _currentWindowID = resolved.metadata.resolvedWindowID
            _currentBundleID = resolved.metadata.resolvedBundleID
            _currentSourceRect = resolved.sourceRect
            _outputWidth = resolved.outputWidth
            _outputHeight = resolved.outputHeight
            _appliedMaxFPS = config.maxFPS
            _appliedShowsCursor = config.showsCursor
            _appliedBitrate = config.quality.targetBitrate
            _isStreamingReady = true
            guard _snapshot != snapshot else { return false }
            _snapshot = snapshot
            return true
        }
        if changed {
            onEvent(.metadataUpdated(snapshot))
        }
    }

    private func handleCapturedSample(_ sampleBuffer: CMSampleBuffer) {
        guard CMSampleBufferIsValid(sampleBuffer),
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let first = attachments.first,
           let statusRaw = first[.status] as? Int,
           let status = SCFrameStatus(rawValue: statusRaw),
           status != .complete {
            return
        }

        let (stopped, isReady, width, height, bitrate, maxFPS) = stateLock.withLock {
            (_stopped, _isStreamingReady, _outputWidth, _outputHeight, _config.quality.targetBitrate, _config.maxFPS)
        }
        guard !stopped, isReady else { return }

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let timestampUs: UInt64 = pts.isNumeric && pts.seconds >= 0
            ? UInt64((pts.seconds * 1_000_000.0).rounded())
            : UInt64((ProcessInfo.processInfo.systemUptime * 1_000_000.0).rounded())

        encoder.submit(
            pixelBuffer: pixelBuffer,
            timestampUs: timestampUs,
            width: width,
            height: height,
            bitrate: bitrate,
            maxFPS: maxFPS
        )
    }

    private func sendEncodedUnit(configPacket: LiveViewPacket?, videoPacket: LiveViewPacket) {
        let peer: NWConnection? = stateLock.withLock {
            guard !_stopped, _isStreamingReady, let auth = _authorizedPeer else { return nil }
            guard _backpressure.admitVideoFrame(isKeyframe: videoPacket.isKeyframe) == .send else {
                return nil
            }
            return auth
        }
        guard let peer else { return }

        let configFrame: Data?
        let videoFrame: Data
        do {
            configFrame = try configPacket.map(wire.encodeFrame)
            videoFrame = try wire.encodeFrame(videoPacket)
        } catch {
            let needsRecovery = stateLock.withLock { _backpressure.markFrameCompleted() }
            if needsRecovery { requestKeyframe() }
            return
        }

        if let configFrame {
            peer.send(content: configFrame, completion: .contentProcessed { [weak self] error in
                if error != nil { self?.stop() }
            })
        }

        peer.send(content: videoFrame, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            if error != nil {
                self.stop()
                return
            }
            let needsRecovery = self.stateLock.withLock { self._backpressure.markFrameCompleted() }
            if needsRecovery {
                self.requestKeyframe()
            }
        })
    }
}
#endif
