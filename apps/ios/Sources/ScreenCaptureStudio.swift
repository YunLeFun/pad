import PadClientCore
import PadProtocol
import SwiftUI
import UIKit

/// Unified remote region screenshot experience:
/// - Primary path (Option 4): Frozen single-frame studio on iPhone with 1-tap window snap,
///   pinch-to-zoom crop, freehand red-circle vector annotation, lossless Mac crop + auto-paste / clipboard / offline Vision OCR / Share Sheet.
/// - Automatic fallback (Option 1): Two-tap anchor driving native macOS `⌘⌃⇧4` when Screen Recording permission is missing or host is legacy.
struct ScreenCaptureStudio: View {
    let client: PadLANClient
    let showAirMouse: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    private enum Mode {
        case loading
        case permissionGuide(promptSent: Bool)
        case studio(PadCaptureFramePayload, UIImage)
        case fallback(banner: String, canRequestUpgrade: Bool)
        case error(String)
    }

    private enum Tool: Equatable {
        case crop
        case annotate
    }

    private struct ShareItem: Identifiable {
        let id = UUID()
        let image: UIImage
    }

    private struct OCRSheetItem: Identifiable {
        let id = UUID()
        let text: String
    }

    @AppStorage("yunpad.captureSkipPermissionPrompt") private var skipPermissionPrompt = false
    @State private var mode: Mode = .loading
    @State private var sessionID: UUID?
    @State private var selectedDisplayID: UInt32?
    @State private var activeCaptureID: String?
    @State private var targetBundleID: String?
    @State private var targetAppName: String?

    @State private var cropRect = PadNormalizedRect(x: 0.12, y: 0.12, width: 0.76, height: 0.76)
    @State private var tool: Tool = .crop
    @State private var annotations: [PadCaptureAnnotation] = []
    @State private var activeStroke: [PadNormalizedPoint] = []
    @State private var strokeColor: PadCaptureStrokeColor = .red

    @State private var zoomScale: CGFloat = 1.0
    @State private var baseZoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var basePanOffset: CGSize = .zero

    @State private var isDraggingCrop = false
    @State private var activeHandle: PadCaptureCropHandle?
    @State private var dragStartCrop: PadNormalizedRect?
    @State private var dragStartNorm: PadNormalizedPoint?
    @State private var isMovingCrop = false
    @State private var isDrawingNewCrop = false
    @State private var lastSnapState = false

