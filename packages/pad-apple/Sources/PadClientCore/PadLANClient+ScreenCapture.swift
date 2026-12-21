import Foundation
import PadProtocol

extension PadLANClient {
    // MARK: - Remote Screen Capture

    /// Requests a single frozen screen frame and normalized window list from the paired Mac host.
    public func requestScreenCapture(
        displayID: UInt32? = nil,
        requestPermissionPrompt: Bool = false,
        sessionID: UUID,
        completion: @escaping @MainActor (Result<PadCaptureFramePayload, PadCaptureClientError>) -> Void
    ) {
        guard isConnected, activeSessionID == sessionID, let transport = connection else {
            completion(.failure(.disconnected))
            return
        }
        guard supportsScreenCapture else {
            completion(.failure(.unsupportedHost))
            return
        }
        let requestID = UUID().uuidString
        let command = PadCommand.screenCaptureRequest(
            requestID: requestID,
            displayID: displayID,
            requestPermissionPrompt: requestPermissionPrompt
        )
        flushPendingMove(sessionID: sessionID)
        let payload: Data
        do {
            payload = try encodeOrderedCommand(command)
        } catch {
            completion(.failure(.failed(.captureFailed, "截屏请求编码失败")))
            return
        }
        let timeoutTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(8))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.finishPendingCaptureRequest(
                requestID: requestID,
                sessionID: sessionID,
                result: .failure(.timedOut)
            )
        }
        pendingCaptureRequests[requestID] = PendingCaptureRequest(
            sessionID: sessionID,
            timeoutTask: timeoutTask,
            completion: completion
        )
        transport.send(data: payload) { [weak self] errorMessage in
            guard let errorMessage else { return }
            Task { @MainActor [weak self] in
                guard let self, self.activeSessionID == sessionID else { return }
                self.terminateConnection(
                    reason: .transportLost(errorMessage: errorMessage),
                    expectedSessionID: sessionID
                )
            }
        }
    }

    /// Commits crop coordinates and vector annotations to the Mac host for lossless output or OCR.
    public func commitScreenCapture(
        captureID: String,
        cropRect: PadNormalizedRect,
        annotations: [PadCaptureAnnotation],
        action: PadCaptureAction,
        targetBundleID: String?,
        sessionID: UUID,
        completion: @escaping @MainActor (PadCaptureCommitOutcome) -> Void
    ) {
        guard isConnected, activeSessionID == sessionID, let transport = connection else {
            completion(PadCaptureCommitOutcome(ok: false, message: "未连接 Mac"))
            return
        }
        guard supportsScreenCapture else {
            completion(PadCaptureCommitOutcome(ok: false, message: "Mac 端云板版本较旧"))
            return
        }
        let requestID = UUID().uuidString
        let command = PadCommand.screenCaptureCommit(
            requestID: requestID,
            captureID: captureID,
            cropRect: cropRect,
            annotations: annotations,
            action: action,
            targetBundleID: targetBundleID
        )
        flushPendingMove(sessionID: sessionID)
        let payload: Data
        do {
            payload = try encodeOrderedCommand(command)
        } catch {
            completion(PadCaptureCommitOutcome(ok: false, message: "标注数据过大，请减少笔画后重试"))
            return
        }
        let timeoutTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(10))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.finishPendingCaptureCommit(
                requestID: requestID,
                sessionID: sessionID,
                outcome: PadCaptureCommitOutcome(ok: false, message: "等待 Mac 处理超时")
            )
        }
        pendingCaptureCommits[requestID] = PendingCaptureCommit(
            sessionID: sessionID,
            timeoutTask: timeoutTask,
            completion: completion
        )
        transport.send(data: payload) { [weak self] errorMessage in
            guard let errorMessage else { return }
            Task { @MainActor [weak self] in
                guard let self, self.activeSessionID == sessionID else { return }
                self.terminateConnection(
                    reason: .transportLost(errorMessage: errorMessage),
                    expectedSessionID: sessionID
                )
            }
        }
    }

    /// Tells the Mac host to drop the ephemeral frozen frame from memory immediately.
    public func cancelScreenCapture(captureID: String, sessionID: UUID) {
        guard isConnected, activeSessionID == sessionID else { return }
        _ = sendRaw(.screenCaptureCancel(captureID: captureID), sessionID: sessionID)
    }

    func handleScreenCaptureFrame(
        requestID: String,
        captureID: String,
        displayID: UInt32,
        displays: [PadCaptureDisplay],
        pixelWidth: Int,
        pixelHeight: Int,
        windows: [PadCaptureWindow],
        previewJPEG: Data,
        sessionID: UUID
    ) {
        let payload = PadCaptureFramePayload(
            captureID: captureID,
            displayID: displayID,
            displays: displays,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            windows: windows,
            previewJPEG: previewJPEG
        )
        finishPendingCaptureRequest(requestID: requestID, sessionID: sessionID, result: .success(payload))
    }

    func finishPendingCaptureRequest(
        requestID: String,
        sessionID: UUID,
        result: Result<PadCaptureFramePayload, PadCaptureClientError>
    ) {
        guard let pending = pendingCaptureRequests[requestID], pending.sessionID == sessionID else {
            return
        }
        pendingCaptureRequests.removeValue(forKey: requestID)
        pending.timeoutTask.cancel()
        pending.completion(result)
    }

    func finishPendingCaptureCommit(
        requestID: String,
        sessionID: UUID,
        outcome: PadCaptureCommitOutcome
    ) {
        guard let pending = pendingCaptureCommits[requestID], pending.sessionID == sessionID else {
            return
        }
        pendingCaptureCommits.removeValue(forKey: requestID)
        pending.timeoutTask.cancel()
        pending.completion(outcome)
    }

    func failPendingCaptures(for sessionID: UUID) {
        let reqIDs = pendingCaptureRequests.compactMap { id, pending in
            pending.sessionID == sessionID ? id : nil
        }
        for id in reqIDs {
            guard let pending = pendingCaptureRequests.removeValue(forKey: id) else { continue }
            pending.timeoutTask.cancel()
            pending.completion(.failure(.disconnected))
        }
        let commitIDs = pendingCaptureCommits.compactMap { id, pending in
            pending.sessionID == sessionID ? id : nil
        }
        for id in commitIDs {
            guard let pending = pendingCaptureCommits.removeValue(forKey: id) else { continue }
            pending.timeoutTask.cancel()
            pending.completion(PadCaptureCommitOutcome(ok: false, message: "连接已断开"))
        }
    }
}
