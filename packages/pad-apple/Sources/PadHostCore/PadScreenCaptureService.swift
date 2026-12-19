#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import PadProtocol
@preconcurrency import ScreenCaptureKit
import UniformTypeIdentifiers
@preconcurrency import Vision

/// Captured full-resolution display frame alongside metadata and normalized window rectangles.
public struct PadCapturedScreen: @unchecked Sendable {
    public let displayID: UInt32
    public let displays: [PadCaptureDisplay]
    public let fullImage: CGImage
    public let windows: [PadCaptureWindow]

    public init(
        displayID: UInt32,
        displays: [PadCaptureDisplay],
        fullImage: CGImage,
        windows: [PadCaptureWindow]
    ) {
        self.displayID = displayID
        self.displays = displays
        self.fullImage = fullImage
        self.windows = windows
    }
}

public enum PadScreenCaptureProviderError: Error, Equatable, Sendable {
    case permissionDenied
    case noDisplay
    case captureFailed(String)

    public var reason: PadCaptureFailureReason {
        switch self {
        case .permissionDenied: .permissionDenied
        case .noDisplay: .noDisplay
        case .captureFailed: .captureFailed
        }
    }

    public var userMessage: String {
        switch self {
        case .permissionDenied:
            "Mac 未授予屏幕录制权限"
        case .noDisplay:
            "未检测到可截取的显示器"
        case let .captureFailed(detail):
            detail.isEmpty ? "截屏失败，请重试" : detail
        }
    }
}

/// Testable abstraction over macOS ScreenCaptureKit and Vision OCR.
public protocol PadScreenCaptureProviding: Sendable {
    var hasScreenCapturePermission: Bool { get }
    @discardableResult func requestScreenCapturePermission() -> Bool
    func captureScreen(preferredDisplayID: UInt32?) async throws -> PadCapturedScreen
    func recognizeText(in image: CGImage) async throws -> String
}

/// Live macOS provider backed by `ScreenCaptureKit` (single-frame capture) and `Vision` (offline OCR).
public struct MacScreenCaptureProvider: PadScreenCaptureProviding {
    public init() {}

    public var hasScreenCapturePermission: Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    public func requestScreenCapturePermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    public func captureScreen(preferredDisplayID: UInt32?) async throws -> PadCapturedScreen {
        // Never call SCShareableContent before preflight succeeds so we never trigger unsolicited prompts.
        guard hasScreenCapturePermission else {
            throw PadScreenCaptureProviderError.permissionDenied
        }

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw PadScreenCaptureProviderError.captureFailed("获取屏幕内容失败：\(error.localizedDescription)")
        }

        guard !content.displays.isEmpty else {
            throw PadScreenCaptureProviderError.noDisplay
        }

        let screenNames = await MainActor.run { Self.displayNamesByID() }
        let mainDisplayID = CGMainDisplayID()

        let metadata: [PadCaptureDisplay] = content.displays.map { display in
            let id = display.displayID
            let mode = CGDisplayCopyDisplayMode(id)
            let pixelW = mode?.pixelWidth ?? display.width
            let pixelH = mode?.pixelHeight ?? display.height
            let name = screenNames[id] ?? (id == mainDisplayID ? "主显示器" : "显示器 \(id)")
            return PadCaptureDisplay(
                id: id,
                name: name,
                pixelWidth: max(1, pixelW),
                pixelHeight: max(1, pixelH),
                isPrimary: id == mainDisplayID
            )
        }.sorted { lhs, rhs in
            if lhs.isPrimary != rhs.isPrimary { return lhs.isPrimary }
            return lhs.id < rhs.id
        }

        let cursor = CGEvent(source: nil)?.location
        let targetDisplay: SCDisplay = {
            if let preferredDisplayID,
               let match = content.displays.first(where: { $0.displayID == preferredDisplayID }) {
                return match
            }
            if let cursor,
               let underCursor = content.displays.first(where: { CGDisplayBounds($0.displayID).contains(cursor) }) {
                return underCursor
            }
            if let primary = content.displays.first(where: { $0.displayID == mainDisplayID }) {
                return primary
            }
            return content.displays[0]
        }()

        let targetID = targetDisplay.displayID
        let targetBounds = CGDisplayBounds(targetID)
        let ownBundleID = Bundle.main.bundleIdentifier
        let windows = Self.normalizedWindows(
            displayBounds: targetBounds,
            excludedBundleID: ownBundleID
        )

        let mode = CGDisplayCopyDisplayMode(targetID)
        let pixelWidth = max(1, mode?.pixelWidth ?? targetDisplay.width)
        let pixelHeight = max(1, mode?.pixelHeight ?? targetDisplay.height)