    @State private var isCommitting = false
    @State private var toastMessage: String?
    @State private var toastIsError = false
    @State private var shareItem: ShareItem?
    @State private var ocrItem: OCRSheetItem?
    @State private var windowIndex = 0
    @State private var didCaptureInitialFrame = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            content
            if let toastMessage {
                VStack {
                    Spacer()
                    Label(toastMessage, systemImage: toastIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(
                            (toastIsError ? Color.orange : Color.green).opacity(0.92),
                            in: Capsule()
                        )
                        .padding(.bottom, 128)
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                }
                .allowsHitTesting(false)
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .sheet(item: $shareItem) { item in
            ActivityShareSheet(items: [item.image])
        }
        .sheet(item: $ocrItem) { item in
            OCRResultSheet(
                text: item.text,
                targetAppName: targetAppName ?? "Mac",
                onPasteToMac: {
                    ocrItem = nil
                    commit(.ocrPaste)
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .onAppear {
            guard !didCaptureInitialFrame else { return }
            didCaptureInitialFrame = true
            sessionID = client.activeSessionID
            targetBundleID = client.hostFrontmostBundleID
            targetAppName = client.hostFrontmostApp
            beginCapture(requestPermissionPrompt: false)
        }
        .onChange(of: client.activeSessionID) { _, newID in
            if newID != sessionID || !client.isConnected {
                dismissStudio()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active, case .fallback = mode {
                // Fallback view handles its own cleanup when backgrounded.
            }
        }
        .onDisappear {
            cancelActiveCaptureIfNeeded()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch mode {
        case .loading:
            VStack(spacing: 0) {
                topBar(displays: [], currentDisplayID: nil, showRetake: false)
                Spacer()
                VStack(spacing: 14) {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                    Text("正在抓取 Mac 屏幕快照…")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.85))
                }
                Spacer()
            }

        case let .permissionGuide(promptSent):
            permissionGuideView(promptSent: promptSent)

        case let .studio(frame, image):
            VStack(spacing: 0) {
                topBar(
                    displays: frame.displays,
                    currentDisplayID: frame.displayID,
                    showRetake: true
                )
                captureCanvas(frame: frame, image: image)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                bottomToolbar(frame: frame)
            }

        case let .fallback(banner, canRequestUpgrade):
            VStack(spacing: 0) {
                topBar(displays: [], currentDisplayID: nil, showRetake: false)
                if let session = sessionID {
                    FallbackCaptureView(
                        client: client,
                        showAirMouse: showAirMouse,
                        sessionID: session,
                        bannerMessage: banner,
                        canRequestUpgrade: canRequestUpgrade,
                        onRequestPermission: {
                            requestPermissionUpgrade()
                        },
                        onRetryStudio: {
                            beginCapture(requestPermissionPrompt: false)
                        },
                        onDismiss: {
                            dismissStudio()
                        }
                    )
                }
            }

        case let .error(message):
            VStack(spacing: 0) {
                topBar(displays: [], currentDisplayID: nil, showRetake: true)
                Spacer()
                VStack(spacing: 16) {
                    Image(systemName: "rectangle.dashed.badge.record")
                        .font(.system(size: 44))
                        .foregroundStyle(.orange)
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.9))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    HStack(spacing: 12) {
                        Button("重试") {
                            beginCapture(requestPermissionPrompt: false)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.cyan)
                        Button("使用两点框选") {
                            mode = .fallback(banner: "已切换为两点框选模式", canRequestUpgrade: false)
                        }
                        .buttonStyle(.bordered)
                        .tint(.white)
                    }
                }
                Spacer()
            }
        }
    }

    private func permissionGuideView(promptSent: Bool) -> some View {
        VStack(spacing: 0) {
            topBar(displays: [], currentDisplayID: nil, showRetake: false)
            Spacer()
            VStack(spacing: 20) {
                ZStack {
                    Circle()
                        .fill(Color.cyan.opacity(0.14))
                        .frame(width: 80, height: 80)
                    Image(systemName: promptSent ? "checkmark.shield" : "camera.viewfinder")
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(.cyan)
                }

                VStack(spacing: 8) {
                    Text("开启 Mac 屏幕录制权限")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                    Text("授权后可在手机上直接定格画面、点窗套框、放大精裁与红圈标注。画面仅在本地局域网内存传输，退出即毁。")
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                }

                if promptSent {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "macwindow.badge.plus")
                            .foregroundStyle(.cyan)
                        Text("已在 Mac 打开授权引导。开启「云板」开关（如提示需重启请重新打开云板）后，点下方重试。")
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.9))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(14)
                    .background(Color.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                VStack(spacing: 12) {
                    if promptSent {
                        Button {
                            beginCapture(requestPermissionPrompt: false)
                        } label: {
                            Label("我已授权，立即截屏", systemImage: "camera.viewfinder")
                                .font(.headline)
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(Color.cyan, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .accessibilityIdentifier("yunpad.capture.permission.retry")

                        Button("再次打开 Mac 设置") {
                            requestPermissionUpgrade()
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.cyan)
                        .frame(minHeight: 36)
                        .accessibilityIdentifier("yunpad.capture.permission.reopen")
                    } else {
                        Button {
                            requestPermissionUpgrade()
                        } label: {
                            Label("在 Mac 上打开授权引导", systemImage: "arrow.up.forward.app")
                                .font(.headline)
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(Color.cyan, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .accessibilityIdentifier("yunpad.capture.permission.open")
                    }

                    Button {
                        mode = .fallback(
                            banner: "已使用两点框选（未开启屏幕录制）",
                            canRequestUpgrade: true
                        )
                    } label: {
                        Text("先用两点框选（无需此权限）")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .accessibilityIdentifier("yunpad.capture.permission.fallback")

                    Button {
                        skipPermissionPrompt = true
                        mode = .fallback(
                            banner: "已使用两点框选（未开启屏幕录制）",
                            canRequestUpgrade: true
                        )
                    } label: {
                        Text("以后未授权直接用两点框选")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.55))
                            .frame(minHeight: 36)
                    }
                    .accessibilityIdentifier("yunpad.capture.permission.skipAlways")
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 28)
            Spacer()
        }
    }

    private func topBar(
        displays: [PadCaptureDisplay],
        currentDisplayID: UInt32?,
        showRetake: Bool
    ) -> some View {
        HStack {
            Button {
                dismissStudio()
            } label: {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(.white.opacity(0.14), in: Circle())
            }
            .accessibilityLabel("关闭截屏")
            .accessibilityIdentifier("yunpad.capture.close")

            Spacer()

            if displays.count > 1 {
                Menu {
                    ForEach(displays) { display in
                        Button {
                            selectedDisplayID = display.id
                            beginCapture(requestPermissionPrompt: false)
                        } label: {
                            HStack {
                                Text("\(display.name) (\(display.pixelWidth)×\(display.pixelHeight))")
                                if display.id == currentDisplayID {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "display")
                        Text(displays.first(where: { $0.id == currentDisplayID })?.name ?? "切换屏幕")
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption2.bold())
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .background(.white.opacity(0.14), in: Capsule())
                }
                .accessibilityIdentifier("yunpad.capture.displayPicker")
            } else if let app = targetAppName, !app.isEmpty {
                Label("目标：\(app)", systemImage: "macwindow")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(.white.opacity(0.12), in: Capsule())
            }

            Spacer()

            if showRetake {
                Button {
                    HapticEngine.shared.play(.caretTick)
                    beginCapture(requestPermissionPrompt: false)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(.white.opacity(0.14), in: Circle())
                }
                .disabled(isCommitting)
                .accessibilityLabel("重新截取屏幕")
                .accessibilityIdentifier("yunpad.capture.retake")
            } else {
                Color.clear.frame(width: 40, height: 40)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func captureCanvas(frame: PadCaptureFramePayload, image: UIImage) -> some View {
        GeometryReader { proxy in
            let container = proxy.size
            let fitted = aspectFitRect(imageSize: image.size, in: container)
            let scaledCrop = CGRect(
                x: fitted.minX + cropRect.x * fitted.width,
                y: fitted.minY + cropRect.y * fitted.height,
                width: cropRect.width * fitted.width,
                height: cropRect.height * fitted.height
            )
            let cropPixelW = max(1, Int((cropRect.width * Double(frame.pixelWidth)).rounded()))
            let cropPixelH = max(1, Int((cropRect.height * Double(frame.pixelHeight)).rounded()))

            ZStack {
                Color.black

                ZStack {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: fitted.width, height: fitted.height)
                        .position(x: fitted.midX, y: fitted.midY)

                    // Dimmed mask outside the selected crop region.
                    CropDimMask(cropRect: scaledCrop, bounds: CGRect(origin: .zero, size: container))
                        .fill(Color.black.opacity(0.56), style: FillStyle(eoFill: true))
                        .allowsHitTesting(false)

                    // Crisp Retina crop border & optional thirds grid while adjusting.
                    Rectangle()
                        .stroke(Color.white, lineWidth: 1.5 / zoomScale)
                        .frame(width: scaledCrop.width, height: scaledCrop.height)
                        .position(x: scaledCrop.midX, y: scaledCrop.midY)
                        .allowsHitTesting(false)

                    if isDraggingCrop {
                        CropThirdsGrid()
                            .stroke(Color.white.opacity(0.45), lineWidth: 0.75 / zoomScale)
                            .frame(width: scaledCrop.width, height: scaledCrop.height)
                            .position(x: scaledCrop.midX, y: scaledCrop.midY)
                            .allowsHitTesting(false)
                    }

                    // Corner brackets (Apple Photos aesthetic).
                    CropCornerBrackets(scale: 1.0 / zoomScale)
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 3.5 / zoomScale, lineCap: .round, lineJoin: .round))
                        .frame(width: scaledCrop.width, height: scaledCrop.height)
                        .position(x: scaledCrop.midX, y: scaledCrop.midY)
                        .allowsHitTesting(false)

                    // Vector annotations rendered in full-display normalized coordinates.
                    Canvas { context, _ in
                        for stroke in annotations {
                            drawStroke(stroke.points, color: stroke.color, lineWidthFraction: stroke.lineWidthFraction, in: fitted, context: &context)
                        }
                        if activeStroke.count >= 2 {
                            drawStroke(activeStroke, color: strokeColor, lineWidthFraction: 0.006, in: fitted, context: &context)
                        }
                    }
                    .allowsHitTesting(false)
                }
                .scaleEffect(zoomScale)
                .offset(panOffset)
                .contentShape(Rectangle())
                .gesture(canvasDragGesture(fitted: fitted, container: container, frame: frame))
                .simultaneousGesture(magnificationGesture(container: container))
                .simultaneousGesture(doubleTapZoomGesture(container: container))
                .simultaneousGesture(tapToSnapWindowGesture(fitted: fitted, container: container, frame: frame))

                // Floating live pixel size pill & subtle hint.
                VStack {
                    HStack(spacing: 8) {
                        Text("\(cropPixelW) × \(cropPixelH)")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.black.opacity(0.65), in: Capsule())

                        if zoomScale > 1.05 {
                            Button {
                                withAnimation(.snappy(duration: 0.24)) {
                                    zoomScale = 1.0
                                    baseZoomScale = 1.0
                                    panOffset = .zero
                                    basePanOffset = .zero
                                }
                            } label: {
                                Text("\(String(format: "%.1f", zoomScale))× 重置")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.cyan)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(.black.opacity(0.65), in: Capsule())
                            }
                        }
                    }
                    .padding(.top, 8)
                    Spacer()
                }
            }
        }
    }

    private func bottomToolbar(frame: PadCaptureFramePayload) -> some View {
        VStack(spacing: 10) {
            // Tool switcher + context controls row.
            HStack(spacing: 10) {
                HStack(spacing: 0) {
                    toolButton(title: "框选", systemImage: "crop", selected: tool == .crop) {
                        tool = .crop
                        HapticEngine.shared.play(.caretTick)
                    }
                    toolButton(title: "圈画", systemImage: "pencil.tip.crop.circle", selected: tool == .annotate) {
                        tool = .annotate
                        HapticEngine.shared.play(.caretTick)
                    }
                }
                .background(.white.opacity(0.12), in: Capsule())

                if tool == .annotate {
                    HStack(spacing: 8) {
                        ForEach(PadCaptureStrokeColor.allCases, id: \.self) { color in
                            Button {
                                strokeColor = color
                                HapticEngine.shared.play(.caretTick)
                            } label: {
                                Circle()
                                    .fill(swiftUIColor(for: color))
                                    .frame(width: 24, height: 24)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(.white, lineWidth: strokeColor == color ? 2.5 : 0)
                                    )
                                    .frame(width: 32, height: 32)
                            }
                            .accessibilityLabel(colorLabel(for: color))
                        }
                    }
                    Spacer()
                    Button {
                        if !annotations.isEmpty {
                            annotations.removeLast()
                            HapticEngine.shared.play(.caretTick)
                        }
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(.white.opacity(0.12), in: Circle())
                    }
                    .disabled(annotations.isEmpty)
                    .opacity(annotations.isEmpty ? 0.4 : 1)
                    .accessibilityLabel("撤销标注")

                    Button {
                        annotations.removeAll()
                        HapticEngine.shared.play(.caretTick)
                    } label: {
                        Image(systemName: "trash")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(.white.opacity(0.12), in: Circle())
                    }
                    .disabled(annotations.isEmpty)
                    .opacity(annotations.isEmpty ? 0.4 : 1)
                    .accessibilityLabel("清空标注")
                } else {
                    Spacer()
                    if !frame.windows.isEmpty {
                        Button {
                            cycleSnapWindow(frame.windows)
                        } label: {
                            Label("智能选窗", systemImage: "macwindow.on.rectangle")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .frame(height: 36)
                                .background(.white.opacity(0.12), in: Capsule())
                        }
                        .accessibilityIdentifier("yunpad.capture.snapWindow")
                    }
                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            cropRect = .full
                        }
                        HapticEngine.shared.play(.caretTick)
                    } label: {
                        Text("全屏")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(height: 36)
                            .background(.white.opacity(0.12), in: Capsule())
                    }
                }
            }

            // Action dock: primary auto-paste + copy + OCR + Share.
            HStack(spacing: 8) {
                Button {
                    commit(.pasteToFrontmostApp)
                } label: {
                    HStack(spacing: 6) {
                        if isCommitting {
                            ProgressView().tint(.black)
                        } else {
                            Image(systemName: "doc.on.clipboard.fill")
                        }
                        Text("粘贴到 \(targetAppName ?? "Mac")")
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .padding(.horizontal, 8)
                    .background(Color.cyan, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .disabled(isCommitting)
                .accessibilityIdentifier("yunpad.capture.paste")

                actionIconButton(title: "复制", systemImage: "doc.on.doc", id: "yunpad.capture.copy") {
                    commit(.copyToClipboard)
                }
                actionIconButton(title: "识别文字", systemImage: "text.viewfinder", id: "yunpad.capture.ocr") {
                    commit(.ocrCopy)
                }
                actionIconButton(title: "分享", systemImage: "square.and.arrow.up", id: "yunpad.capture.share") {
                    commit(.exportToClient)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 16)
        .background(.black.opacity(0.86))
    }

    private func toolButton(title: String, systemImage: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(selected ? .black : .white)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(selected ? Color.white : .clear, in: Capsule())
        }
    }

    private func actionIconButton(
        title: String,
        systemImage: String,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .semibold))
                Text(title)
                    .font(.caption2.weight(.medium))
            }
            .foregroundStyle(.white)
            .frame(width: 60, height: 50)
            .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .disabled(isCommitting)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
    }

    // MARK: - Gestures & Coordinate Mapping

    private func aspectFitRect(imageSize: CGSize, in container: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, container.width > 0, container.height > 0 else {
            return CGRect(origin: .zero, size: container)
        }
        let scale = min(container.width / imageSize.width, container.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(
            x: (container.width - w) * 0.5,
            y: (container.height - h) * 0.5,
            width: w,
            height: h
        )
    }

    private func viewPointToNormalized(_ point: CGPoint, fitted: CGRect, container: CGSize) -> PadNormalizedPoint {
        let cx = container.width * 0.5
        let cy = container.height * 0.5
        let unscaledX = (point.x - panOffset.width - cx) / zoomScale + cx
        let unscaledY = (point.y - panOffset.height - cy) / zoomScale + cy
        let nx = (unscaledX - fitted.minX) / max(1, fitted.width)
        let ny = (unscaledY - fitted.minY) / max(1, fitted.height)
        return PadNormalizedPoint(x: nx, y: ny).clamped()
    }

    private func hitTestHandle(at point: CGPoint, fitted: CGRect, container: CGSize) -> PadCaptureCropHandle? {
        let cx = container.width * 0.5
        let cy = container.height * 0.5
        func toView(_ normX: Double, _ normY: Double) -> CGPoint {
            let fx = fitted.minX + normX * fitted.width
            let fy = fitted.minY + normY * fitted.height
            return CGPoint(
                x: (fx - cx) * zoomScale + cx + panOffset.width,
                y: (fy - cy) * zoomScale + cy + panOffset.height
            )
        }

        let threshold: CGFloat = 28
        let corners: [(PadCaptureCropHandle, CGPoint)] = [
            (.topLeft, toView(cropRect.minX, cropRect.minY)),
            (.topRight, toView(cropRect.maxX, cropRect.minY)),
            (.bottomLeft, toView(cropRect.minX, cropRect.maxY)),
            (.bottomRight, toView(cropRect.maxX, cropRect.maxY)),
        ]
        for (handle, pos) in corners {
            if hypot(point.x - pos.x, point.y - pos.y) <= threshold {
                return handle
            }
        }

        let edges: [(PadCaptureCropHandle, CGPoint)] = [
            (.top, toView((cropRect.minX + cropRect.maxX) * 0.5, cropRect.minY)),
            (.bottom, toView((cropRect.minX + cropRect.maxX) * 0.5, cropRect.maxY)),
            (.left, toView(cropRect.minX, (cropRect.minY + cropRect.maxY) * 0.5)),
            (.right, toView(cropRect.maxX, (cropRect.minY + cropRect.maxY) * 0.5)),
        ]
        for (handle, pos) in edges {
            if hypot(point.x - pos.x, point.y - pos.y) <= threshold {
                return handle
            }
        }
        return nil
    }

    private func canvasDragGesture(
        fitted: CGRect,
        container: CGSize,
        frame: PadCaptureFramePayload
    ) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                guard !isCommitting else { return }
                let norm = viewPointToNormalized(value.location, fitted: fitted, container: container)

                if tool == .annotate {
                    if activeStroke.isEmpty {
                        let startNorm = viewPointToNormalized(value.startLocation, fitted: fitted, container: container)
                        activeStroke = [startNorm, norm]
                    } else if activeStroke.count < PadServiceConstants.maxCapturePointsPerStroke {
                        if let last = activeStroke.last,
                           hypot(norm.x - last.x, norm.y - last.y) >= 0.0025 {
                            activeStroke.append(norm)
                        }
                    }
                    return
                }

                // Crop mode: handle resize, move inside, or draw new rectangle outside.
                if !isDraggingCrop {
                    isDraggingCrop = true
                    dragStartCrop = cropRect
                    dragStartNorm = viewPointToNormalized(value.startLocation, fitted: fitted, container: container)
                    if let handle = hitTestHandle(at: value.startLocation, fitted: fitted, container: container) {
                        activeHandle = handle
                        isMovingCrop = false
                        isDrawingNewCrop = false
                    } else if let start = dragStartNorm, cropRect.contains(start) {
                        activeHandle = nil
                        isMovingCrop = true
                        isDrawingNewCrop = false
                    } else {
                        activeHandle = nil
                        isMovingCrop = false
                        isDrawingNewCrop = true
                    }
                }

                guard let startNorm = dragStartNorm, let startCrop = dragStartCrop else { return }

                if let handle = activeHandle {
                    let resized = PadCaptureGeometry.resizedRect(startCrop, handle: handle, to: norm)
                    let snapped = PadCaptureGeometry.snappedRect(resized, to: frame.windows)
                    cropRect = snapped.rect
                    if snapped.didSnap && !lastSnapState {
                        HapticEngine.shared.play(.caretTick)
                    }
                    lastSnapState = snapped.didSnap
                } else if isMovingCrop {
                    let moved = PadCaptureGeometry.movedRect(
                        startCrop,
                        dx: norm.x - startNorm.x,
                        dy: norm.y - startNorm.y
                    )
                    cropRect = moved
                } else if isDrawingNewCrop {
                    let drawn = PadCaptureGeometry.rectFromTwoPoints(startNorm, norm)
                    cropRect = drawn
                }
            }
            .onEnded { _ in
                if tool == .annotate {
                    if activeStroke.count >= 2 {
                        annotations.append(
                            PadCaptureAnnotation(
                                points: activeStroke,
                                color: strokeColor,
                                lineWidthFraction: 0.006
                            )
                        )
                    }
                    activeStroke = []
                    return
                }
                isDraggingCrop = false
                activeHandle = nil
                dragStartCrop = nil
                dragStartNorm = nil
                isMovingCrop = false
                isDrawingNewCrop = false
                lastSnapState = false
            }
    }

    private func magnificationGesture(container: CGSize) -> some Gesture {
        MagnificationGesture()
            .onChanged { value in
                let next = min(max(baseZoomScale * value, 1.0), 5.0)
                zoomScale = next
                if next <= 1.01 {
                    panOffset = .zero
                } else {
                    panOffset = clampedPan(panOffset, scale: next, container: container)
                }
            }
            .onEnded { _ in
                baseZoomScale = zoomScale
                basePanOffset = panOffset
            }
    }

    private func doubleTapZoomGesture(container: CGSize) -> some Gesture {
        SpatialTapGesture(count: 2)
            .onEnded { value in
                withAnimation(.snappy(duration: 0.24)) {
                    if zoomScale > 1.2 {
                        zoomScale = 1.0
                        baseZoomScale = 1.0
                        panOffset = .zero
                        basePanOffset = .zero
                    } else {
                        let targetScale: CGFloat = 2.5
                        let cx = container.width * 0.5
                        let cy = container.height * 0.5
                        let desired = CGSize(
                            width: (cx - value.location.x) * (targetScale - 1),
                            height: (cy - value.location.y) * (targetScale - 1)
                        )
                        zoomScale = targetScale
                        baseZoomScale = targetScale
                        panOffset = clampedPan(desired, scale: targetScale, container: container)
                        basePanOffset = panOffset
                    }
                }
            }
    }

    private func tapToSnapWindowGesture(
        fitted: CGRect,
        container: CGSize,
        frame: PadCaptureFramePayload
    ) -> some Gesture {
        SpatialTapGesture(count: 1)
            .onEnded { value in
                guard tool == .crop, !isDraggingCrop, !frame.windows.isEmpty else { return }
                let norm = viewPointToNormalized(value.location, fitted: fitted, container: container)
                if let hit = PadCaptureGeometry.hitTestWindow(at: norm, in: frame.windows) {
                    withAnimation(.snappy(duration: 0.2)) {
                        cropRect = hit.frame
                    }
                    HapticEngine.shared.play(.caretTick)
                }
            }
    }

    private func clampedPan(_ offset: CGSize, scale: CGFloat, container: CGSize) -> CGSize {
        let maxX = max(0, (container.width * (scale - 1)) * 0.5)
        let maxY = max(0, (container.height * (scale - 1)) * 0.5)
        return CGSize(
            width: min(max(offset.width, -maxX), maxX),
            height: min(max(offset.height, -maxY), maxY)
        )
    }

    private func cycleSnapWindow(_ windows: [PadCaptureWindow]) {
        guard !windows.isEmpty else { return }
        let window = windows[windowIndex % windows.count]
        windowIndex += 1
        withAnimation(.snappy(duration: 0.22)) {
            cropRect = window.frame
        }
        HapticEngine.shared.play(.caretTick)
    }

    private func drawStroke(
        _ points: [PadNormalizedPoint],
        color: PadCaptureStrokeColor,
        lineWidthFraction: Double,
        in fitted: CGRect,
        context: inout GraphicsContext
    ) {
        guard points.count >= 2 else { return }
        let cgPoints = points.map { p in
            CGPoint(
                x: fitted.minX + p.x * fitted.width,
                y: fitted.minY + p.y * fitted.height
            )
        }
        var path = Path()
        path.move(to: cgPoints[0])
        if cgPoints.count == 2 {
            path.addLine(to: cgPoints[1])
        } else {
            for idx in 1..<(cgPoints.count - 1) {
                let current = cgPoints[idx]
                let next = cgPoints[idx + 1]
                let mid = CGPoint(x: (current.x + next.x) * 0.5, y: (current.y + next.y) * 0.5)
                path.addQuadCurve(to: mid, control: current)
            }
            if let last = cgPoints.last {
                path.addLine(to: last)
            }
        }
        let lineWidth = max(2, CGFloat(lineWidthFraction) * min(fitted.width, fitted.height))
        context.stroke(
            path,
            with: .color(.black.opacity(0.45)),
            style: StrokeStyle(lineWidth: lineWidth + 2.5, lineCap: .round, lineJoin: .round)
        )
        context.stroke(
            path,
            with: .color(swiftUIColor(for: color)),
            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
        )
    }

    private func swiftUIColor(for color: PadCaptureStrokeColor) -> Color {
        switch color {
        case .red: Color(red: 1.0, green: 0.231, blue: 0.188)
        case .yellow: Color(red: 1.0, green: 0.839, blue: 0.039)
        case .blue: Color(red: 0.039, green: 0.518, blue: 1.0)
        case .white: .white
        }
    }

    private func colorLabel(for color: PadCaptureStrokeColor) -> String {
        switch color {
        case .red: "红色画笔"
        case .yellow: "黄色画笔"
        case .blue: "蓝色画笔"
        case .white: "白色画笔"
        }
    }

    // MARK: - Networking & Lifecycle

    private func beginCapture(requestPermissionPrompt: Bool) {
        guard let sessionID, client.isConnected, client.activeSessionID == sessionID else {
            mode = .error("未连接到 Mac")
            return
        }
        guard client.supportsScreenCapture else {
            mode = .fallback(
                banner: "Mac 端云板版本较旧，已切换为两点框选",
                canRequestUpgrade: false
            )
            return
        }

        cancelActiveCaptureIfNeeded()
        mode = .loading
        annotations = []
        activeStroke = []
        zoomScale = 1.0
        baseZoomScale = 1.0
        panOffset = .zero
        basePanOffset = .zero
        windowIndex = 0

        client.requestScreenCapture(
            displayID: selectedDisplayID,
            requestPermissionPrompt: requestPermissionPrompt,
            sessionID: sessionID
        ) { result in
            guard self.sessionID == sessionID else { return }
            switch result {
            case let .success(payload):
                guard let image = UIImage(data: payload.previewJPEG) else {
                    self.mode = .error("截屏画面解码失败，请重试")
                    return
                }
                self.activeCaptureID = payload.captureID
                self.selectedDisplayID = payload.displayID
                if let firstWindow = payload.windows.first {
                    self.cropRect = firstWindow.frame
                } else {
                    self.cropRect = PadNormalizedRect(x: 0.12, y: 0.12, width: 0.76, height: 0.76)
                }
                self.tool = .crop
                self.mode = .studio(payload, image)
                HapticEngine.shared.play(.click)

            case let .failure(error):
                switch error {
                case .permissionDenied:
                    if self.skipPermissionPrompt {
                        self.mode = .fallback(
                            banner: "Mac 未授权屏幕录制，已切换为两点框选",
                            canRequestUpgrade: true
                        )
                    } else {
                        self.mode = .permissionGuide(promptSent: false)
                    }
                case .unsupportedHost:
                    self.mode = .fallback(
                        banner: "Mac 端云板版本较旧，已切换为两点框选",
                        canRequestUpgrade: false
                    )
                default:
                    self.mode = .error(error.message)
                }
            }
        }
    }

    private func requestPermissionUpgrade() {
        guard let sessionID, client.isConnected, client.activeSessionID == sessionID else { return }
        mode = .permissionGuide(promptSent: true)
        client.requestScreenCapture(
            displayID: selectedDisplayID,
            requestPermissionPrompt: true,
            sessionID: sessionID
        ) { result in
            guard self.sessionID == sessionID else { return }
            if case .success = result {
                self.beginCapture(requestPermissionPrompt: false)
            }
        }
    }

    private func commit(_ action: PadCaptureAction) {
        guard let sessionID, let captureID = activeCaptureID, !isCommitting else { return }
        isCommitting = true
        HapticEngine.shared.play(.click)

        let target = action == .pasteToFrontmostApp ? targetBundleID : nil
        client.commitScreenCapture(
            captureID: captureID,
            cropRect: cropRect,
            annotations: annotations,
            action: action,
            targetBundleID: target,
            sessionID: sessionID
        ) { outcome in
            self.isCommitting = false
            guard outcome.ok else {
                self.showToast(outcome.message ?? "操作失败，请重试", isError: true)
                HapticEngine.shared.play(.destructive)
                return
            }

            switch action {
            case .pasteToFrontmostApp:
                self.showToast("已粘贴到 \(self.targetAppName ?? "Mac")", isError: false)
                HapticEngine.shared.play(.voiceTrigger)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(320))
                    self.dismissStudio()
                }
            case .copyToClipboard:
                self.showToast("已复制到 Mac 剪贴板", isError: false)
                HapticEngine.shared.play(.voiceTrigger)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(320))
                    self.dismissStudio()
                }
            case .ocrCopy:
                if let text = outcome.extractedText, !text.isEmpty {
                    UIPasteboard.general.string = text
                    self.ocrItem = OCRSheetItem(text: text)
                    self.showToast("已识别并复制文字", isError: false)
                } else {
                    self.showToast("未识别到文字", isError: true)
                }
            case .ocrPaste:
                self.showToast("已粘贴识别文字到 Mac", isError: false)
                HapticEngine.shared.play(.voiceTrigger)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(320))
                    self.dismissStudio()
                }
            case .exportToClient:
                if let data = outcome.exportedImage, let image = UIImage(data: data) {
                    self.shareItem = ShareItem(image: image)
                } else {
                    self.showToast("导出图片失败", isError: true)
                }
            }
        }
    }

    private func showToast(_ text: String, isError: Bool) {
        withAnimation(.snappy(duration: 0.2)) {
            toastMessage = text
            toastIsError = isError
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            if self.toastMessage == text {
                withAnimation(.easeOut(duration: 0.2)) {
                    self.toastMessage = nil
                }
            }
        }
    }

    private func cancelActiveCaptureIfNeeded() {
        if let captureID = activeCaptureID, let sessionID {
            activeCaptureID = nil
            client.cancelScreenCapture(captureID: captureID, sessionID: sessionID)
        }
    }

    private func dismissStudio() {
        cancelActiveCaptureIfNeeded()
        dismiss()
    }
}

