import AVFoundation
import CoreMedia
import PadClientCore
import PadProtocol
import SwiftUI
import UIKit

/// Hardware-decoded `AVSampleBufferDisplayLayer` host view supporting pinch-to-zoom,
/// aspect-fit touch-to-display coordinate mapping, direct click/double-click/right-click,
/// and 1-finger / 2-finger remote scrolling.
private final class LiveVideoContainerView: UIView {
    override class var layerClass: AnyClass {
        AVSampleBufferDisplayLayer.self
    }

    var displayLayer: AVSampleBufferDisplayLayer {
        layer as! AVSampleBufferDisplayLayer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isMultipleTouchEnabled = true
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private struct LiveVideoCanvas: UIViewRepresentable {
    let client: PadLANClient
    let videoSize: CGSize
    let naturalScroll: Bool
    let isInteractive: Bool
    @Binding var zoomScale: CGFloat
    @Binding var panOffset: CGSize
    let onNeedsKeyframe: () -> Void
    let onTapRipple: (CGPoint, Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIView {
        let host = UIView()
        host.backgroundColor = .black
        host.clipsToBounds = true
        host.isMultipleTouchEnabled = true

        let videoView = LiveVideoContainerView()
        videoView.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(videoView)
        NSLayoutConstraint.activate([
            videoView.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            videoView.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            videoView.topAnchor.constraint(equalTo: host.topAnchor),
            videoView.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])

        context.coordinator.videoView = videoView
        context.coordinator.hostView = host
        context.coordinator.attachSink(client: client, onNeedsKeyframe: onNeedsKeyframe)
        context.coordinator.installGestures(on: host)
        return host
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
        if !isInteractive {
            context.coordinator.cancelActiveScrollIfNeeded()
        }
        guard let videoView = context.coordinator.videoView else { return }
        let clampedOffset = context.coordinator.clampOffset(panOffset, scale: zoomScale, in: uiView.bounds.size)
        var transform = CGAffineTransform.identity
        transform = transform.translatedBy(x: clampedOffset.width, y: clampedOffset.height)
        transform = transform.scaledBy(x: zoomScale, y: zoomScale)
        videoView.transform = transform
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.detachSink()
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: LiveVideoCanvas
        weak var hostView: UIView?
        weak var videoView: LiveVideoContainerView?
        private var sinkClient: PadLANClient?
        private var onNeedsKeyframe: (() -> Void)?
        private var baseZoom: CGFloat = 1.0
        private var basePan: CGSize = .zero
        private var isPinching = false
        private var isScrolling = false
        private var scrollAnchor: PadNormalizedPoint = PadNormalizedPoint(x: 0.5, y: 0.5)
        private var lastScrollTranslation: CGPoint = .zero
        private var lastKeyframeTime: TimeInterval = 0

        init(parent: LiveVideoCanvas) {
            self.parent = parent
        }

        func attachSink(client: PadLANClient, onNeedsKeyframe: @escaping () -> Void) {
            sinkClient = client
            self.onNeedsKeyframe = onNeedsKeyframe
            let rendererBox = RendererBox(videoView?.displayLayer.sampleBufferRenderer)
            client.liveViewSink.setHandler { [weak self] event in
                guard let renderer = rendererBox.renderer else { return }
                switch event {
                case let .reset(removingDisplayedImage):
                    rendererBox.setAwaitingKeyframe(true)
                    renderer.flush(removingDisplayedImage: removingDisplayedImage)
                case let .sample(sampleBuffer, isKeyframe):
                    if renderer.status == .failed {
                        renderer.flush()
                        rendererBox.setAwaitingKeyframe(true)
                        Task { @MainActor [weak self] in
                            self?.requestKeyframeThrottled()
                        }
                        if !isKeyframe { return }
                    }
                    if !renderer.isReadyForMoreMediaData {
                        renderer.flush()
                        rendererBox.setAwaitingKeyframe(true)
                        Task { @MainActor [weak self] in
                            self?.requestKeyframeThrottled()
                        }
                        return
                    }
                    if rendererBox.isAwaitingKeyframe() {
                        guard isKeyframe else {
                            Task { @MainActor [weak self] in
                                self?.requestKeyframeThrottled()
                            }
                            return
                        }
                        rendererBox.setAwaitingKeyframe(false)
                    }
                    renderer.enqueue(sampleBuffer)
                }
            }
        }

        func cancelActiveScrollIfNeeded() {
            guard isScrolling else { return }
            isScrolling = false
            parent.client.sendLiveViewScroll(point: scrollAnchor, dx: 0, dy: 0, phase: .ended)
        }

        func detachSink() {
            sinkClient?.liveViewSink.setHandler(nil)
            sinkClient = nil
            onNeedsKeyframe = nil
            videoView?.displayLayer.sampleBufferRenderer.flush(removingDisplayedImage: true)
        }

        private func requestKeyframeThrottled() {
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastKeyframeTime >= 0.6 else { return }
            lastKeyframeTime = now
            onNeedsKeyframe?()
        }

        func installGestures(on view: UIView) {
            let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
            doubleTap.numberOfTapsRequired = 2
            doubleTap.delegate = self

            let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap(_:)))
            singleTap.numberOfTapsRequired = 1
            singleTap.require(toFail: doubleTap)
            singleTap.delegate = self

            let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
            longPress.minimumPressDuration = 0.42
            longPress.delegate = self

            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
            pinch.delegate = self

            let oneFingerPan = UIPanGestureRecognizer(target: self, action: #selector(handleOneFingerPan(_:)))
            oneFingerPan.minimumNumberOfTouches = 1
            oneFingerPan.maximumNumberOfTouches = 1
            oneFingerPan.delegate = self

            let twoFingerPan = UIPanGestureRecognizer(target: self, action: #selector(handleTwoFingerPan(_:)))
            twoFingerPan.minimumNumberOfTouches = 2
            twoFingerPan.maximumNumberOfTouches = 2
            twoFingerPan.delegate = self

            view.addGestureRecognizer(doubleTap)
            view.addGestureRecognizer(singleTap)
            view.addGestureRecognizer(longPress)
            view.addGestureRecognizer(pinch)
            view.addGestureRecognizer(oneFingerPan)
            view.addGestureRecognizer(twoFingerPan)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }

        func clampOffset(_ offset: CGSize, scale: CGFloat, in container: CGSize) -> CGSize {
            guard scale > 1.01, container.width > 0, container.height > 0 else { return .zero }
            let fitted = aspectFitRect(for: parent.videoSize, in: CGRect(origin: .zero, size: container))
            let maxX = max(0, fitted.width * scale - container.width) / 2
            let maxY = max(0, fitted.height * scale - container.height) / 2
            return CGSize(
                width: min(max(offset.width, -maxX), maxX),
                height: min(max(offset.height, -maxY), maxY)
            )
        }

        private func normalizedPoint(for locationInHost: CGPoint) -> PadNormalizedPoint? {
            guard let videoView else { return nil }
            let pointInVideo = videoView.convert(locationInHost, from: hostView)
            let bounds = videoView.bounds
            guard bounds.width > 0, bounds.height > 0 else { return nil }
            let videoRect = aspectFitRect(for: parent.videoSize, in: bounds)
            guard videoRect.width > 0, videoRect.height > 0 else { return nil }
            guard videoRect.contains(pointInVideo) else { return nil }
            let nx = Double((pointInVideo.x - videoRect.minX) / videoRect.width)
            let ny = Double((pointInVideo.y - videoRect.minY) / videoRect.height)
            return PadNormalizedPoint(x: nx, y: ny).clamped()
        }

        private func aspectFitRect(for contentSize: CGSize, in bounds: CGRect) -> CGRect {
            guard contentSize.width > 0, contentSize.height > 0 else { return bounds }
            let scale = min(bounds.width / contentSize.width, bounds.height / contentSize.height)
            let width = contentSize.width * scale
            let height = contentSize.height * scale
            return CGRect(
                x: bounds.midX - width / 2,
                y: bounds.midY - height / 2,
                width: width,
                height: height
            )
        }

        @objc private func handleSingleTap(_ gesture: UITapGestureRecognizer) {
            guard parent.isInteractive, let hostView else { return }
            let location = gesture.location(in: hostView)
            guard let point = normalizedPoint(for: location) else { return }
            HapticEngine.shared.play(.click)
            parent.onTapRipple(location, false)
            parent.client.sendLiveViewPointer(point: point, action: .leftClick)
        }

        @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard parent.isInteractive, let hostView else { return }
            let location = gesture.location(in: hostView)
            guard let point = normalizedPoint(for: location) else { return }
            HapticEngine.shared.play(.click)
            parent.onTapRipple(location, false)
            parent.client.sendLiveViewPointer(point: point, action: .doubleClick)
        }

        @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard parent.isInteractive, gesture.state == .began, let hostView else { return }
            let location = gesture.location(in: hostView)
            guard let point = normalizedPoint(for: location) else { return }
            HapticEngine.shared.play(.rightClick)
            parent.onTapRipple(location, true)
            parent.client.sendLiveViewPointer(point: point, action: .rightClick)
        }

        @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            guard let hostView else { return }
            switch gesture.state {
            case .began:
                isPinching = true
                if isScrolling {
                    isScrolling = false
                    parent.client.sendLiveViewScroll(point: scrollAnchor, dx: 0, dy: 0, phase: .ended)
                }
                baseZoom = parent.zoomScale
            case .changed:
                let nextScale = min(max(baseZoom * gesture.scale, 1.0), 4.0)
                parent.zoomScale = nextScale
                parent.panOffset = clampOffset(parent.panOffset, scale: nextScale, in: hostView.bounds.size)
            case .ended, .cancelled, .failed:
                isPinching = false
                if parent.zoomScale < 1.05 {
                    parent.zoomScale = 1.0
                    parent.panOffset = .zero
                }
            default:
                break
            }
        }

        @objc private func handleOneFingerPan(_ gesture: UIPanGestureRecognizer) {
            guard let hostView else { return }
            if parent.zoomScale > 1.04 {
                switch gesture.state {
                case .began:
                    basePan = parent.panOffset
                case .changed:
                    let t = gesture.translation(in: hostView)
                    let next = CGSize(width: basePan.width + t.x, height: basePan.height + t.y)
                    parent.panOffset = clampOffset(next, scale: parent.zoomScale, in: hostView.bounds.size)
                default:
                    break
                }
            } else {
                handleScrollGesture(gesture, in: hostView)
            }
        }

        @objc private func handleTwoFingerPan(_ gesture: UIPanGestureRecognizer) {
            guard !isPinching, let hostView else { return }
            handleScrollGesture(gesture, in: hostView)
        }

        private func handleScrollGesture(_ gesture: UIPanGestureRecognizer, in hostView: UIView) {
            guard parent.isInteractive else {
                cancelActiveScrollIfNeeded()
                return
            }
            let translation = gesture.translation(in: hostView)
            switch gesture.state {
            case .began:
                guard let anchor = normalizedPoint(for: gesture.location(in: hostView)) else {
                    return
                }
                scrollAnchor = anchor
                lastScrollTranslation = translation
                isScrolling = true
                parent.client.sendLiveViewScroll(point: scrollAnchor, dx: 0, dy: 0, phase: .began)
            case .changed:
                guard isScrolling else { return }
                let sign: Double = parent.naturalScroll ? 1.0 : -1.0
                let dx = Double(translation.x - lastScrollTranslation.x) * sign * 1.8
                let dy = Double(translation.y - lastScrollTranslation.y) * sign * 1.8
                lastScrollTranslation = translation
                parent.client.sendLiveViewScroll(point: scrollAnchor, dx: dx, dy: dy, phase: .changed)
            case .ended, .cancelled:
                guard isScrolling else { return }
                isScrolling = false
                parent.client.sendLiveViewScroll(point: scrollAnchor, dx: 0, dy: 0, phase: .ended)
            default:
                break
            }
        }
    }

