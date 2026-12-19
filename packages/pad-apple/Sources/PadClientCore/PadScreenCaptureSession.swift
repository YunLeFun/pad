import Foundation
import PadProtocol

/// Received frozen screen frame ready for cropping and annotation on the client.
public struct PadCaptureFramePayload: Equatable, Sendable {
    public let captureID: String
    public let displayID: UInt32
    public let displays: [PadCaptureDisplay]
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let windows: [PadCaptureWindow]
    public let previewJPEG: Data

    public init(
        captureID: String,
        displayID: UInt32,
        displays: [PadCaptureDisplay],
        pixelWidth: Int,
        pixelHeight: Int,
        windows: [PadCaptureWindow],
        previewJPEG: Data
    ) {
        self.captureID = captureID
        self.displayID = displayID
        self.displays = displays
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.windows = windows
        self.previewJPEG = previewJPEG
    }
}

/// Host response after executing a crop/annotate commit action.
public struct PadCaptureCommitOutcome: Equatable, Sendable {
    public let ok: Bool
    public let message: String?
    public let extractedText: String?
    public let exportedImage: Data?

    public init(
        ok: Bool,
        message: String? = nil,
        extractedText: String? = nil,
        exportedImage: Data? = nil
    ) {
        self.ok = ok
        self.message = message
        self.extractedText = extractedText
        self.exportedImage = exportedImage
    }
}

/// Structured error returned when requesting a remote screen capture frame.
public enum PadCaptureClientError: Error, Equatable, Sendable {
    case permissionDenied(String)
    case unsupportedHost
    case disconnected
    case timedOut
    case failed(PadCaptureFailureReason, String)

    public var message: String {
        switch self {
        case let .permissionDenied(text): text
        case .unsupportedHost: "Mac 端云板版本较旧，不支持单帧截屏"
        case .disconnected: "未连接 Mac"
        case .timedOut: "等待 Mac 截屏超时"
        case let .failed(_, text): text
        }
    }
}

/// Interactive resize handles for the frozen-frame crop rectangle.
public enum PadCaptureCropHandle: CaseIterable, Equatable, Sendable {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
    case top
    case bottom
    case left
    case right
}

/// Pure normalized-coordinate geometry helpers for window snapping, resizing, dragging, and magnetic edge snap.
public enum PadCaptureGeometry {
    /// Returns the frontmost window (earliest in z-order array) containing `point`.
    public static func hitTestWindow(
        at point: PadNormalizedPoint,
        in windows: [PadCaptureWindow]
    ) -> PadCaptureWindow? {
        let clamped = point.clamped()
        return windows.first { $0.frame.contains(clamped) }
    }

    /// Creates a valid normalized rectangle from any two drag corners.
    public static func rectFromTwoPoints(
        _ a: PadNormalizedPoint,
        _ b: PadNormalizedPoint,
        minSize: Double = 0.03
    ) -> PadNormalizedRect {
        let p1 = a.clamped()
        let p2 = b.clamped()
        var left = min(p1.x, p2.x)
        var top = min(p1.y, p2.y)
        var right = max(p1.x, p2.x)
        var bottom = max(p1.y, p2.y)
        let boundedMin = min(max(minSize, PadScreenCaptureLimits.minCropFraction), 1)
        if right - left < boundedMin {
            if left + boundedMin <= 1 {
                right = left + boundedMin
            } else {
                left = max(0, right - boundedMin)
            }
        }
        if bottom - top < boundedMin {
            if top + boundedMin <= 1 {
                bottom = top + boundedMin
            } else {
                top = max(0, bottom - boundedMin)
            }
        }
        return PadNormalizedRect(x: left, y: top, width: right - left, height: bottom - top).clamped()
    }

    /// Moves a crop rectangle by `(dx, dy)` while clamping within `[0, 1]` and preserving its size.
    public static func movedRect(_ rect: PadNormalizedRect, dx: Double, dy: Double) -> PadNormalizedRect {
        let c = rect.clamped()
        let nx = min(max(c.x + (dx.isFinite ? dx : 0), 0), max(0, 1 - c.width))
        let ny = min(max(c.y + (dy.isFinite ? dy : 0), 0), max(0, 1 - c.height))
        return PadNormalizedRect(x: nx, y: ny, width: c.width, height: c.height)
    }

