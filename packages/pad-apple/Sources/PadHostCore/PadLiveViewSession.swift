#if os(macOS)
import CoreMedia
import Foundation
import IOKit.pwr_mgt
import Network
import PadLiveViewTransport
import PadProtocol
@preconcurrency import ScreenCaptureKit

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

    static func create(
        streamID: String,
        config: PadLiveViewConfig,
        initialResolved: ResolvedCaptureTarget?,
        initialSnapshot: PadLiveViewHostSnapshot,
        includePeerToPeer: Bool = false,
        onEvent: @escaping @Sendable (PadLiveViewHostEvent) -> Void
    ) async throws -> MacLiveViewSession {
        let key = LiveViewWire.newKey()
        let wire = LiveViewWire(key: key)
        let listener: NWListener
        do {
            listener = try NWListener(using: LiveViewWire.parameters(includePeerToPeer: includePeerToPeer))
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