    private final class RendererBox: @unchecked Sendable {
        weak var renderer: AVSampleBufferVideoRenderer?
        private let lock = NSLock()
        private var awaitingKeyframe = true

        init(_ renderer: AVSampleBufferVideoRenderer?) {
            self.renderer = renderer
        }

        func isAwaitingKeyframe() -> Bool {
            lock.withLock { awaitingKeyframe }
        }

        func setAwaitingKeyframe(_ value: Bool) {
            lock.withLock { awaitingKeyframe = value }
        }
    }
}

private struct TapRipple: Identifiable {
    let id = UUID()
    let location: CGPoint
    let isRightClick: Bool
}

/// On-demand app-scoped live screen view sub-mode optimized for one-handed use away from the desk.
private extension View {
    // Compact controls share the floating toolbar's single glass capsule.
    @ViewBuilder
    func liveKeyStyle(compact: Bool = false, prominent: Bool = false) -> some View {
        if compact {
            if prominent {
                relayButton(prominent: true)
            } else {
                buttonStyle(.plain).frame(width: 44, height: 44)
            }
        } else {
            controlSize(.mini)
                .padButtonStyle(prominent: prominent)
                .buttonBorderShape(.capsule)
                .frame(minWidth: 44, minHeight: 44)
        }
    }
}

