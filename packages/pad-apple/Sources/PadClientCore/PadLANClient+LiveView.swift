import Foundation
import Network
import PadProtocol

extension PadLANClient {
    // MARK: - On-Demand Live View

    func resumeLiveViewIfReady() {
        guard sceneActive, probeID == nil, isConnected, supportsLiveView,
              let resume = pendingLiveResume else { return }
        requestLiveViewTargets()
        startLiveView(config: resume.config, requestPermissionPrompt: resume.prompt)
    }

    public func requestLiveViewTargets() {
        guard isConnected, let sessionID = activeSessionID, supportsLiveView else { return }
        let requestID = UUID().uuidString
        pendingLiveViewTargetsRequestID = requestID
        liveViewTargetsError = nil
        _ = sendRaw(.liveViewTargetsRequest(requestID: requestID), sessionID: sessionID)
    }

    public func startLiveView(config: PadLiveViewConfig, requestPermissionPrompt: Bool = false) {
        guard isConnected, let sessionID = activeSessionID else {
            liveViewState = .error("未连接 Mac")
            return
        }
        guard supportsLiveView else {
            liveViewState = .error("请先更新 Mac 端云板以支持随身看屏")
            return
        }
        guard sceneActive, probeID == nil else {
            pendingLiveResume = (config, requestPermissionPrompt)
            return
        }
        pendingLiveResume = nil
        liveConfig = config
        liveViewReceiver?.stop()
        liveViewReceiver = nil
        activeLiveViewStreamID = nil
        lastLiveViewMetadata = nil
        liveViewStats = PadLiveViewStats()
        liveViewSink.reset(removingDisplayedImage: true)
        let requestID = UUID().uuidString
        pendingLiveViewStartRequestID = requestID
        liveViewState = .connecting
        _ = sendRaw(
            .liveViewStart(
                requestID: requestID,
                config: config.sanitized(),
                requestPermissionPrompt: requestPermissionPrompt
            ),
            sessionID: sessionID
        )
    }

    public func updateLiveView(config: PadLiveViewConfig) {
        guard isConnected, let sessionID = activeSessionID, let streamID = activeLiveViewStreamID else { return }
        liveConfig = config
        _ = sendRaw(.liveViewUpdate(streamID: streamID, config: config.sanitized()), sessionID: sessionID)
    }

    public func stopLiveView() {
        pendingLiveResume = nil
        liveConfig = nil
        let streamID = activeLiveViewStreamID
        let hadPendingStart = pendingLiveViewStartRequestID != nil
        let sessionID = activeSessionID
        teardownLiveViewLocal(resetTargets: false)
        if let sessionID, isConnected, (streamID != nil || hadPendingStart) {
            _ = sendRaw(.liveViewStop(streamID: streamID), sessionID: sessionID)
        }
    }

    public func requestLiveViewKeyframe() {
        guard isConnected, let sessionID = activeSessionID, let streamID = activeLiveViewStreamID else { return }
        _ = sendRaw(.liveViewRequestKeyframe(streamID: streamID), sessionID: sessionID)
    }

    public func sendLiveViewPointer(point: PadNormalizedPoint, action: PadLiveViewPointerAction) {
        guard isConnected, let sessionID = activeSessionID, let streamID = activeLiveViewStreamID else { return }
        _ = sendRaw(.liveViewPointer(streamID: streamID, point: point.clamped(), action: action), sessionID: sessionID)
    }

    public func sendLiveViewScroll(point: PadNormalizedPoint, dx: Double, dy: Double, phase: PadScrollPhase) {
        guard isConnected, let sessionID = activeSessionID, let streamID = activeLiveViewStreamID,
              dx.isFinite, dy.isFinite else { return }
        _ = sendRaw(.liveViewScroll(streamID: streamID, point: point.clamped(), dx: dx, dy: dy, phase: phase), sessionID: sessionID)
    }

    public func activateLiveViewTarget() {
        guard isConnected, let sessionID = activeSessionID, let streamID = activeLiveViewStreamID else { return }
        _ = sendRaw(.liveViewActivateTarget(streamID: streamID), sessionID: sessionID)
    }

    func teardownLiveViewLocal(resetTargets: Bool) {
        pendingLiveViewStartRequestID = nil
        liveViewReceiver?.stop()
        liveViewReceiver = nil
        activeLiveViewStreamID = nil
        lastLiveViewMetadata = nil
        liveViewStats = PadLiveViewStats()
        liveViewSink.reset(removingDisplayedImage: true)
        liveViewState = .idle
        if resetTargets {
            pendingLiveViewTargetsRequestID = nil
            liveViewTargets = []
            liveViewTargetsError = nil
        }
    }