        let filter = SCContentFilter(display: targetDisplay, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.width = pixelWidth
        config.height = pixelHeight
        config.showsCursor = false
        config.capturesAudio = false

        let image: CGImage
        do {
            image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {
            throw PadScreenCaptureProviderError.captureFailed("截取屏幕画面失败：\(error.localizedDescription)")
        }

        return PadCapturedScreen(
            displayID: targetID,
            displays: metadata,
            fullImage: image,
            windows: windows
        )
    }

    public func recognizeText(in image: CGImage) async throws -> String {
        final class Box: @unchecked Sendable {
            let image: CGImage
            init(_ image: CGImage) { self.image = image }
        }
        let box = Box(image)
        return try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
            let handler = VNImageRequestHandler(cgImage: box.image, options: [:])
            try handler.perform([request])
            let lines = (request.results ?? []).compactMap { observation in
                observation.topCandidates(1).first?.string
            }.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            return lines.joined(separator: "\n")
        }.value
    }

    @MainActor
    private static func displayNamesByID() -> [UInt32: String] {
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

    /// Reads front-to-back on-screen windows via `CGWindowListCopyWindowInfo` and normalizes them to
    /// top-left `[0, 1]` coordinates relative to `displayBounds`.
    static func normalizedWindows(displayBounds: CGRect, excludedBundleID: String?) -> [PadCaptureWindow] {
        guard !displayBounds.isEmpty,
              let rawList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else {
            return []
        }

        let excludedPID: pid_t? = excludedBundleID.flatMap { id in
            NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.processIdentifier
        }

        var result: [PadCaptureWindow] = []
        var seenRects = Set<String>()

        for info in rawList {
            if result.count >= PadServiceConstants.maxCaptureWindows { break }
            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
            guard layer == 0 else { continue }

            let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
            guard alpha > 0.05 else { continue }

            if let excludedPID,
               let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
               ownerPID == excludedPID {
                continue
            }

            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let windowBounds = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }

            let clipped = windowBounds.intersection(displayBounds)
            guard !clipped.isNull, clipped.width >= 60, clipped.height >= 40 else { continue }

            let norm = PadNormalizedRect(
                x: Double((clipped.minX - displayBounds.minX) / displayBounds.width),
                y: Double((clipped.minY - displayBounds.minY) / displayBounds.height),
                width: Double(clipped.width / displayBounds.width),
                height: Double(clipped.height / displayBounds.height)
            ).clamped()

            guard norm.isValid else { continue }

            let key = "\(Int((norm.x * 200).rounded())):\(Int((norm.y * 200).rounded())):\(Int((norm.width * 200).rounded())):\(Int((norm.height * 200).rounded()))"
            guard seenRects.insert(key).inserted else { continue }

            let owner = (info[kCGWindowOwnerName as String] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let windowName = (info[kCGWindowName as String] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let title: String
            if !owner.isEmpty && !windowName.isEmpty && windowName != owner {
                title = "\(owner) · \(windowName)"
            } else if !owner.isEmpty {
                title = owner
            } else {
                title = windowName.isEmpty ? "窗口" : windowName
            }

            result.append(PadCaptureWindow(title: String(title.prefix(64)), frame: norm))
        }

        return result
    }
}

/// Pure image processing utilities for preview encoding, lossless cropping, vector annotation rendering, and export.
public enum PadScreenCaptureProcessor {
    /// Encodes a bounded JPEG preview suitable for a single length-prefixed JSON wire frame.
    public static func encodePreviewJPEG(
        from image: CGImage,
        maxBytes: Int = PadServiceConstants.maxCapturePreviewBytes
    ) -> Data? {
        for maxSide in [1920, 1440, 1280, 960] {
            let scaled = resizedImage(image, maxPixelSide: maxSide) ?? image
            for quality in [0.78, 0.65, 0.52] {
                if let data = encode(scaled, type: .jpeg, options: [kCGImageDestinationLossyCompressionQuality: quality]),
                   data.count <= maxBytes {
                    return data
                }
            }
        }
        return nil
    }

    /// Crops `image` using top-left normalized `cropRect` and optionally renders full-display-normalized vector strokes.
    public static func cropAndRender(
        image: CGImage,
        cropRect: PadNormalizedRect,
        annotations: [PadCaptureAnnotation]
    ) -> CGImage? {
        guard cropRect.isValid else { return nil }
        let clamped = cropRect.clamped()
        let imgW = image.width
        let imgH = image.height
        guard imgW > 0, imgH > 0 else { return nil }

        let px = max(0, min(imgW - 1, Int((clamped.x * Double(imgW)).rounded(.down))))
        let py = max(0, min(imgH - 1, Int((clamped.y * Double(imgH)).rounded(.down))))
        let right = max(px + 1, min(imgW, Int(((clamped.x + clamped.width) * Double(imgW)).rounded(.up))))
        let bottom = max(py + 1, min(imgH, Int(((clamped.y + clamped.height) * Double(imgH)).rounded(.up))))
        let pw = right - px
        let ph = bottom - py

        guard let cropped = image.cropping(to: CGRect(x: px, y: py, width: pw, height: ph)) else {
            return nil
        }

        let boundedAnnotations = Array(annotations.prefix(PadServiceConstants.maxCaptureAnnotations))
            .filter { $0.points.count >= 2 }
        guard !boundedAnnotations.isEmpty else {
            return cropped
        }

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: pw,
            height: ph,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return cropped
        }

        // Draw cropped image in native CGContext bottom-left orientation.
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: pw, height: ph))