struct LiveScreenView: View {
    let client: PadLANClient
    let naturalScroll: Bool
    let phoneDictation: Bool
    let showAirMouse: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var isInputFocused: Bool

    @AppStorage("yunpad.liveViewQuality") private var storedQualityRaw = PadLiveViewQuality.balanced.rawValue
    @AppStorage("yunpad.pressReturnAfterPaste") private var pressReturnAfterPaste = false
    @AppStorage("yunpad.liveViewShowTrackpad") private var showMiniTrackpad = false

    @State private var selectedTarget: PadLiveViewTarget = .followFrontmost
    @State private var draftController = PadDraftSubmissionController()
    @State private var touchpadHandle = TouchpadHandle()
    @State private var isImmersive = false
    @State private var showImmersiveInput = false
    @State private var toolbarAnchor = UnitPoint.bottomTrailing
    @GestureState private var toolbarDrag: CGSize = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var preferredLandscape: Bool?
    @State private var zoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var showTargetPicker = false
    @State private var activeRipple: TapRipple?
    @State private var rippleTask: Task<Void, Never>?
    @State private var showingCapture = false
    @State private var captureSession: UUID?
    @State private var didStartInitialStream = false

    private var selectedQuality: PadLiveViewQuality {
        PadLiveViewQuality(rawValue: storedQualityRaw) ?? .balanced
    }

    private var currentConfig: PadLiveViewConfig {
        let side = selectedQuality.maxSide
        return PadLiveViewConfig(
            target: selectedTarget,
            quality: selectedQuality,
            maxPixelWidth: side,
            maxPixelHeight: side,
            maxFPS: selectedQuality.maxFPS,
            showsCursor: true
        )
    }

    private var activeMetadata: PadLiveViewMetadata? {
        switch client.liveViewState {
        case let .streaming(meta), let .paused(meta):
            meta
        default:
            nil
        }
    }

    private var activeAppProfile: PadAppProfile {
        PadAppProfile.resolve(
            frontmostAppName: activeMetadata?.resolvedTitle ?? client.hostFrontmostApp,
            bundleIdentifier: activeMetadata?.resolvedBundleID ?? client.hostFrontmostBundleID
        )
    }

    private var videoSize: CGSize {
        if let meta = activeMetadata, meta.sourcePixelWidth > 0, meta.sourcePixelHeight > 0 {
            return CGSize(width: meta.sourcePixelWidth, height: meta.sourcePixelHeight)
        }
        return CGSize(width: 16, height: 10)
    }

    private var headerTitle: String {
        if let meta = activeMetadata {
            if selectedTarget == .followFrontmost {
                return "跟随 · \(meta.resolvedTitle)"
            }
            return meta.resolvedTitle
        }
        switch selectedTarget {
        case .followFrontmost:
            return client.hostFrontmostApp.map { "跟随 · \($0)" } ?? "跟随当前应用"
        case .application:
            return "指定应用"
        case .window:
            return "指定窗口"
        case .display:
            return "全屏显示器"
        }
    }

