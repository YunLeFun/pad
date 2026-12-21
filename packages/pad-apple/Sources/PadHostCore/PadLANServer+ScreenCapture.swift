#if os(macOS)
import Foundation
import PadProtocol

extension PadLANServer {
    // MARK: - Remote Screen Capture

    func clearActiveCapture(for sessionID: UUID? = nil) {
        guard let current = activeCapture else { return }
        if let sessionID, current.sessionID != sessionID { return }
        current.expiryTask.cancel()
        activeCapture = nil
    }

    func handleScreenCaptureRequest(
        requestID: String,
        displayID: UInt32?,
        requestPermissionPrompt: Bool,
        session: ClientSession
    ) {
        let sessionID = session.id
        let provider = screenCaptureProvider

        if !provider.hasScreenCapturePermission {
            if requestPermissionPrompt {
                _ = provider.requestScreenCapturePermission()
            }
            if !provider.hasScreenCapturePermission {
                if requestPermissionPrompt {
                    onScreenCapturePermissionRequested?()
                }
                send(
                    .screenCaptureError(
                        requestID: requestID,
                        reason: .permissionDenied,
                        message: "Mac 未授予屏幕录制权限"
                    ),
                    to: session
                )
                return
            }
        }

        Task { @MainActor [weak self] in
            do {
                let captured = try await provider.captureScreen(preferredDisplayID: displayID)
                let imageBox = CGImageBox(captured.fullImage)
                let preview = await Task.detached(priority: .userInitiated) {
                    PadScreenCaptureProcessor.encodePreviewJPEG(from: imageBox.image)
                }.value

                guard let self,
                      self.authorizedSessionID == sessionID,
                      let target = self.sessions[sessionID],
                      case .authorized = target.authState else {
                    return
                }

                guard let preview else {
                    self.send(
                        .screenCaptureError(
                            requestID: requestID,
                            reason: .captureFailed,
                            message: "生成截屏预览失败，请重试"
                        ),
                        to: target
                    )
                    return
                }

                let captureID = UUID().uuidString
                self.clearActiveCapture()
                let expiryTask = Task { @MainActor [weak self] in
                    do {
                        try await Task.sleep(for: .seconds(180))
                    } catch {
                        return
                    }
                    guard let self, !Task.isCancelled, self.activeCapture?.captureID == captureID else { return }
                    self.clearActiveCapture()
                }
                self.activeCapture = ActiveCapture(
                    captureID: captureID,
                    sessionID: sessionID,
                    fullImage: captured.fullImage,
                    expiryTask: expiryTask
                )

                self.send(
                    .screenCaptureFrame(
                        requestID: requestID,
                        captureID: captureID,
                        displayID: captured.displayID,
                        displays: captured.displays,
                        pixelWidth: captured.fullImage.width,
                        pixelHeight: captured.fullImage.height,
                        windows: Array(captured.windows.prefix(PadServiceConstants.maxCaptureWindows)),
                        previewJPEG: preview
                    ),
                    to: target
                )
            } catch let error as PadScreenCaptureProviderError {
                guard let self,
                      self.authorizedSessionID == sessionID,
                      let target = self.sessions[sessionID],
                      case .authorized = target.authState else {
                    return
                }
                self.send(
                    .screenCaptureError(requestID: requestID, reason: error.reason, message: error.userMessage),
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
                    .screenCaptureError(
                        requestID: requestID,
                        reason: .captureFailed,
                        message: "截屏失败：\(error.localizedDescription)"
                    ),
                    to: target
                )
            }
        }
    }