    /// Resizes a crop rectangle by moving `handle` to `point`, enforcing `minSize` and clamping to `[0, 1]`.
    public static func resizedRect(
        _ rect: PadNormalizedRect,
        handle: PadCaptureCropHandle,
        to point: PadNormalizedPoint,
        minSize: Double = 0.03
    ) -> PadNormalizedRect {
        let c = rect.clamped()
        let p = point.clamped()
        let boundedMin = min(max(minSize, PadScreenCaptureLimits.minCropFraction), 1)

        var left = c.minX
        var right = c.maxX
        var top = c.minY
        var bottom = c.maxY

        switch handle {
        case .topLeft:
            left = min(p.x, right - boundedMin)
            top = min(p.y, bottom - boundedMin)
        case .topRight:
            right = max(p.x, left + boundedMin)
            top = min(p.y, bottom - boundedMin)
        case .bottomLeft:
            left = min(p.x, right - boundedMin)
            bottom = max(p.y, top + boundedMin)
        case .bottomRight:
            right = max(p.x, left + boundedMin)
            bottom = max(p.y, top + boundedMin)
        case .top:
            top = min(p.y, bottom - boundedMin)
        case .bottom:
            bottom = max(p.y, top + boundedMin)
        case .left:
            left = min(p.x, right - boundedMin)
        case .right:
            right = max(p.x, left + boundedMin)
        }

        left = min(max(left, 0), 1 - boundedMin)
        top = min(max(top, 0), 1 - boundedMin)
        right = max(left + boundedMin, min(right, 1))
        bottom = max(top + boundedMin, min(bottom, 1))

        return PadNormalizedRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// Magnetically snaps crop edges to nearby display borders or window edges within `threshold`.
    public static func snappedRect(
        _ rect: PadNormalizedRect,
        to windows: [PadCaptureWindow],
        threshold: Double = 0.014
    ) -> (rect: PadNormalizedRect, didSnap: Bool) {
        let c = rect.clamped()
        var left = c.minX
        var right = c.maxX
        var top = c.minY
        var bottom = c.maxY
        var snapped = false

        var xTargets: [Double] = [0, 1]
        var yTargets: [Double] = [0, 1]
        for window in windows {
            let wf = window.frame.clamped()
            xTargets.append(wf.minX)
            xTargets.append(wf.maxX)
            yTargets.append(wf.minY)
            yTargets.append(wf.maxY)
        }

        if let match = nearest(to: left, in: xTargets, threshold: threshold), right - match >= 0.03 {
            left = match
            snapped = true
        }
        if let match = nearest(to: right, in: xTargets, threshold: threshold), match - left >= 0.03 {
            right = match
            snapped = true
        }
        if let match = nearest(to: top, in: yTargets, threshold: threshold), bottom - match >= 0.03 {
            top = match
            snapped = true
        }
        if let match = nearest(to: bottom, in: yTargets, threshold: threshold), match - top >= 0.03 {
            bottom = match
            snapped = true
        }

        let result = PadNormalizedRect(x: left, y: top, width: right - left, height: bottom - top).clamped()
        return (result, snapped)
    }

    private static func nearest(to value: Double, in targets: [Double], threshold: Double) -> Double? {
        var best: Double?
        var bestDistance = threshold
        for target in targets {
            let distance = abs(target - value)
            if distance <= bestDistance {
                bestDistance = distance
                best = target
            }
        }
        return best
    }
}

/// Option 1 fallback state machine: two-tap anchor driving native macOS `⌘⌃⇧4` clipboard screenshot.
/// Converts continuous drag-and-hold into Aim -> Tap/Volume Anchor -> Relay Slide (with optional hold-to-pan Spacebar) -> Tap/Volume Shutter.
public struct PadFallbackCaptureStateMachine: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case idle
        case aiming(windowMode: Bool)
        case dragging(panning: Bool)
    }

    public private(set) var phase: Phase = .idle

    public init() {}

    public mutating func begin() -> [PadCommand] {
        phase = .aiming(windowMode: false)
        return [
            .keyTap(
                keyCode: .four,
                modifiers: [.command, .control, .shift],
                emitModifierFlagsChanged: true
            ),
        ]
    }

    public mutating func primaryTrigger() -> (commands: [PadCommand], completed: Bool) {
        switch phase {
        case .idle:
            return ([], false)
        case let .aiming(windowMode):
            if windowMode {
                phase = .idle
                return ([.mouseClick(button: .left)], true)
            }
            phase = .dragging(panning: false)
            return ([.mouseButton(button: .left, isDown: true)], false)
        case let .dragging(panning):
            var commands: [PadCommand] = []
            if panning {
                commands.append(.keyState(keyCode: .space, modifiers: [], isDown: false))
            }
            commands.append(.mouseButton(button: .left, isDown: false))
            phase = .idle
            return (commands, true)
        }
    }

    public mutating func toggleWindowMode() -> [PadCommand] {
        guard case let .aiming(windowMode) = phase else { return [] }
        phase = .aiming(windowMode: !windowMode)
        return [.keyTap(keyCode: .space, modifiers: [], emitModifierFlagsChanged: false)]
    }

    public mutating func setPanning(_ active: Bool) -> [PadCommand] {
        guard case let .dragging(panning) = phase, panning != active else { return [] }
        phase = .dragging(panning: active)
        return [.keyState(keyCode: .space, modifiers: [], isDown: active)]
    }

    /// Renews the Mac server's 3-second held-button lease while paused mid-selection.
    public func leaseHeartbeat() -> [PadCommand] {
        guard case .dragging = phase else { return [] }
        return [.mouseButton(button: .left, isDown: true)]
    }

    public mutating func cancel() -> [PadCommand] {
        var commands: [PadCommand] = []
        switch phase {
        case .idle:
            return []
        case .aiming:
            commands.append(.keyTap(keyCode: .escape, modifiers: [], emitModifierFlagsChanged: false))
        case let .dragging(panning):
            if panning {
                commands.append(.keyState(keyCode: .space, modifiers: [], isDown: false))
            }
            commands.append(.mouseButton(button: .left, isDown: false))
            commands.append(.keyTap(keyCode: .escape, modifiers: [], emitModifierFlagsChanged: false))
        }
        phase = .idle
        return commands
    }
}