    func handleLiveViewTargetsResponse(requestID: String, targets: [PadLiveViewTargetItem]) {
        guard let expected = pendingLiveViewTargetsRequestID, expected == requestID else {
            return
        }
        pendingLiveViewTargetsRequestID = nil
        liveViewTargetsError = nil
        liveViewTargets = targets
    }

    func handleLiveViewOffer(
        requestID: String,
        streamID: String,
        port: UInt16,
        key: Data,
        metadata: PadLiveViewMetadata,
        sessionID: UUID
    ) {
        guard isConnected, let expected = pendingLiveViewStartRequestID, expected == requestID else {
            _ = sendRaw(.liveViewStop(streamID: streamID), sessionID: sessionID)
            return
        }
        pendingLiveViewStartRequestID = nil
        liveViewReceiver?.stop()
        liveViewReceiver = nil
        liveViewStats = PadLiveViewStats()

        guard key.count == 32,
              port > 0,
              let endpointPort = NWEndpoint.Port(rawValue: port),
              let host = connection?.remoteHost else {
            activeLiveViewStreamID = nil
            lastLiveViewMetadata = nil
            liveViewSink.reset(removingDisplayedImage: true)
            liveViewState = .error("Mac 返回的画面通道参数无效")
            _ = sendRaw(.liveViewStop(streamID: streamID), sessionID: sessionID)
            return
        }

        activeLiveViewStreamID = streamID
        lastLiveViewMetadata = metadata
        let sinkGeneration = liveViewSink.beginStream()
        liveViewState = metadata.status == .pausedMinimized || metadata.status == .targetUnavailable
            ? .paused(metadata)
            : .connecting

        let receiver = liveViewReceiverFactory(
            streamID,
            host,
            endpointPort,
            key,
            liveViewSink,
            sinkGeneration,
            linkInfo?.medium.requiresPeerToPeer ?? false,
            { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self,
                          self.activeSessionID == sessionID,
                          self.activeLiveViewStreamID == streamID,
                          let meta = self.lastLiveViewMetadata,
                          meta.status == .streaming else {
                        return
                    }
                    self.liveViewState = .streaming(meta)
                }
            },
            { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.activeSessionID == sessionID, self.activeLiveViewStreamID == streamID else { return }
                    self.requestLiveViewKeyframe()
                }
            },
            { [weak self] stats in
                Task { @MainActor [weak self] in
                    guard let self, self.activeSessionID == sessionID, self.activeLiveViewStreamID == streamID else { return }
                    self.liveViewStats = stats
                }
            },
            { [weak self] message in
                Task { @MainActor [weak self] in
                    guard let self, self.activeSessionID == sessionID, self.activeLiveViewStreamID == streamID else { return }
                    self.liveViewReceiver = nil
                    self.activeLiveViewStreamID = nil
                    self.lastLiveViewMetadata = nil
                    self.liveViewStats = PadLiveViewStats()
                    self.liveViewSink.reset(removingDisplayedImage: true)
                    self.liveViewState = .error(message ?? "画面连接已断开")
                    _ = self.sendRaw(.liveViewStop(streamID: streamID), sessionID: sessionID)
                }
            }
        )
        liveViewReceiver = receiver
        receiver.start()
    }

    func handleLiveViewState(metadata: PadLiveViewMetadata) {
        guard activeLiveViewStreamID == metadata.streamID else { return }
        lastLiveViewMetadata = metadata
        switch metadata.status {
        case .starting:
            liveViewState = .connecting
        case .streaming:
            liveViewState = .streaming(metadata)
        case .pausedMinimized, .targetUnavailable:
            // Flush displayed image without invalidating receiver generation so resume keeps working.
            liveViewSink.flush(removingDisplayedImage: true)
            liveViewState = .paused(metadata)
        case .stopped:
            teardownLiveViewLocal(resetTargets: false)
            liveViewState = .idle
        }
    }

    func handleLiveViewError(
        requestID: String?,
        streamID: String?,
        reason: PadLiveViewFailureReason,
        message: String
    ) {
        if let requestID, requestID == pendingLiveViewTargetsRequestID {
            pendingLiveViewTargetsRequestID = nil
            liveViewTargetsError = message
            if activeLiveViewStreamID == nil && pendingLiveViewStartRequestID == nil && reason == .permissionDenied {
                liveViewState = .permissionDenied(message)
            }
            return
        }
        if let requestID {
            guard let expected = pendingLiveViewStartRequestID, requestID == expected else {
                return
            }
            pendingLiveViewStartRequestID = nil
        } else {
            guard streamID == nil || streamID == activeLiveViewStreamID else {
                return
            }
        }
        liveViewReceiver?.stop()
        liveViewReceiver = nil
        activeLiveViewStreamID = nil
        lastLiveViewMetadata = nil
        liveViewStats = PadLiveViewStats()
        liveViewSink.reset(removingDisplayedImage: true)
        liveViewState = reason == .permissionDenied ? .permissionDenied(message) : .error(message)
    }
}