    func handleScreenCaptureCommit(
        requestID: String,
        captureID: String,
        cropRect: PadNormalizedRect,
        annotations: [PadCaptureAnnotation],
        action: PadCaptureAction,
        targetBundleID: String?,
        session: ClientSession
    ) {
        let sessionID = session.id
        guard let active = activeCapture, active.captureID == captureID, active.sessionID == sessionID else {
            send(
                .screenCaptureCommitResult(
                    requestID: requestID,
                    ok: false,
                    message: "截屏画面已过期，请重新截取"
                ),
                to: session
            )
            return
        }

        guard cropRect.isValid else {
            send(
                .screenCaptureCommitResult(
                    requestID: requestID,
                    ok: false,
                    message: "选区无效，请重新框选"
                ),
                to: session
            )
            return
        }

        let imageBox = CGImageBox(active.fullImage)
        let executor = self.executor
        let provider = self.screenCaptureProvider

        switch action {
        case .copyToClipboard, .pasteToFrontmostApp:
            commandScheduler { [weak self] in
                guard let rendered = PadScreenCaptureProcessor.cropAndRender(
                    image: imageBox.image,
                    cropRect: cropRect,
                    annotations: annotations
                ), let png = PadScreenCaptureProcessor.encodePNG(from: rendered) else {
                    Task { @MainActor [weak self] in
                        self?.sendCaptureCommitResult(
                            requestID: requestID,
                            sessionID: sessionID,
                            ok: false,
                            message: "裁剪截图失败，请重试"
                        )
                    }
                    return
                }
                let result: PadCommandExecutionResult = switch action {
                case .copyToClipboard:
                    executor.copyPNGToClipboard(png)
                case .pasteToFrontmostApp:
                    executor.pasteCapturedPNG(png, targetBundleID: targetBundleID)
                default:
                    PadCommandExecutionResult(ok: false, message: "不支持的操作")
                }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if !result.ok { self.lastError = result.message }
                    self.sendCaptureCommitResult(
                        requestID: requestID,
                        sessionID: sessionID,
                        ok: result.ok,
                        message: result.message
                    )
                }
            }
        case .ocrCopy, .ocrPaste:
            Task { @MainActor [weak self] in
                let cropped = await Task.detached(priority: .userInitiated) {
                    PadScreenCaptureProcessor.cropAndRender(
                        image: imageBox.image,
                        cropRect: cropRect,
                        annotations: []
                    ).map(CGImageBox.init)
                }.value

                guard let cropped else {
                    self?.sendCaptureCommitResult(
                        requestID: requestID,
                        sessionID: sessionID,
                        ok: false,
                        message: "裁剪文字区域失败，请重试"
                    )
                    return
                }

                let recognizedText: String
                do {
                    recognizedText = try await provider.recognizeText(in: cropped.image)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                } catch {
                    self?.sendCaptureCommitResult(
                        requestID: requestID,
                        sessionID: sessionID,
                        ok: false,
                        message: "文字识别失败：\(error.localizedDescription)"
                    )
                    return
                }

                guard !recognizedText.isEmpty else {
                    self?.sendCaptureCommitResult(
                        requestID: requestID,
                        sessionID: sessionID,
                        ok: false,
                        message: "未识别到文字"
                    )
                    return
                }

                guard let self, self.authorizedSessionID == sessionID else { return }
                self.commandScheduler { [weak self] in
                    let result: PadCommandExecutionResult = switch action {
                    case .ocrCopy:
                        executor.copyTextToClipboard(recognizedText)
                    case .ocrPaste:
                        executor.pasteCapturedText(recognizedText)
                    default:
                        PadCommandExecutionResult(ok: false, message: "不支持的操作")
                    }
                    Task { @MainActor [weak self] in
                        self?.sendCaptureCommitResult(
                            requestID: requestID,
                            sessionID: sessionID,
                            ok: result.ok,
                            message: result.message,
                            extractedText: recognizedText
                        )
                    }
                }
            }
        case .exportToClient:
            Task { @MainActor [weak self] in
                let exported = await Task.detached(priority: .userInitiated) { () -> Data? in
                    guard let rendered = PadScreenCaptureProcessor.cropAndRender(
                        image: imageBox.image,
                        cropRect: cropRect,
                        annotations: annotations
                    ) else {
                        return nil
                    }
                    return PadScreenCaptureProcessor.encodeExportForClient(from: rendered)
                }.value

                guard let self else { return }
                guard let exported else {
                    self.sendCaptureCommitResult(
                        requestID: requestID,
                        sessionID: sessionID,
                        ok: false,
                        message: "导出图片失败或超出大小限制"
                    )
                    return
                }
                self.sendCaptureCommitResult(
                    requestID: requestID,
                    sessionID: sessionID,
                    ok: true,
                    message: nil,
                    exportedImage: exported
                )
            }
        }
    }

    private func sendCaptureCommitResult(
        requestID: String,
        sessionID: UUID,
        ok: Bool,
        message: String?,
        extractedText: String? = nil,
        exportedImage: Data? = nil
    ) {
        guard authorizedSessionID == sessionID,
              let target = sessions[sessionID],
              case .authorized = target.authState else {
            return
        }
        send(
            .screenCaptureCommitResult(
                requestID: requestID,
                ok: ok,
                message: message,
                extractedText: extractedText,
                exportedImage: exportedImage
            ),
            to: target
        )
    }
}
#endif
