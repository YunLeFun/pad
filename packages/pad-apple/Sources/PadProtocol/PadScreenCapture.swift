import Foundation

/// Shared size and count bounds for remote screen capture frames and annotations.
public enum PadScreenCaptureLimits {
    public static let maxPreviewBytes = 640 * 1024
    public static let maxExportBytes = 650 * 1024
    public static let maxWindows = 32
    public static let maxAnnotations = 64
    public static let maxPointsPerStroke = 512
    public static let minCropFraction = 0.005
}

/// Top-left normalized point inside a captured display (`[0, 1]` on both axes).
public struct PadNormalizedPoint: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public func clamped() -> PadNormalizedPoint {
        let cx = x.isFinite ? min(max(x, 0), 1) : 0
        let cy = y.isFinite ? min(max(y, 0), 1) : 0
        return PadNormalizedPoint(x: cx, y: cy)
    }
}

/// Top-left normalized rectangle inside a captured display (`[0, 1]` on both axes).
public struct PadNormalizedRect: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public static let full = PadNormalizedRect(x: 0, y: 0, width: 1, height: 1)

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var minX: Double { x }
    public var minY: Double { y }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }

    public var isValid: Bool {
        x.isFinite && y.isFinite && width.isFinite && height.isFinite
            && x >= -0.0001 && y >= -0.0001
            && width >= PadScreenCaptureLimits.minCropFraction
            && height >= PadScreenCaptureLimits.minCropFraction
            && x + width <= 1.0001
            && y + height <= 1.0001
    }

    public func clamped() -> PadNormalizedRect {
        guard x.isFinite, y.isFinite, width.isFinite, height.isFinite else {
            return .full
        }
        let left = min(max(x, 0), 1)
        let top = min(max(y, 0), 1)
        let right = min(max(x + max(width, 0), left), 1)
        let bottom = min(max(y + max(height, 0), top), 1)
        return PadNormalizedRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    public func contains(_ point: PadNormalizedPoint) -> Bool {
        point.x >= x && point.x <= x + width && point.y >= y && point.y <= y + height
    }
}

/// Metadata for an active macOS display available for capture.
public struct PadCaptureDisplay: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UInt32
    public let name: String
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let isPrimary: Bool

    public init(id: UInt32, name: String, pixelWidth: Int, pixelHeight: Int, isPrimary: Bool) {
        self.id = id
        self.name = name
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.isPrimary = isPrimary
    }
}

/// On-screen window rectangle normalized to the captured display for 1-tap snapping.
public struct PadCaptureWindow: Codable, Equatable, Hashable, Sendable {
    public let title: String
    public let frame: PadNormalizedRect

    public init(title: String, frame: PadNormalizedRect) {
        self.title = title
        self.frame = frame
    }
}

/// Supported vector annotation stroke colors rendered losslessly on the Mac host.
public enum PadCaptureStrokeColor: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
    case red
    case yellow
    case blue
    case white
}

/// Freehand vector stroke normalized to the full captured display frame.
public struct PadCaptureAnnotation: Codable, Equatable, Hashable, Sendable {
    public let points: [PadNormalizedPoint]
    public let color: PadCaptureStrokeColor
    public let lineWidthFraction: Double

    public init(
        points: [PadNormalizedPoint],
        color: PadCaptureStrokeColor = .red,
        lineWidthFraction: Double = 0.006
    ) {
        self.points = points
        self.color = color
        self.lineWidthFraction = lineWidthFraction
    }
}

/// Output action executed on the Mac host when committing a frozen capture.
public enum PadCaptureAction: String, Codable, Equatable, Hashable, Sendable {
    case copyToClipboard
    case pasteToFrontmostApp
    case ocrCopy
    case ocrPaste
    case exportToClient
}

/// Structured failure reason returned when remote screen capture cannot proceed.
public enum PadCaptureFailureReason: String, Codable, Equatable, Hashable, Sendable {
    case permissionDenied
    case noDisplay
    case captureFailed
    case sessionExpired
    case invalidRegion
}
