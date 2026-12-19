import Foundation

/// Shared bounds for on-demand live view negotiation, encoding, and framing.
public enum PadLiveViewLimits {
    public static let maxTargets = 48
    // Leave room for base64 expansion and window metadata in the control frame.
    public static let maxTargetIconBytes = 10 * 1024
    public static let minDimension = 320
    public static let maxDimension = 1920
    public static let minFPS = 5
    public static let maxFPS = 30
    public static let maxPacketBytes = 2 * 1024 * 1024
}

/// Target scope selected by the user for on-demand live viewing.
public enum PadLiveViewTarget: Codable, Equatable, Hashable, Sendable {
    case followFrontmost
    case application(bundleID: String)
    case window(windowID: UInt32, bundleID: String?)
    case display(displayID: UInt32?)
}

/// Quality preset balancing crispness, frame rate, and Wi-Fi bandwidth.
public enum PadLiveViewQuality: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
    case saver
    case balanced
    case sharp

    public var displayName: String {
        switch self {
        case .saver: "省流"
        case .balanced: "均衡"
        case .sharp: "高清"
        }
    }

    public var maxSide: Int {
        switch self {
        case .saver: 960
        case .balanced: 1280
        case .sharp: 1600
        }
    }

    public var maxFPS: Int {
        switch self {
        case .saver: 15
        case .balanced: 24
        case .sharp: 24
        }
    }

    public var targetBitrate: Int {
        switch self {
        case .saver: 1_000_000
        case .balanced: 2_000_000
        case .sharp: 3_500_000
        }
    }
}

/// Stream configuration sent from the client when starting or updating live view.
public struct PadLiveViewConfig: Codable, Equatable, Hashable, Sendable {
    public var target: PadLiveViewTarget
    public var quality: PadLiveViewQuality
    public var maxPixelWidth: Int
    public var maxPixelHeight: Int
    public var maxFPS: Int
    public var showsCursor: Bool

    public init(
        target: PadLiveViewTarget = .followFrontmost,
        quality: PadLiveViewQuality = .balanced,
        maxPixelWidth: Int = 1280,
        maxPixelHeight: Int = 1280,
        maxFPS: Int = 24,
        showsCursor: Bool = true
    ) {
        self.target = target
        self.quality = quality
        self.maxPixelWidth = maxPixelWidth
        self.maxPixelHeight = maxPixelHeight
        self.maxFPS = maxFPS
        self.showsCursor = showsCursor
    }

    /// Clamps dimensions to valid even bounds and frame rate to supported limits.
    public func sanitized() -> PadLiveViewConfig {
        var copy = self
        let clampedW = min(max(maxPixelWidth, PadLiveViewLimits.minDimension), PadLiveViewLimits.maxDimension)
        let clampedH = min(max(maxPixelHeight, PadLiveViewLimits.minDimension), PadLiveViewLimits.maxDimension)
        copy.maxPixelWidth = max(2, clampedW & ~1)
        copy.maxPixelHeight = max(2, clampedH & ~1)
        copy.maxFPS = min(max(maxFPS, PadLiveViewLimits.minFPS), PadLiveViewLimits.maxFPS)
        return copy
    }
}

/// Selectable running application window or display returned by the Mac host.
public struct PadLiveViewTargetItem: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let target: PadLiveViewTarget
    public let title: String
    public let subtitle: String?
    public let bundleID: String?
    public let windowID: UInt32?
    public let displayID: UInt32?
    public let isFrontmost: Bool
    public let isMinimized: Bool
    public var iconPNG: Data?

    public init(
        id: String,
        target: PadLiveViewTarget,
        title: String,
        subtitle: String? = nil,
        bundleID: String? = nil,
        windowID: UInt32? = nil,
        displayID: UInt32? = nil,
        isFrontmost: Bool = false,
        isMinimized: Bool = false
    ) {
        self.id = id
        self.target = target
        self.title = title
        self.subtitle = subtitle
        self.bundleID = bundleID
        self.windowID = windowID
        self.displayID = displayID
        self.isFrontmost = isFrontmost
        self.isMinimized = isMinimized
    }
}

/// Lifecycle state of the host-side live view capture stream.
public enum PadLiveViewStatus: String, Codable, Equatable, Hashable, Sendable {
    case starting
    case streaming
    case pausedMinimized
    case targetUnavailable
    case stopped
}

/// Structured failure reason returned when live view cannot start or continue.
public enum PadLiveViewFailureReason: String, Codable, Equatable, Hashable, Sendable {
    case permissionDenied
    case targetUnavailable
    case noDisplay
    case encoderFailed
    case streamFailed
}

/// Snapshot metadata describing the active live view target and encoded dimensions.
public struct PadLiveViewMetadata: Codable, Equatable, Hashable, Sendable {
    public let streamID: String
    public let target: PadLiveViewTarget
    public let resolvedTitle: String
    public let resolvedBundleID: String?
    public let resolvedWindowID: UInt32?
    public let resolvedDisplayID: UInt32
    public let sourcePixelWidth: Int
    public let sourcePixelHeight: Int
    public let status: PadLiveViewStatus
    public let statusMessage: String?

    public init(
        streamID: String,
        target: PadLiveViewTarget,
        resolvedTitle: String,
        resolvedBundleID: String? = nil,
        resolvedWindowID: UInt32? = nil,
        resolvedDisplayID: UInt32,
        sourcePixelWidth: Int,
        sourcePixelHeight: Int,
        status: PadLiveViewStatus,
        statusMessage: String? = nil
    ) {
        self.streamID = streamID
        self.target = target
        self.resolvedTitle = resolvedTitle
        self.resolvedBundleID = resolvedBundleID
        self.resolvedWindowID = resolvedWindowID
        self.resolvedDisplayID = resolvedDisplayID
        self.sourcePixelWidth = sourcePixelWidth
        self.sourcePixelHeight = sourcePixelHeight
        self.status = status
        self.statusMessage = statusMessage
    }
}

/// Direct pointer action mapped from normalized touch coordinates on the live video frame.
public enum PadLiveViewPointerAction: String, Codable, Equatable, Hashable, Sendable {
    case move
    case leftClick
    case doubleClick
    case rightClick
    case leftDown
    case leftDrag
    case leftUp
}