        // Flip CTM to top-left pixel coordinates so full-display normalized strokes align identically with cropping.
        context.saveGState()
        context.translateBy(x: 0, y: CGFloat(ph))
        context.scaleBy(x: 1, y: -1)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        let minDim = Double(min(imgW, imgH))
        for annotation in boundedAnnotations {
            let pts = annotation.points.prefix(PadServiceConstants.maxCapturePointsPerStroke).map { raw in
                let p = raw.clamped()
                return CGPoint(
                    x: p.x * Double(imgW) - Double(px),
                    y: p.y * Double(imgH) - Double(py)
                )
            }
            guard pts.count >= 2 else { continue }

            let rawWidth = annotation.lineWidthFraction.isFinite ? annotation.lineWidthFraction : 0.006
            let lineWidth = CGFloat(min(max(rawWidth, 0.001), 0.03) * minDim)

            // Subtle dark halo keeps bright strokes legible over white UI backgrounds.
            context.beginPath()
            addSmoothPath(points: pts, to: context)
            context.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.45))
            context.setLineWidth(lineWidth + max(2, lineWidth * 0.36))
            context.strokePath()

            context.beginPath()
            addSmoothPath(points: pts, to: context)
            context.setStrokeColor(strokeCGColor(for: annotation.color, colorSpace: colorSpace))
            context.setLineWidth(lineWidth)
            context.strokePath()
        }

        context.restoreGState()
        return context.makeImage() ?? cropped
    }

    /// Encodes a lossless PNG suitable for the Mac clipboard and paste operations.
    public static func encodePNG(from image: CGImage) -> Data? {
        encode(image, type: .png, options: [:])
    }

    /// Encodes a cropped image bounded for returning back to the iOS share/save sheet.
    public static func encodeExportForClient(
        from image: CGImage,
        maxBytes: Int = PadServiceConstants.maxCaptureExportBytes
    ) -> Data? {
        if let png = encode(image, type: .png, options: [:]), png.count <= maxBytes {
            return png
        }
        for maxSide in [2560, 1920, 1440, 1280] {
            let scaled = resizedImage(image, maxPixelSide: maxSide) ?? image
            for quality in [0.88, 0.75, 0.62] {
                if let jpeg = encode(scaled, type: .jpeg, options: [kCGImageDestinationLossyCompressionQuality: quality]),
                   jpeg.count <= maxBytes {
                    return jpeg
                }
            }
        }
        return nil
    }

    private static func addSmoothPath(points: [CGPoint], to context: CGContext) {
        context.move(to: points[0])
        if points.count == 2 {
            context.addLine(to: points[1])
            return
        }
        for idx in 1..<(points.count - 1) {
            let current = points[idx]
            let next = points[idx + 1]
            let midpoint = CGPoint(x: (current.x + next.x) * 0.5, y: (current.y + next.y) * 0.5)
            context.addQuadCurve(to: midpoint, control: current)
        }
        if let last = points.last {
            context.addLine(to: last)
        }
    }

    private static func strokeCGColor(for color: PadCaptureStrokeColor, colorSpace: CGColorSpace) -> CGColor {
        let components: [CGFloat] = switch color {
        case .red: [1.0, 0.231, 0.188, 1.0]
        case .yellow: [1.0, 0.839, 0.039, 1.0]
        case .blue: [0.039, 0.518, 1.0, 1.0]
        case .white: [1.0, 1.0, 1.0, 1.0]
        }
        return CGColor(colorSpace: colorSpace, components: components) ?? CGColor(red: 1, green: 0, blue: 0, alpha: 1)
    }

    private static func resizedImage(_ image: CGImage, maxPixelSide: Int) -> CGImage? {
        let w = image.width
        let h = image.height
        let longest = max(w, h)
        guard longest > maxPixelSide, maxPixelSide > 0 else { return image }
        let scale = Double(maxPixelSide) / Double(longest)
        let newW = max(1, Int((Double(w) * scale).rounded()))
        let newH = max(1, Int((Double(h) * scale).rounded()))
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: newW,
            height: newH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: newW, height: newH))
        return context.makeImage()
    }

    private static func encode(_ image: CGImage, type: UTType, options: [CFString: Any]) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
#endif