    private func resetViewport() {
        zoomScale = 1
        panOffset = .zero
        activeRipple = nil
    }

    private func toggleImmersion() {
        isInputFocused = false
        showImmersiveInput = false
        preferredLandscape = nil
        resetViewport()
        isImmersive.toggle()
    }


    private var controlsReady: Bool {
        client.isConnected && client.pendingApprovalRequest == nil && scenePhase == .active && !showingCapture
    }

    private func sendKey(_ key: PadKeyCode) {
        guard controlsReady else { return }
        if client.send(.keyTap(keyCode: key, modifiers: [], emitModifierFlagsChanged: false)) {
            HapticEngine.shared.play(.keyTap)
        }
    }

    private func openCapture() {
        guard controlsReady, let session = client.activeSessionID else { return }
        isInputFocused = false
        showImmersiveInput = false
        touchpadHandle.reset()
        if client.activeLiveViewStreamID != nil || client.liveViewState == .connecting {
            captureSession = session
            client.stopLiveView()
        }
        showingCapture = true
    }

    private func resumeAfterCapture() {
        defer { captureSession = nil }
        guard let captureSession, captureSession == client.activeSessionID, client.isConnected else { return }
        client.startLiveView(config: currentConfig)
    }

    private func returnButton(compact: Bool) -> some View {
        Button { sendKey(.returnKey) } label: {
            HStack(spacing: 5) {
                Image(systemName: "return")
                if !compact { Text("回车") }
            }
            .font(.system(size: compact ? 19 : 15, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: compact ? 36 : 68, height: 38)
        }
        .liveKeyStyle(compact: compact, prominent: true)
        .tint(.blue)
        .disabled(!controlsReady)
        .accessibilityLabel("回车，确认 Mac 默认选项")
        .accessibilityIdentifier("yunpad.liveView.return")
    }

    private func focusButton(compact: Bool) -> some View {
        Button { sendKey(.space) } label: {
            HStack(spacing: 4) {
                Image(systemName: "hand.tap.fill")
                if !compact { Text("空格").font(.caption.weight(.semibold)) }
            }
            .foregroundStyle(.white)
            .frame(width: compact ? 44 : 52, height: compact ? 44 : 38)
        }
        .liveKeyStyle(compact: compact)
        .disabled(!controlsReady)
        .accessibilityLabel("空格，按下聚焦的按钮")
        .accessibilityHint("焦点在输入框时会输入空格")
        .accessibilityIdentifier("yunpad.liveView.space")
    }

    private func captureButton(compact: Bool) -> some View {
        Button(action: openCapture) {
            HStack(spacing: 4) {
                Image(systemName: "camera.viewfinder")
                if !compact { Text("截屏").font(.caption.weight(.semibold)) }
            }
            .foregroundStyle(.white)
            .frame(width: compact ? 44 : 52, height: compact ? 44 : 38)
        }
        .liveKeyStyle(compact: compact)
        .disabled(!controlsReady)
        .accessibilityLabel("截取 Mac 屏幕并标注")
        .accessibilityIdentifier("yunpad.liveView.capture")
    }

    private func immersiveControls(size: CGSize, landscape: Bool, available: CGSize) -> some View {
        let showCapture = available.width >= 7 * 44 + 20
        let showArrows = available.width >= 9 * 44 + 20
        let toolbarWidth: CGFloat = showArrows ? 9 * 44 : (showCapture ? 7 * 44 : 6 * 44)
        let travelX = max(0, available.width - toolbarWidth - 20)
        let travelY = max(0, available.height - 44 - 20)
        let originX = (available.width - travelX) / 2
        let originY = (available.height - travelY) / 2
        let x = toolbarAnchor.x * travelX
        let y = toolbarAnchor.y * travelY
        return HStack(spacing: 0) {
            Image(systemName: "circle.grid.3x3.fill")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 3, coordinateSpace: .global)
                        .updating($toolbarDrag) { value, state, _ in
                            state = value.translation
                        }
                        .onEnded { value in
                            toolbarAnchor = UnitPoint(
                                x: travelX > 0 ? min(1, max(0, (x + value.translation.width) / travelX)) : toolbarAnchor.x,
                                y: travelY > 0 ? min(1, max(0, (y + value.translation.height) / travelY)) : toolbarAnchor.y
                            )
                        }
                )
                .accessibilityLabel("移动悬浮栏")
                .accessibilityIdentifier("yunpad.liveView.dragHandle")
                .accessibilityAction(named: "移到顶部") { toolbarAnchor.y = 0 }
                .accessibilityAction(named: "移到底部") { toolbarAnchor.y = 1 }
                .accessibilityAction(named: "移到左侧") { toolbarAnchor.x = 0 }
                .accessibilityAction(named: "移到右侧") { toolbarAnchor.x = 1 }

            if showCapture { captureButton(compact: true) }
            if showArrows { HorizontalArrowKeys(client: client) }
            focusButton(compact: true)
            returnButton(compact: true)

            Button {
                showImmersiveInput = true
            } label: {
                Image(systemName: "keyboard").frame(width: 44, height: 44)
            }
            .accessibilityLabel("打开键盘向 Mac 输入文字")
            .accessibilityIdentifier("yunpad.liveView.keyboard")

            Menu {
                if !showCapture {
                    Button("截屏", systemImage: "camera.viewfinder", action: openCapture)
                }
                Button("Tab 切换焦点", systemImage: "arrow.right.to.line") { sendKey(.tab) }
                Button(landscape ? "切换到竖屏" : "切换到横屏", systemImage: "rotate.right") {
                    preferredLandscape = !landscape
                    resetViewport()
                }
                .accessibilityIdentifier("yunpad.liveView.rotate")
                Button(zoomScale > 1 ? "还原完整画面" : "铺满屏幕",
                       systemImage: zoomScale > 1 ? "arrow.uturn.backward" : "crop") {
                    if zoomScale > 1 {
                        resetViewport()
                    } else {
                        let x = size.width / videoSize.width
                        let y = size.height / videoSize.height
                        zoomScale = min(4, max(x, y) / max(0.001, min(x, y)))
                    }
                }
                .accessibilityIdentifier("yunpad.liveView.fill")
            } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44)
            }
            .accessibilityLabel("全屏操作")

            Button(action: toggleImmersion) {
                Image(systemName: "arrow.down.right.and.arrow.up.left").frame(width: 44, height: 44)
            }
            .accessibilityLabel("退出沉浸式全屏")
            .accessibilityIdentifier("yunpad.liveView.exitFullscreen")
        }
        .buttonStyle(.plain)
        .font(.system(size: 17, weight: .medium))
        .foregroundStyle(.primary)
        .capsuleSurface()
        .position(
            x: originX + min(travelX, max(0, x + toolbarDrag.width)),
            y: originY + min(travelY, max(0, y + toolbarDrag.height))
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            if !isImmersive { topBar }
            GeometryReader { geometry in
                // Extend only the video under system insets, keeping controls inside the safe area.
                let insets = isImmersive ? geometry.safeAreaInsets : EdgeInsets()
                let size = CGSize(
                    width: geometry.size.width + insets.leading + insets.trailing,
                    height: geometry.size.height + insets.top + insets.bottom
                )
                let landscape = size.width > size.height
                let rotated = preferredLandscape.map { $0 != landscape } ?? false
                let viewport = rotated ? CGSize(width: size.height, height: size.width) : size
                // Rotate the gesture host and feedback together in the same local coordinate space.
                videoStage
                    .frame(width: viewport.width, height: viewport.height)
                    .rotationEffect(.degrees(rotated ? 90 : 0))
                    .position(x: size.width / 2 - insets.leading, y: size.height / 2 - insets.top)
                    .onChange(of: landscape) { _, _ in resetViewport() }

                if isImmersive && !showImmersiveInput {
                    immersiveControls(size: viewport, landscape: preferredLandscape ?? landscape,
                                      available: geometry.size)
                        .transition(.opacity)
                }
            }
            if !isImmersive { bottomDock }
        }
        .ignoresSafeArea(.keyboard, edges: isImmersive ? .bottom : [])
        .overlay(alignment: .bottom) {
            if isImmersive && showImmersiveInput {
                quickInputBar
                    .padding(.vertical, 6)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .task { isInputFocused = true }
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: showImmersiveInput)
        .statusBarHidden(isImmersive)
        .persistentSystemOverlays(isImmersive ? .hidden : .automatic)
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .fullScreenCover(isPresented: $showingCapture, onDismiss: resumeAfterCapture) {
            ScreenCaptureStudio(client: client, showAirMouse: showAirMouse)
        }
        .sheet(isPresented: $showTargetPicker) {
            targetPickerSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .onAppear {
            if !didStartInitialStream {
                didStartInitialStream = true
                client.requestLiveViewTargets()
                client.startLiveView(config: currentConfig)
            }
        }
        .microphoneAlert(client)
        .onChange(of: client.activeSessionID) { _, newSessionID in
            draftController.cancelIfSessionChanged(activeSessionID: newSessionID)
        }
        .onDisappear {
            rippleTask?.cancel()
            rippleTask = nil
            touchpadHandle.reset()
            client.stopLiveView()
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                HapticEngine.shared.play(.click)
                client.stopLiveView()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .relayButton()
            .accessibilityLabel("退出随身看屏")
            .accessibilityIdentifier("yunpad.liveView.close")

            Button {
                HapticEngine.shared.play(.click)
                client.requestLiveViewTargets()
                showTargetPicker = true
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 7, height: 7)
                    Text(headerTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white.opacity(0.7))
                }
                .padding(.horizontal, 5)
                .frame(height: 38)
            }
            .liveKeyStyle()
            .accessibilityLabel("选择要查看的应用或窗口")
            .accessibilityIdentifier("yunpad.liveView.targetPicker")

            Spacer(minLength: 4)

            Button(action: toggleImmersion) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .relayButton()
            .accessibilityLabel("沉浸式全屏")
            .accessibilityIdentifier("yunpad.liveView.fullscreen")

            Menu {
                Section("画质与帧率") {
                    ForEach(PadLiveViewQuality.allCases, id: \.self) { quality in
                        Button {
                            storedQualityRaw = quality.rawValue
                            if client.activeLiveViewStreamID != nil {
                                client.updateLiveView(config: currentConfig)
                            } else {
                                client.startLiveView(config: currentConfig)
                            }
                        } label: {
                            HStack {
                                Text("\(quality.displayName)（\(quality.maxFPS)fps）")
                                if quality == selectedQuality {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
                Section {
                    Button {
                        withAnimation(.snappy(duration: 0.22)) {
                            zoomScale = 1.0
                            panOffset = .zero
                        }
                    } label: {
                        Label("重置缩放 (1×)", systemImage: "arrow.counterclockwise")
                    }
                    .disabled(zoomScale <= 1.02)

                    Button {
                        client.requestLiveViewKeyframe()
                    } label: {
                        Label("刷新高清画面", systemImage: "arrow.clockwise")
                    }
                    .disabled(client.activeLiveViewStreamID == nil)

                    Button {
                        client.activateLiveViewTarget()
                    } label: {
                        Label("唤醒当前窗口", systemImage: "macwindow.on.rectangle")
                    }
                    .disabled(activeMetadata?.resolvedBundleID == nil)
                }
                if client.liveViewStats.pixelWidth > 0 {
                    Section("当前连接") {
                        let mbps = String(format: "%.2f", client.liveViewStats.bitrateKbps / 1000.0)
                        let fps = Int(client.liveViewStats.fps.rounded())
                        Text("\(client.liveViewStats.pixelWidth)×\(client.liveViewStats.pixelHeight) · \(fps)fps · \(mbps) Mbps")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .relayButton()
            .accessibilityLabel("看屏选项")
            .accessibilityIdentifier("yunpad.liveView.menu")
        }
        .glassGroup()
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    private var statusDotColor: Color {
        switch client.liveViewState {
        case .streaming: .green
        case .connecting: .yellow
        case .paused: .orange
        case .permissionDenied, .error: .red
        case .idle: .gray
        }
    }

    private var videoStage: some View {
        ZStack {
            let isCanvasInteractive: Bool = {
                if case .streaming = client.liveViewState { return true }
                return false
            }()
            LiveVideoCanvas(
                client: client,
                videoSize: videoSize,
                naturalScroll: naturalScroll,
                isInteractive: isCanvasInteractive,
                zoomScale: $zoomScale,
                panOffset: $panOffset,
                onNeedsKeyframe: { client.requestLiveViewKeyframe() },
                onTapRipple: { point, isRight in showRipple(at: point, isRightClick: isRight) }
            )

            if let ripple = activeRipple {
                Circle()
                    .strokeBorder(ripple.isRightClick ? Color.orange : Color.cyan, lineWidth: 2.2)
                    .background(Circle().fill((ripple.isRightClick ? Color.orange : Color.cyan).opacity(0.2)))
                    .frame(width: 38, height: 38)
                    .position(ripple.location)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.7)))
            }

            if !isImmersive && zoomScale > 1.08 {
                VStack {
                    HStack {
                        Spacer()
                        Button {
                            withAnimation(.snappy(duration: 0.22)) {
                                zoomScale = 1.0
                                panOffset = .zero
                            }
                        } label: {
                            Text(String(format: "%.1f× · 还原", zoomScale))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                        .padding(12)
                    }
                    Spacer()
                }
            }

            stateOverlay
        }
        .clipped()
    }

    @ViewBuilder
    private var stateOverlay: some View {
        switch client.liveViewState {
        case .connecting:
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
                Text("正在连接「\(headerTitle)」…")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

        case let .paused(meta):
            VStack(spacing: 12) {
                Image(systemName: "macwindow.badge.plus")
                    .font(.title2)
                    .foregroundStyle(.orange)
                Text(meta.statusMessage ?? "目标窗口已最小化或不可见")
                    .font(.subheadline.weight(.medium))
                    .multilineTextAlignment(.center)
                HStack(spacing: 10) {
                    if meta.resolvedBundleID != nil {
                        Button("唤醒窗口") {
                            client.activateLiveViewTarget()
                        }
                        .padButtonStyle(prominent: true)
                    }
                    Button("切换应用") {
                        client.requestLiveViewTargets()
                        showTargetPicker = true
                    }
                    .padButtonStyle()
                }
                .glassGroup()
            }
            .padding(20)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(.horizontal, 24)

        case let .permissionDenied(message):
            VStack(spacing: 12) {
                Image(systemName: "lock.shield")
                    .font(.title)
                    .foregroundStyle(.orange)
                Text("需要 Mac 屏幕录制权限")
                    .font(.headline)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                HStack(spacing: 10) {
                    Button("在 Mac 上请求权限") {
                        client.startLiveView(config: currentConfig, requestPermissionPrompt: true)
                    }
                    .padButtonStyle(prominent: true)
                    Button("重试") {
                        client.startLiveView(config: currentConfig)
                    }
                    .padButtonStyle()
                }
                .glassGroup()
            }
            .padding(22)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(.horizontal, 24)

        case let .error(message):
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.title)
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                HStack(spacing: 10) {
                    Button("重试") {
                        client.startLiveView(config: currentConfig)
                    }
                    .padButtonStyle(prominent: true)
                    Button("切换目标") {
                        client.requestLiveViewTargets()
                        showTargetPicker = true
                    }
                    .padButtonStyle()
                }
                .glassGroup()
            }
            .padding(22)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(.horizontal, 24)

        case .streaming:
            EmptyView()

        case .idle:
            VStack(spacing: 12) {
                Image(systemName: "play.slash")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                Text("看屏已停止")
                    .font(.subheadline.weight(.medium))
                HStack(spacing: 10) {
                    Button("重新连接") {
                        client.startLiveView(config: currentConfig)
                    }
                    .padButtonStyle(prominent: true)
                    .disabled(!client.isConnected)
                    Button("关闭") {
                        dismiss()
                    }
                    .padButtonStyle()
                }
                .glassGroup()
            }
            .padding(22)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(.horizontal, 24)
        }
    }

    private var bottomDock: some View {
        VStack(spacing: 8) {
            if showMiniTrackpad && !isInputFocused {
                let session = client.isConnected && scenePhase == .active && client.pendingApprovalRequest == nil
                    ? client.activeSessionID : nil
                TouchpadSurface(
                    mode: .pointer,
                    isCaretSelecting: false,
                    naturalScroll: naturalScroll,
                    sessionID: session,
                    handle: touchpadHandle,
                    codingGestures: false,
                    showsHint: true,
                    onShortcut: { _ in },
                    dismissKeyboard: { isInputFocused = false }
                ) { [weak client = client] command in
                    guard let session, let client, client.activeSessionID == session, client.isConnected else { return }
                    client.send(command)
                }
                .frame(height: 150)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(.white.opacity(0.14), lineWidth: 0.7)
                )
                .padding(.horizontal, 12)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            if !isInputFocused {
                HStack(spacing: 8) {
                    shortcutStrip
                        .clipped()
                    returnButton(compact: false)
                        .fixedSize()
                }
                .padding(.trailing, 10)
            }

            quickInputBar
        }
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(
            Color(white: 0.08).opacity(0.95)
                .ignoresSafeArea(edges: .bottom)
        )
    }

    private var shortcutStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                captureButton(compact: false)
                compactKeyChip(title: "Tab", legend: "⇥") { sendKey(.tab) }
                focusButton(compact: false)

                Button {
                    HapticEngine.shared.play(.click)
                    withAnimation(.snappy(duration: 0.22)) {
                        showMiniTrackpad.toggle()
                    }
                } label: {
                    Image(systemName: "rectangle.and.hand.point.up.left")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .relayButton(prominent: showMiniTrackpad)
                .accessibilityValue(showMiniTrackpad ? "已开启" : "已关闭")
                .accessibilityLabel("切换底部辅助触控板")
                .accessibilityIdentifier("yunpad.liveView.trackpadToggle")

                HorizontalArrowKeys(client: client)
                    .foregroundStyle(.white)
                    .capsuleSurface()

                compactKeyChip(title: "切应用", legend: "⌘Tab") {
                    client.send(.keyTap(keyCode: .tab, modifiers: [.command], emitModifierFlagsChanged: true))
                }

                ForEach(quickDeckButtons) { button in
                    if button.id == "voice-f6" && usesPhoneMicrophone {
                        phoneMicrophoneButton(compact: false)
                    } else {
                        let stopping = button.id == "voice-f6" && client.voiceInputActive
                        compactKeyChip(title: stopping ? "停止 Mac 听写" : button.title,
                                       legend: button.id == "voice-f6" ? client.voiceShortcutLabel : button.subtitle) {
                            if client.send(button.command) { HapticEngine.shared.play(.keyTap) }
                        }
                    }
                }
            }
            .glassGroup()
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        }
        .padding(.vertical, -4)
    }

    private var quickDeckButtons: [PadDeckButton] {
        let preferred = ["voice-f6", "shift-tab", "backspace", "escape", "interrupt", "undo-voice", "clear-line"]
        let deck = activeAppProfile.deck
        return preferred.compactMap { id in deck.first(where: { $0.id == id }) }
    }

    private func compactKeyChip(title: String, legend: String, action: @escaping () -> Void) -> some View {
        Button {
            guard client.isConnected else { return }
            action()
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.caption.weight(.medium))
                Text(legend)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.6))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 4)
            .frame(height: 38)
        }
        .liveKeyStyle()
        .disabled(!client.isConnected)
    }

    private var usesPhoneMicrophone: Bool {
        client.usesPhoneMicrophone(preferred: phoneDictation)
    }

    private func phoneMicrophoneButton(compact: Bool) -> some View {
        let recording = client.phoneMicrophoneRecording
        let title = recording ? "停止录音" : (client.phoneMicrophoneActive ? "取消连接" : "手机麦克风")
        return Button {
            guard controlsReady else { return }
            client.togglePhoneMicrophone()
            HapticEngine.shared.play(.voiceTrigger)
        } label: {
            HStack(spacing: 5) {
                PhoneMicrophoneIcon(recording: recording)
                    .font(.system(size: compact ? 18 : 15, weight: .semibold))
                if !compact {
                    Text(title).font(.caption.weight(.medium)).foregroundStyle(.white)
                }
            }
            .padding(.horizontal, compact ? 0 : 12)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Capsule())
            .primaryKeySurface(tint: PhoneMicrophoneIcon.tint(recording: recording), cornerRadius: 22)
        }
        .buttonStyle(.plain)
        .disabled(!controlsReady)
        .accessibilityLabel(title)
        .accessibilityIdentifier(compact ? "yunpad.liveView.phoneMic" : "yunpad.liveView.phoneMicShortcut")
    }

    private var quickInputBar: some View {
        VStack(spacing: 4) {
            if let message = draftController.errorMessage ?? draftController.warningMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            }
            if isInputFocused || isImmersive {
                HStack {
                    RelayReturnToggle(pressReturnAfterPaste: $pressReturnAfterPaste)
                    Spacer()
                    returnButton(compact: true)
                    Button {
                        isInputFocused = false
                        showImmersiveInput = false
                    } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .relayButton()
                    .accessibilityLabel("收起键盘")
                    .accessibilityIdentifier("yunpad.liveView.hideKeyboard")
                }
            }
            HStack(spacing: 8) {
                if !isInputFocused && !isImmersive {
                    if usesPhoneMicrophone {
                        phoneMicrophoneButton(compact: true)
                    } else {
                        Button {
                            HapticEngine.shared.play(.voiceTrigger)
                            _ = client.send(.voiceTrigger)
                        } label: {
                            Group {
                                if !client.voiceInputActive, let icon = client.voiceInput?.iconPNG {
                                    MacAppIcon(data: icon, fallback: "mic.fill", size: 26)
                                } else {
                                    Image(systemName: client.voiceInputActive ? "waveform" : "mic.fill")
                                        .font(.system(size: 18, weight: .medium))
                                        .foregroundStyle(client.voiceInputActive ? Color.red : Color.primary)
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .relayButton()
                        .disabled(!client.isConnected)
                        .accessibilityLabel(client.voiceInputActive ? "停止 Mac 听写" : "触发 Mac 语音输入")
                    }
                }
                ClipboardRelayButton(client: client, controller: draftController)

                TextField(
                    "输入或听写文字发送到 Mac",
                    text: $draftController.draftText,
                    prompt: Text("输入文字").foregroundStyle(.white.opacity(0.45)),
                    axis: .vertical
                )
                .lineLimit(1...3)
                .textFieldStyle(.plain)
                .foregroundStyle(.white)
                .focused($isInputFocused)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .relayField()
                .accessibilityIdentifier("yunpad.liveView.input")

                DraftSendButton(client: client, controller: draftController, autoReturn: pressReturnAfterPaste)
                    .accessibilityIdentifier("yunpad.liveView.sendButton")
            }
        }
        .glassGroup()
        .padding(.horizontal, 10)
    }

    private func showRipple(at location: CGPoint, isRightClick: Bool) {
        rippleTask?.cancel()
        withAnimation(.easeOut(duration: 0.12)) {
            activeRipple = TapRipple(location: location, isRightClick: isRightClick)
        }
        rippleTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(360))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                activeRipple = nil
            }
        }
    }

    private func windowIcon(for item: PadLiveViewTargetItem) -> some View {
        let icon = item.iconPNG.flatMap { $0.count <= PadLiveViewLimits.maxTargetIconBytes ? $0 : nil }
        let currentIcon = item.isFrontmost && item.bundleID == client.hostFrontmostBundleID
            ? client.hostAppIcon : nil
        return MacAppIcon(data: icon ?? currentIcon, fallback: "macwindow")
            .overlay(alignment: .bottomTrailing) {
                if item.isFrontmost || item.isMinimized {
                    Circle()
                        .fill(item.isFrontmost ? Color.green : Color.orange)
                        .frame(width: 9, height: 9)
                        .overlay(Circle().stroke(.black, lineWidth: 1.5))
                }
            }
    }

    private var targetPickerSheet: some View {
        NavigationStack {
            List {
                Section("自动模式") {
                    Button {
                        selectTarget(.followFrontmost)
                    } label: {
                        HStack(spacing: 12) {
                            MacAppIcon(data: client.hostAppIcon, fallback: "sparkles.tv")
                            VStack(alignment: .leading, spacing: 2) {
                                Text("跟随当前前台应用")
                                    .foregroundStyle(.primary)
                                Text("切应用时画面自动切换，只显示该应用")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if selectedTarget == .followFrontmost {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                }

                let windowTargets = client.liveViewTargets.filter { $0.windowID != nil }
                if !windowTargets.isEmpty {
                    Section("锁定指定窗口") {
                        ForEach(windowTargets) { item in
                            Button {
                                selectTarget(item.target)
                            } label: {
                                HStack(spacing: 10) {
                                    windowIcon(for: item)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(item.title)
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            if item.isMinimized {
                                                Text("已最小化")
                                                    .font(.caption2)
                                                    .foregroundStyle(.orange)
                                            }
                                        }
                                        if let subtitle = item.subtitle {
                                            Text(subtitle)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                    if selectedTarget == item.target {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                            }
                        }
                    }
                }

                let displayTargets = client.liveViewTargets.filter { $0.displayID != nil && $0.windowID == nil }
                if !displayTargets.isEmpty {
                    Section("显示器全屏") {
                        ForEach(displayTargets) { item in
                            Button {
                                selectTarget(item.target)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "display")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 24)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title)
                                            .foregroundStyle(.primary)
                                        if let subtitle = item.subtitle {
                                            Text(subtitle)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if selectedTarget == item.target {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("选择查看画面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        showTargetPicker = false
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        client.requestLiveViewTargets()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("刷新窗口列表")
                }
            }
        }
    }

    private func selectTarget(_ target: PadLiveViewTarget) {
        selectedTarget = target
        showTargetPicker = false
        zoomScale = 1.0
        panOffset = .zero
        if client.activeLiveViewStreamID != nil {
            client.updateLiveView(config: currentConfig)
        } else {
            client.startLiveView(config: currentConfig)
        }
    }
}
