import AppKit
import PadHostCore

/// Visual mode for YunPad's monochrome template menu bar icon.
enum MenuBarIconMode: Hashable {
    case idle
    case connected
    case pending
    case liveView(hasPending: Bool)
    case focusNav(hasPending: Bool)
    case error

    var accessibilityLabel: String {
        switch self {
        case .idle:
            "云板 · 等待连接"
        case .connected:
            "云板 · 已连接"
        case .pending:
            "云板 · 有待确认的请求"
        case .liveView(let hasPending):
            hasPending ? "云板 · 随身看屏中，有待确认请求" : "云板 · 正在随身看屏"
        case .focusNav(let hasPending):
            hasPending ? "云板 · 焦点导航中，有待确认请求" : "云板 · 正在焦点导航"
        case .error:
            "云板 · 服务异常"
        }
    }

    @MainActor
    static func resolve(for server: PadLANServer) -> MenuBarIconMode {
        let hasPending = server.pendingDevice != nil || (server.bluetoothReminder.map { !$0.approved } ?? false)
        // Prioritize active established-session sub-modes over listener restart errors.
        if server.isLiveViewActive {
            return .liveView(hasPending: hasPending)
        }
        if server.isFocusNavActive {
            return .focusNav(hasPending: hasPending)
        }
        if hasPending {
            return .pending
        }
        if !server.isRunning, server.lastError != nil {
            return .error
        }
        if server.connectedDeviceName != nil {
            return .connected
        }
        return .idle
    }
}

/// Generates and caches crisp 20×18 pt template NSImages matching YunPad's trackpad + VoiceWave brand mark.
@MainActor
enum MenuBarStatusIcon {
    private static var cache: [MenuBarIconMode: NSImage] = [:]

    static func image(for mode: MenuBarIconMode) -> NSImage {
        if let cached = cache[mode] {
            return cached
        }
        let image = MenuBarIconRenderer.makeImage(for: mode)
        cache[mode] = image
        return image
    }
}

