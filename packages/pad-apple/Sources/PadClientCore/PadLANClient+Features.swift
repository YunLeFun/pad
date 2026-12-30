import Foundation
import PadMotionTransport
import PadProtocol

extension PadLANClient {
    // MARK: - Phone Microphone

    public var voiceShortcutLabel: String {
        guard let voiceInput else { return "F6" }
        return voiceInput.shortcut ?? "待配置"
    }

    /// Finish the current session before applying the preference for the next one.
    public func usesPhoneMicrophone(preferred: Bool) -> Bool {
        phoneMicrophoneActive || (preferred && !voiceInputActive)
    }

    public func togglePhoneMicrophone() {
        if phoneMicrophoneActive { stopPhoneMicrophone(); return }
        guard isConnected, pendingApprovalRequest == nil else { return }
        if voiceInputActive {
            _ = send(.voiceTrigger)
            return
        }
        #if os(iOS)
        guard supportsPhoneMicrophone else {
            microphoneError = voiceInput == nil
                ? "请更新 Mac 端云板后再使用 iPhone 麦克风。"
                : "请在 Mac 云板的「语音配置」中设置豆包输入法或微信输入法的快捷键。"
            return
        }
        microphoneError = nil
        let id = UUID()
        microphoneID = id
        microphoneTimer = Task { [weak self] in
            let allowed = await PhoneCapture.permission()
            guard self?.microphoneID == id else { return }
            guard allowed else {
                self?.microphoneError = "请在 iPhone 设置中允许云板使用麦克风。"
                self?.stopPhoneMicrophone(notify: false)
                return
            }
            let wire = MicrophoneWire()
            self?.microphoneWire = wire
            _ = self?.send(.microphoneStart(id: id, publicKey: wire.publicKey))
            try? await Task.sleep(for: .seconds(8))
            guard self?.microphoneID == id else { return }
            guard self?.phoneMicrophoneRecording == false else { return }
            self?.microphoneError = "麦克风连接超时，请重试。"
            self?.stopPhoneMicrophone()
        }
        #endif
    }

    public func stopPhoneMicrophone(notify: Bool = true) {
        guard let id = microphoneID else { return }
        microphoneID = nil
        phoneMicrophoneRecording = false
        pendingAudioPackets = 0
        microphoneTimer?.cancel()
        microphoneChannel = nil
        microphoneWire = nil
        #if os(iOS)
        capture.stop()
        #endif
        if notify && isConnected { _ = send(.microphoneStop(id: id, error: nil)) }
    }