// MARK: - Supporting Shapes & Sheets

private struct CropDimMask: Shape {
    let cropRect: CGRect
    let bounds: CGRect

    func path(in _: CGRect) -> Path {
        var path = Path()
        path.addRect(bounds)
        path.addRect(cropRect)
        return path
    }
}

private struct CropThirdsGrid: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for fraction in [1.0 / 3.0, 2.0 / 3.0] {
            let x = rect.minX + rect.width * fraction
            path.move(to: CGPoint(x: x, y: rect.minY))
            path.addLine(to: CGPoint(x: x, y: rect.maxY))
            let y = rect.minY + rect.height * fraction
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        return path
    }
}

private struct CropCornerBrackets: Shape {
    let scale: CGFloat

    func path(in rect: CGRect) -> Path {
        let len = min(22 * scale, min(rect.width, rect.height) * 0.28)
        var path = Path()
        // Top-left
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + len))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + len, y: rect.minY))
        // Top-right
        path.move(to: CGPoint(x: rect.maxX - len, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + len))
        // Bottom-left
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY - len))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + len, y: rect.maxY))
        // Bottom-right
        path.move(to: CGPoint(x: rect.maxX - len, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - len))
        return path
    }
}

private struct OCRResultSheet: View {
    let text: String
    let targetAppName: String
    let onPasteToMac: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var copiedPhone = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                ScrollView {
                    Text(text)
                        .font(.body)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                HStack(spacing: 10) {
                    Button {
                        UIPasteboard.general.string = text
                        copiedPhone = true
                        HapticEngine.shared.play(.caretTick)
                    } label: {
                        Label(copiedPhone ? "已复制" : "复制到手机", systemImage: copiedPhone ? "checkmark" : "doc.on.doc")
                            .frame(maxWidth: .infinity, minHeight: 46)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        onPasteToMac()
                    } label: {
                        Label("粘贴到 \(targetAppName)", systemImage: "doc.on.clipboard.fill")
                            .frame(maxWidth: .infinity, minHeight: 46)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(16)
            .navigationTitle("识别文字")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("完成") { dismiss() }
            }
        }
    }
}

private struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
