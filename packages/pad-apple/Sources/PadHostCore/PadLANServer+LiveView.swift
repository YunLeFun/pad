#if os(macOS)
import CoreGraphics
import Foundation
import PadProtocol

extension PadLANServer {
    // MARK: - On-Demand Live View

    /// Stops any active live-view stream (e.g. triggered from the Mac menu bar) and notifies the client.
    public func stopLiveView() {
        clearActiveLiveView(notifyClient: true)
    }

    func renewLiveViewHeldButtonLease(for sessionID: UUID, streamID: String) {
        let delay = heldButtonLeaseDuration
        liveViewHeldButtonLeaseTask?.cancel()
        liveViewHeldButtonLeaseTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard let self,
                  !Task.isCancelled,
                  self.authorizedSessionID == sessionID,
                  self.activeLiveView?.streamID == streamID,
                  self.isLiveViewMouseButtonHeld else {
                return
            }
            self.isLiveViewMouseButtonHeld = false
            self.liveViewHeldButtonLeaseTask = nil
            self.releaseTransientInputState()
        }
    }

    func clearActiveLiveView(for sessionID: UUID? = nil, notifyClient: Bool) {
        if sessionID == nil || pendingLiveViewStartSessionID == sessionID {
            liveViewGeneration &+= 1
            pendingLiveViewStartTask?.cancel()
            pendingLiveViewStartTask = nil
            pendingLiveViewStartSessionID = nil
        }

        let current = activeLiveView
        let belongsToSession = current != nil && (sessionID == nil || current?.sessionID == sessionID)

        if isLiveViewMouseButtonHeld && (sessionID == nil || belongsToSession) {
            liveViewHeldButtonLeaseTask?.cancel()
            liveViewHeldButtonLeaseTask = nil
            isLiveViewMouseButtonHeld = false
            releaseTransientInputState()
        }

        guard let current, belongsToSession else {
            if sessionID == nil, (isLiveViewActive || liveViewTargetTitle != nil) {
                isLiveViewActive = false
                liveViewTargetTitle = nil
            }
            return
        }
        activeLiveView = nil
        isLiveViewActive = false
        liveViewTargetTitle = nil
        let snapshot = current.session.currentSnapshot
        current.session.stop()
        if notifyClient,
           let target = sessions[current.sessionID],
           case .authorized = target.authState {
            let stoppedMeta = PadLiveViewMetadata(
                streamID: snapshot.metadata.streamID,
                target: snapshot.metadata.target,
                resolvedTitle: snapshot.metadata.resolvedTitle,
                resolvedBundleID: snapshot.metadata.resolvedBundleID,
                resolvedWindowID: snapshot.metadata.resolvedWindowID,
                resolvedDisplayID: snapshot.metadata.resolvedDisplayID,
                sourcePixelWidth: snapshot.metadata.sourcePixelWidth,
                sourcePixelHeight: snapshot.metadata.sourcePixelHeight,
                status: .stopped,
                statusMessage: "Mac 端已停止看屏"
            )
            send(.liveViewState(metadata: stoppedMeta), to: target)
        }
    }

    func handleLiveViewTargetsRequest(requestID: String, session: ClientSession) {
        let sessionID = session.id
        let provider = liveViewProvider
        guard provider.hasScreenCapturePermission else {
            send(
                .liveViewError(
                    requestID: requestID,
                    streamID: nil,
                    reason: .permissionDenied,
                    message: "Mac 未授予屏幕录制权限"
                ),
                to: session
            )
            return
        }
        Task { @MainActor [weak self] in
            do {
                let targets = try await provider.listTargets()
                guard let self,
                      self.authorizedSessionID == sessionID,
                      let target = self.sessions[sessionID],
                      case .authorized = target.authState else {
                    return
                }
                self.send(.liveViewTargetsResponse(requestID: requestID, targets: targets), to: target)
            } catch let error as PadLiveViewProviderError {
                guard let self,
                      self.authorizedSessionID == sessionID,
                      let target = self.sessions[sessionID],
                      case .authorized = target.authState else {
                    return
                }
                self.send(
                    .liveViewError(requestID: requestID, streamID: nil, reason: error.reason, message: error.userMessage),
                    to: target
                )
            } catch {
                guard let self,
                      self.authorizedSessionID == sessionID,
                      let target = self.sessions[sessionID],
                      case .authorized = target.authState else {
                    return
                }
                self.send(
                    .liveViewError(
                        requestID: requestID,
                        streamID: nil,
                        reason: .streamFailed,
                        message: "获取应用列表失败：\(error.localizedDescription)"
                    ),
                    to: target
                )
            }
        }
    }

    func handleLiveViewStart(
        requestID: String,
        config: PadLiveViewConfig,
        requestPermissionPrompt: Bool,
        session: ClientSession
    ) {
        let sessionID = session.id
        let provider = liveViewProvider
        if !provider.hasScreenCapturePermission {
            if requestPermissionPrompt {
                _ = provider.requestScreenCapturePermission()
            }
            if !provider.hasScreenCapturePermission {
                if requestPermissionPrompt {
                    onScreenCapturePermissionRequested?()
                }
                send(
                    .liveViewError(
                        requestID: requestID,
                        streamID: nil,
                        reason: .permissionDenied,
                        message: "Mac 未授予屏幕录制权限"
                    ),
                    to: session
                )
                return
            }
        }

        clearActiveLiveView(notifyClient: false)
        let generation = liveViewGeneration
        let streamID = UUID().uuidString
        let sanitized = config.sanitized()
        pendingLiveViewStartSessionID = sessionID

        let includePeerToPeer = session.transport.linkInfo?.medium.requiresPeerToPeer ?? false
        let task = Task { @MainActor [weak self] in
            do {
                let liveSession = try await provider.startLiveView(
                    streamID: streamID,
                    config: sanitized,
                    includePeerToPeer: includePeerToPeer
                ) { [weak self] event in
                    Task { @MainActor [weak self] in
                        self?.handleLiveViewEvent(event, streamID: streamID, sessionID: sessionID)
                    }
                }

                guard let self,
                      !Task.isCancelled,
                      self.liveViewGeneration == generation,
                      self.authorizedSessionID == sessionID,
                      let target = self.sessions[sessionID],
                      case .authorized = target.authState else {
                    liveSession.stop()
                    return
                }

                self.pendingLiveViewStartTask = nil
                self.pendingLiveViewStartSessionID = nil
                let snapshot = liveSession.currentSnapshot
                self.activeLiveView = ActiveLiveView(
                    streamID: streamID,
                    sessionID: sessionID,
                    session: liveSession
                )
                self.isLiveViewActive = true
                self.liveViewTargetTitle = snapshot.metadata.resolvedTitle
                self.send(
                    .liveViewOffer(
                        requestID: requestID,
                        streamID: streamID,
                        port: liveSession.port,
                        key: liveSession.key,
                        metadata: snapshot.metadata
                    ),
                    to: target
                )
            } catch let error as PadLiveViewProviderError {
                guard let self,
                      !Task.isCancelled,
                      self.liveViewGeneration == generation,
                      self.authorizedSessionID == sessionID,
                      let target = self.sessions[sessionID],
                      case .authorized = target.authState else {
                    return
                }
                self.pendingLiveViewStartTask = nil
                self.pendingLiveViewStartSessionID = nil
                self.send(
                    .liveViewError(requestID: requestID, streamID: streamID, reason: error.reason, message: error.userMessage),
                    to: target
                )
            } catch {
                guard let self,
                      !Task.isCancelled,
                      self.liveViewGeneration == generation,
                      self.authorizedSessionID == sessionID,
                      let target = self.sessions[sessionID],
                      case .authorized = target.authState else {
                    return
                }
                self.pendingLiveViewStartTask = nil
                self.pendingLiveViewStartSessionID = nil
                self.send(
                    .liveViewError(
                        requestID: requestID,
                        streamID: streamID,
                        reason: .streamFailed,
                        message: "启动看屏失败：\(error.localizedDescription)"
                    ),
                    to: target
                )
            }
        }
        pendingLiveViewStartTask = task
    }

    private func handleLiveViewEvent(_ event: PadLiveViewHostEvent, streamID: String, sessionID: UUID) {
        guard let active = activeLiveView,
              active.streamID == streamID,
              active.sessionID == sessionID else {
            return
        }
        switch event {
        case let .metadataUpdated(snapshot):
            liveViewTargetTitle = snapshot.metadata.resolvedTitle
            if let target = sessions[sessionID], case .authorized = target.authState {
                send(.liveViewState(metadata: snapshot.metadata), to: target)
            }
        case let .failed(reason, message):
            activeLiveView = nil
            isLiveViewActive = false
            liveViewTargetTitle = nil
            if isLiveViewMouseButtonHeld {
                liveViewHeldButtonLeaseTask?.cancel()
                liveViewHeldButtonLeaseTask = nil
                isLiveViewMouseButtonHeld = false
                releaseTransientInputState()
            }
            if let target = sessions[sessionID], case .authorized = target.authState {
                send(.liveViewError(requestID: nil, streamID: streamID, reason: reason, message: message), to: target)
            }
        case .stopped:
            activeLiveView = nil
            isLiveViewActive = false
            liveViewTargetTitle = nil
            if isLiveViewMouseButtonHeld {
                liveViewHeldButtonLeaseTask?.cancel()
                liveViewHeldButtonLeaseTask = nil
                isLiveViewMouseButtonHeld = false
                releaseTransientInputState()
            }
        }
    }

    func handleLiveViewUpdate(streamID: String, config: PadLiveViewConfig, session: ClientSession) {
        guard let active = activeLiveView,
              active.streamID == streamID,
              active.sessionID == session.id else {
            return
        }
        if isLiveViewMouseButtonHeld {
            liveViewHeldButtonLeaseTask?.cancel()
            liveViewHeldButtonLeaseTask = nil
            isLiveViewMouseButtonHeld = false
            releaseTransientInputState()
        }
        let sanitized = config.sanitized()
        let liveSession = active.session
        Task {
            await liveSession.update(config: sanitized)
        }
    }

    private func mappedLiveViewTarget(_ point: PadNormalizedPoint, for active: ActiveLiveView) -> (CGPoint, String?, UInt32?)? {
        let snapshot = active.session.currentSnapshot
        guard snapshot.metadata.status == .streaming else { return nil }
        let frame = snapshot.globalFrame
        guard frame.width > 1, frame.height > 1 else { return nil }
        let clamped = point.clamped()
        let globalPoint = CGPoint(
            x: frame.minX + CGFloat(clamped.x) * frame.width,
            y: frame.minY + CGFloat(clamped.y) * frame.height
        )
        return (globalPoint, snapshot.metadata.resolvedBundleID, snapshot.metadata.resolvedWindowID)
    }

    func handleLiveViewPointer(
        streamID: String,
        point: PadNormalizedPoint,
        action: PadLiveViewPointerAction,
        session: ClientSession
    ) {
        guard let active = activeLiveView,
              active.streamID == streamID,
              active.sessionID == session.id,
              let (globalPoint, bundleID, windowID) = mappedLiveViewTarget(point, for: active) else {
            return
        }
        switch action {
        case .leftDown:
            isLiveViewMouseButtonHeld = true
            renewLiveViewHeldButtonLease(for: session.id, streamID: streamID)
        case .leftDrag:
            if isLiveViewMouseButtonHeld {
                renewLiveViewHeldButtonLease(for: session.id, streamID: streamID)
            }
        case .leftUp:
            liveViewHeldButtonLeaseTask?.cancel()
            liveViewHeldButtonLeaseTask = nil
            isLiveViewMouseButtonHeld = false
        default:
            break
        }
        let executor = self.executor
        commandScheduler {
            executor.liveViewPointer(at: globalPoint, action: action, targetBundleID: bundleID, targetWindowID: windowID)
        }
    }

    func handleLiveViewScroll(
        streamID: String,
        point: PadNormalizedPoint,
        dx: Double,
        dy: Double,
        phase: PadScrollPhase,
        session: ClientSession
    ) {
        guard dx.isFinite, dy.isFinite,
              let active = activeLiveView,
              active.streamID == streamID,
              active.sessionID == session.id,
              let (globalPoint, bundleID, windowID) = mappedLiveViewTarget(point, for: active) else {
            return
        }
        let executor = self.executor
        commandScheduler {
            executor.liveViewScroll(at: globalPoint, dx: dx, dy: dy, phase: phase, targetBundleID: bundleID, targetWindowID: windowID)
        }
    }

    func handleLiveViewActivateTarget(streamID: String, session: ClientSession) {
        guard let active = activeLiveView,
              active.streamID == streamID,
              active.sessionID == session.id else {
            return
        }
        guard let bundleID = active.session.currentSnapshot.metadata.resolvedBundleID else { return }
        let executor = self.executor
        let liveSession = active.session
        commandScheduler {
            let ok = executor.activateApplication(bundleID: bundleID)
            if ok {
                Task {
                    try? await Task.sleep(for: .milliseconds(250))
                    await liveSession.refreshTargetNow()
                }
            }
        }
    }
}
#endif