    func handleMicrophoneReady(id: UUID, peer: Data) {
        #if os(iOS)
        guard microphoneID == id, microphoneChannel == nil, let microphoneWire else { return }
        do {
            microphoneChannel = try microphoneWire.channel(peer: peer, id: id)
            try capture.start { [weak self] pcm in
                Task { @MainActor in
                    guard let self, self.microphoneID == id else { return }
                    guard self.pendingAudioPackets < 6, let pcm, let packet = try? self.microphoneChannel?.seal(pcm),
                          self.send(.microphoneAudio(id: id, packet: packet)) else {
                        self.microphoneError = "无法传输麦克风音频。"
                        self.stopPhoneMicrophone()
                        return
                    }
                }
            }
            phoneMicrophoneRecording = true
            microphoneTimer?.cancel()
            microphoneTimer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(300))
                guard !Task.isCancelled, self?.microphoneID == id else { return }
                self?.microphoneError = "本次收音已达 5 分钟，请重新开始。"
                self?.stopPhoneMicrophone()
            }
        } catch {
            microphoneError = "无法启动 iPhone 麦克风，请检查音频设备。"
            stopPhoneMicrophone()
        }
        #endif
    }

    // MARK: - Dialog Prompts & Codex Browser

    public func ignoreDialog(_ id: UUID) {
        guard dialogPrompt?.id == id else { return }
        ignoredDialog = id
        dialogPrompt = nil
    }

    public func observeDialogs(session: UUID) async {
        guard session == activeSessionID else { return }
        let observer = UUID()
        dialogObserver = observer
        defer {
            if dialogObserver == observer {
                dialogObserver = nil
                dialogRequest = nil
                dialogPrompt = nil
            }
        }
        while !Task.isCancelled, session == activeSessionID, isConnected, supportsDialogPrompts,
              dialogObserver == observer, pendingApprovalRequest == nil {
            if dialogRequest != nil { dialogPrompt = nil }
            let request = UUID()
            dialogRequest = request
            _ = sendRaw(.dialogProbe(request: request), sessionID: session)
            do { try await Task.sleep(for: .milliseconds(1500)) } catch { break }
        }
    }

    public func observeCodexSelection(session: UUID) async {
        guard session == activeSessionID else { return }
        defer { if session == activeSessionID { codexBrowser.clearSelection() } }
        while !Task.isCancelled, session == activeSessionID, isConnected, supportsCodexSelection,
              hostFrontmostBundleID == PadAppProfile.codexBundleID, pendingApprovalRequest == nil {
            if let token = codexBrowser.beginSelection() {
                _ = sendRaw(.codexSelectionRequest(request: token), sessionID: session)
            }
            do { try await Task.sleep(for: .milliseconds(1250)) } catch { break }
        }
    }

    func sendProjectPage(_ command: PadCommand?, session: UUID) {
        guard let command else { return }
        if !sendRaw(command, sessionID: session) {
            codexBrowser.endProject("无法加载项目会话，请检查连接。")
        }
    }

    func loadCurrentProject(session: UUID, refresh: Bool = false) {
        guard isConnected, activeSessionID == session, hostFrontmostBundleID == PadAppProfile.codexBundleID,
              pendingApprovalRequest == nil else { return }
        if supportsCodexSelection {
            sendProjectPage(codexBrowser.beginProject(refresh: refresh), session: session)
        }
        if !refresh { loadNavigationPage(session: session) }
    }

    func loadNavigationPage(session: UUID) {
        guard session == activeSessionID, isConnected, supportsCodexThreads,
              hostFrontmostBundleID == PadAppProfile.codexBundleID, pendingApprovalRequest == nil else { return }
        // Older hosts only support global pages, so read through the previous project's tail.
        if codexBrowser.needsNavigationPage || (!supportsCodexSelection && codexBrowser.previousProjectToLoad != nil) {
            sendCodexList(session: session, more: codexBrowser.hasMore, refreshProject: false)
        } else if supportsCodexSelection {
            sendProjectPage(codexBrowser.beginPreviousProject(), session: session)
        }
    }

    public func requestCodexThreads(session: UUID, more: Bool = false) {
        sendCodexList(session: session, more: more, refreshProject: !more)
    }

    private func sendCodexList(session: UUID, more: Bool, refreshProject: Bool) {
        guard session == activeSessionID, supportsCodexThreads, isConnected,
              pendingApprovalRequest == nil, let id = codexBrowser.begin(more: more) else { return }
        if refreshProject { loadCurrentProject(session: session, refresh: true) }
        if !sendRaw(.codexList(request: id, more: more), sessionID: session) {
            codexBrowser.finish("无法加载会话，请检查连接。")
        }
    }

    public func openCodexThread(_ thread: PadCodexThread, session: UUID) {
        guard session == activeSessionID, supportsCodexThreads, isConnected,
              pendingApprovalRequest == nil, let id = codexBrowser.begin(target: thread) else { return }
        if !sendRaw(.codexOpen(request: id, thread: thread.id), sessionID: session) {
            codexBrowser.finish("无法打开会话，请检查连接。")
        }
    }

    /// Reject stale selections if the session or foreground application changed.
    public func sendCodexNavigation(_ shortcut: PadShortcut, sessionID: UUID) -> Bool {
        guard activeSessionID == sessionID, pendingApprovalRequest == nil,
              PadAppProfile.resolve(frontmostAppName: hostFrontmostApp,
                                    bundleIdentifier: hostFrontmostBundleID).kind == .codex,
              let command = shortcut.command(extendedKeys: supportsExtendedKeys) else { return false }
        return send(command)
    }

    public func supportsKeyCode(in command: PadCommand) -> Bool {
        switch command {
        case .codexArchive: return supportsCodexArchive
        case .sleepDisplay, .sleepMac: return supportsSleepControl && pendingApprovalRequest == nil
        case .wakeDisplay: return supportsWakeDisplay && pendingApprovalRequest == nil
        case .reminderPair, .reminderStop: return supportsBluetoothReminders
        case .dialogProbe, .dialogReply: return supportsDialogPrompts
        case .smartAction: return supportsSmartAction
        case .focusCodexComposer: return supportsComposerFocus
        case let .keyTap(key, _, _), let .keyState(key, _, _), let .modifierTap(key):
            return supportsBracketKeys || (key != .leftBracket && key != .rightBracket)
        default: return true
        }
    }

    @discardableResult
    public func send(_ command: PadCommand) -> Bool {
        guard supportsKeyCode(in: command) else { return false }
        if command == .sleepMac || command == .sleepDisplay || command == .voiceTrigger { smartActionError = nil }
        guard isConnected, let sessionID = activeSessionID else {
            return false
        }
        if case let .codexArchive(request, thread) = command {
            guard pendingApprovalRequest == nil, codexBrowser.beginArchive(request, thread: thread) else { return false }
            guard sendRaw(command, sessionID: sessionID) else {
                codexBrowser.archived(request, error: "无法发送归档请求，请检查连接。")
                return false
            }
            return true
        }
        if case let .dialogReply(id, action) = command {
            guard let prompt = dialogPrompt, prompt.id == id, prompt.bundleID == hostFrontmostBundleID,
                  prompt.label(for: action) != nil, pendingApprovalRequest == nil else { return false }
            smartActionError = nil
            guard sendRaw(command, sessionID: sessionID) else { return false }
            ignoreDialog(id)
            return true
        }
        if case .smartAction(_, let target) = command {
            guard target == hostFrontmostBundleID, pendingApprovalRequest == nil else { return false }
            smartActionError = nil
        }
        if command == .focusCodexComposer { composerFocusFailed = false }
        if motionSender?.send(command) == true { return true }
        if case let .pointerDelta(dx, dy) = command {
            guard dx.isFinite, dy.isFinite else { return false }
            // Send the leading sample immediately. Only accumulate while the local
            // transport is busy, without a timer or a round trip to the host.
            if outstandingMoves > 0 {
                if let pending = pendingMove {
                    let x = pending.dx + dx
                    let y = pending.dy + dy
                    if pending.dx * dx >= 0, pending.dy * dy >= 0, x.isFinite, y.isFinite {
                        pendingMove = (x, y)
                        return true
                    }
                    flushPendingMove(sessionID: sessionID)
                }
                pendingMove = (dx, dy)
                return true
            }
        }
        return sendRaw(command, sessionID: sessionID)
    }

    // MARK: - Text, Image & File Paste

    /// Sends text with an application-level request ID and invokes `completion` only after
    /// the host returns `.pasteResult`, the transport fails, or the acknowledgement times out.
    public func sendPasteText(
        requestID: String,
        sessionID: UUID,
        text: String,
        pressReturnAfter: Bool,
        completion: @escaping @MainActor (Bool, String?) -> Void
    ) {
        sendPaste(.pasteText(requestID: requestID, text: text, pressReturnAfter: pressReturnAfter),
                  requestID: requestID, sessionID: sessionID, completion: completion)
    }

    public func sendPasteFile(name: String, data: Data, sessionID: UUID, targetBundleID: String,
                              progress: @escaping @MainActor (Double) -> Void,
                              completion: @escaping @MainActor (Bool, String?) -> Void) {
        let transfer = UUID()
        func sendChunk(at offset: Int) {
            guard supportsFilePaste, pendingApprovalRequest == nil,
                  hostFrontmostBundleID == targetBundleID, !targetBundleID.isEmpty,
                  PadFileChunk.validName(name), (1...PadFileChunk.maxBytes).contains(data.count) else {
                completion(false, "请检查文件、Mac 连接和当前应用")
                return
            }
            let end = min(data.count, offset + PadFileChunk.chunkBytes)
            let chunk = PadFileChunk(transferID: transfer, name: name, target: targetBundleID,
                                     total: data.count, offset: offset, data: data.subdata(in: offset..<end))
            let id = UUID().uuidString
            sendPaste(.pasteFile(requestID: id, chunk: chunk), requestID: id, sessionID: sessionID) { ok, message in
                guard ok else { completion(false, message); return }
                progress(Double(end) / Double(data.count))
                if end == data.count { completion(true, message) }
                else { sendChunk(at: end) }
            }
        }
        sendChunk(at: 0)
    }

    public func sendPasteImage(data: Data, sessionID: UUID, targetBundleID: String,
                               completion: @escaping @MainActor (Bool, String?) -> Void) {
        guard supportsImagePaste, pendingApprovalRequest == nil,
              hostFrontmostBundleID == targetBundleID, !targetBundleID.isEmpty,
              !data.isEmpty, data.count <= PadServiceConstants.maxImageBytes else {
            completion(false, "请检查图片、Mac 连接和当前应用")
            return
        }
        let id = UUID().uuidString
        sendPaste(.pasteImage(requestID: id, data: data, targetBundleID: targetBundleID),
                  requestID: id, sessionID: sessionID, completion: completion)
    }

    private func sendPaste(_ command: PadCommand, requestID: String, sessionID: UUID,
                           completion: @escaping @MainActor (Bool, String?) -> Void) {
        guard isConnected, activeSessionID == sessionID, let transport = connection else {
            completion(false, "未连接 Mac，草稿已保留")
            return
        }
        flushPendingMove(sessionID: sessionID)
        let payload: Data
        do {
            payload = try encodeOrderedCommand(command)
        } catch {
            completion(false, "内容过大或编码失败，草稿已保留")
            return
        }

        let timeout = pasteAckTimeout
        let timeoutTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: timeout)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.finishPendingPaste(
                requestID: requestID,
                sessionID: sessionID,
                ok: false,
                message: "等待 Mac 确认超时，草稿已保留"
            )
        }

        pendingPasteRequests[requestID] = PendingPasteRequest(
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

    func finishPendingPaste(requestID: String, sessionID: UUID, ok: Bool, message: String?) {
        guard let pending = pendingPasteRequests[requestID], pending.sessionID == sessionID else {
            return
        }
        pendingPasteRequests.removeValue(forKey: requestID)
        pending.timeoutTask.cancel()
        pending.completion(ok, message)
    }

    func failPendingPastes(for sessionID: UUID, message: String) {
        let matchingIDs = pendingPasteRequests.compactMap { id, pending in
            pending.sessionID == sessionID ? id : nil
        }
        for id in matchingIDs {
            guard let pending = pendingPasteRequests.removeValue(forKey: id) else { continue }
            pending.timeoutTask.cancel()
            pending.completion(false, message)
        }
    }

    // MARK: - App Switcher & Approval

    @discardableResult
    public func requestRunningApps() -> Bool {
        guard isConnected, let sessionID = activeSessionID, supportsAppSwitcher else { return false }
        let requestID = UUID().uuidString
        pendingRunningAppsRequestID = requestID
        isLoadingRunningApps = true
        guard sendRaw(.runningAppsRequest(requestID: requestID), sessionID: sessionID) else {
            pendingRunningAppsRequestID = nil
            isLoadingRunningApps = false
            return false
        }
        return true
    }

    @discardableResult
    public func activateApp(bundleIdentifier: String) -> Bool {
        let trimmed = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, isConnected, let sessionID = activeSessionID, supportsAppSwitcher else {
            return false
        }
        return sendRaw(.activateApp(bundleIdentifier: trimmed), sessionID: sessionID)
    }

    func handleRunningAppsResponse(requestID: String, apps: [PadRunningApp]) {
        guard let expected = pendingRunningAppsRequestID, expected == requestID else {
            return
        }
        pendingRunningAppsRequestID = nil
        isLoadingRunningApps = false
        runningApps = apps.map { app in
            PadRunningApp(
                bundleIdentifier: app.bundleIdentifier,
                name: app.name,
                isFrontmost: app.isFrontmost,
                isHidden: app.isHidden,
                iconPNG: app.iconPNG.flatMap { $0.count <= 16_384 ? $0 : nil }
            )
        }
    }

    public func respondToApproval(
        requestID: String,
        approved: Bool,
        authenticatedWithBiometrics: Bool,
        message: String? = nil
    ) {
        guard let pending = pendingApprovalRequest,
              pending.id == requestID else {
            return
        }
        pendingApprovalRequest = nil
        guard activeSessionID == pending.sessionID, isConnected else {
            return
        }
        _ = sendRaw(
            .approvalResponse(
                requestID: requestID,
                approved: approved,
                authenticatedWithBiometrics: authenticatedWithBiometrics,
                message: message
            ),
            sessionID: pending.sessionID
        )
    }

    // MARK: - On-Demand Focus Navigation

    public func startFocusNavigation() {
        guard isConnected, supportsFocusNavigation else { return }
        _ = send(.focusNavStart)
    }

    public func stopFocusNavigation() {
        focusNavState = .inactive
        guard isConnected, supportsFocusNavigation else { return }
        _ = send(.focusNavStop)
    }

    public func refreshFocusNavigation() {
        guard isConnected, supportsFocusNavigation else { return }
        _ = send(.focusNavRefresh)
    }

    public func moveFocus(_ direction: PadFocusDirection) {
        guard isConnected, supportsFocusNavigation else { return }
        _ = send(.focusNavMove(direction: direction))
    }

    public func jumpFocusToInput() {
        guard isConnected, supportsFocusNavigation else { return }
        _ = send(.focusNavJumpToInput)
    }

    public func activateFocusedElement() {
        guard isConnected, supportsFocusNavigation else { return }
        _ = send(.focusNavActivate)
    }

    #if DEBUG
    /// Populates a purely local preview connection state for Simulator screenshot capture.
    public func applyPreviewState(
        hostName: String,
        appName: String,
        bundleIdentifier: String?,
        iconPNG: Data?,
        supportsExtendedKeys: Bool = true,
        supportsScreenCapture: Bool = true,
        supportsLiveView: Bool = true,
        voiceInput: PadVoiceInput? = nil
    ) {
        stopBrowsing()
        cancelScheduledReconnect()
        userDisconnected = true
        suppressAutoReconnect = true
        activeSessionID = UUID()
        connectionState = .connected(hostName: hostName)
        lastConnectedHostName = hostName
        hostFrontmostApp = appName
        hostFrontmostBundleID = bundleIdentifier
        hostAppIcon = iconPNG
        self.supportsExtendedKeys = supportsExtendedKeys
        self.supportsScreenCapture = supportsScreenCapture
        self.supportsLiveView = supportsLiveView
        self.voiceInput = voiceInput
        self.supportsPhoneMicrophone = voiceInput?.shortcut != nil
        self.supportsAppSwitcher = true
        self.supportsMediaKeys = true
        self.supportsImagePaste = true
        pendingApprovalRequest = nil
        connectionIssue = nil
        discoveryIssue = nil
    }
    #endif
}