/// Stateless nonisolated renderer so AppKit's drawing handler never asserts MainActor isolation off-main.
private enum MenuBarIconRenderer {
    static func makeImage(for mode: MenuBarIconMode) -> NSImage {
        let size = NSSize(width: 20, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            draw(mode: mode, in: rect)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = mode.accessibilityLabel
        return image
    }

    private static func draw(mode: MenuBarIconMode, in rect: NSRect) {
        let hasBadge: Bool
        switch mode {
        case .pending, .liveView(hasPending: true), .focusNav(hasPending: true):
            hasBadge = true
        default:
            hasBadge = false
        }

        // Core rounded trackpad silhouette slightly inset to leave breathing room for top-right badges.
        let padRect = NSRect(x: 1.5, y: 2.5, width: 15.5, height: 12.2)
        let padPath = NSBezierPath(roundedRect: padRect, xRadius: 3.6, yRadius: 3.6)

        let drawSolidPad: Bool
        switch mode {
        case .connected, .liveView, .focusNav:
            drawSolidPad = true
        case .idle, .pending, .error:
            drawSolidPad = false
        }

        if hasBadge {
            NSGraphicsContext.saveGraphicsState()
            let clip = NSBezierPath(rect: rect)
            clip.append(NSBezierPath(ovalIn: NSRect(x: 13.0, y: 11.0, width: 6.2, height: 6.2)).reversed)
            clip.addClip()
            drawCoreSymbol(mode: mode, padRect: padRect, padPath: padPath, solid: drawSolidPad)
            NSGraphicsContext.restoreGraphicsState()
            drawBadgeDot(center: NSPoint(x: 16.1, y: 14.1), radius: 2.3)
        } else if mode == .error {
            NSGraphicsContext.saveGraphicsState()
            let clip = NSBezierPath(rect: rect)
            clip.append(NSBezierPath(ovalIn: NSRect(x: 12.4, y: 10.6, width: 7.0, height: 7.0)).reversed)
            clip.addClip()
            drawCoreSymbol(mode: mode, padRect: padRect, padPath: padPath, solid: false)
            NSGraphicsContext.restoreGraphicsState()
            drawErrorExclamation(in: NSRect(x: 13.2, y: 11.4, width: 5.4, height: 5.4))
        } else {
            drawCoreSymbol(mode: mode, padRect: padRect, padPath: padPath, solid: drawSolidPad)
        }
    }

    private static func drawCoreSymbol(
        mode: MenuBarIconMode,
        padRect: NSRect,
        padPath: NSBezierPath,
        solid: Bool
    ) {
        NSColor.black.set()
        if solid {
            padPath.fill()
        } else {
            padPath.lineWidth = 1.35
            padPath.stroke()
        }

        NSGraphicsContext.saveGraphicsState()
        if solid {
            NSGraphicsContext.current?.compositingOperation = .clear
            NSColor.clear.set()
        } else {
            NSColor.black.set()
        }

        switch mode {
        case .liveView:
            drawEyeGlyph(in: padRect.insetBy(dx: 2.6, dy: 2.8))
        case .focusNav:
            drawViewfinderGlyph(in: padRect.insetBy(dx: 3.1, dy: 2.4))
        case .idle, .connected, .pending, .error:
            drawVoiceWave(in: padRect)
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Draws the 5 symmetrical rounded vertical bars inspired by assets/brand/AppIcon.icon/Assets/VoiceWave.svg.
    private static func drawVoiceWave(in padRect: NSRect) {
        let heights: [CGFloat] = [2.4, 4.8, 7.0, 4.8, 2.4]
        let barWidth: CGFloat = 1.25
        let spacing: CGFloat = 1.0
        let totalWidth = CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * spacing
        let startX = padRect.midX - totalWidth / 2
        let centerY = padRect.midY

        for (index, height) in heights.enumerated() {
            let x = startX + CGFloat(index) * (barWidth + spacing)
            let rect = NSRect(x: x, y: centerY - height / 2, width: barWidth, height: height)
            NSBezierPath(roundedRect: rect, xRadius: barWidth / 2, yRadius: barWidth / 2).fill()
        }
    }

    private static func drawEyeGlyph(in rect: NSRect) {
        let midY = rect.midY
        let path = NSBezierPath()
        path.move(to: NSPoint(x: rect.minX, y: midY))
        path.curve(
            to: NSPoint(x: rect.maxX, y: midY),
            controlPoint1: NSPoint(x: rect.minX + rect.width * 0.28, y: rect.maxY + 0.8),
            controlPoint2: NSPoint(x: rect.maxX - rect.width * 0.28, y: rect.maxY + 0.8)
        )
        path.curve(
            to: NSPoint(x: rect.minX, y: midY),
            controlPoint1: NSPoint(x: rect.maxX - rect.width * 0.28, y: rect.minY - 0.8),
            controlPoint2: NSPoint(x: rect.minX + rect.width * 0.28, y: rect.minY - 0.8)
        )
        path.lineWidth = 1.2
        path.stroke()

        NSBezierPath(ovalIn: NSRect(x: rect.midX - 1.5, y: midY - 1.5, width: 3.0, height: 3.0)).fill()
    }

    private static func drawViewfinderGlyph(in rect: NSRect) {
        let corner: CGFloat = 2.4
        let path = NSBezierPath()
        path.move(to: NSPoint(x: rect.minX, y: rect.maxY - corner))
        path.line(to: NSPoint(x: rect.minX, y: rect.maxY))
        path.line(to: NSPoint(x: rect.minX + corner, y: rect.maxY))
        path.move(to: NSPoint(x: rect.maxX - corner, y: rect.maxY))
        path.line(to: NSPoint(x: rect.maxX, y: rect.maxY))
        path.line(to: NSPoint(x: rect.maxX, y: rect.maxY - corner))
        path.move(to: NSPoint(x: rect.minX, y: rect.minY + corner))
        path.line(to: NSPoint(x: rect.minX, y: rect.minY))
        path.line(to: NSPoint(x: rect.minX + corner, y: rect.minY))
        path.move(to: NSPoint(x: rect.maxX - corner, y: rect.minY))
        path.line(to: NSPoint(x: rect.maxX, y: rect.minY))
        path.line(to: NSPoint(x: rect.maxX, y: rect.minY + corner))
        path.lineWidth = 1.25
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.stroke()

        NSBezierPath(ovalIn: NSRect(x: rect.midX - 1.0, y: rect.midY - 1.0, width: 2.0, height: 2.0)).fill()
    }

    private static func drawBadgeDot(center: NSPoint, radius: CGFloat) {
        NSColor.black.setFill()
        NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)).fill()
    }

    private static func drawErrorExclamation(in rect: NSRect) {
        NSColor.black.setFill()
        NSBezierPath(roundedRect: NSRect(x: rect.midX - 0.65, y: rect.minY + 1.8, width: 1.3, height: 3.3), xRadius: 0.65, yRadius: 0.65).fill()
        NSBezierPath(ovalIn: NSRect(x: rect.midX - 0.7, y: rect.minY, width: 1.4, height: 1.4)).fill()
    }
}
