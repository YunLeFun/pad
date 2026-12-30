#if os(macOS)
import Carbon.HIToolbox
import Foundation
import PadProtocol

extension PadLANServer {
    public var canConfigureVoice: Bool { microphone == nil && voiceInputActive != true }

    func restoreVoiceSelection(observe: Bool = true) {
        followsSystemInput = defaults.bool(forKey: MacVoiceConfiguration.followKey)
        if followsSystemInput { reloadVoiceShortcut() }
        guard observe else { return }
        let name = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        inputSourceObserver = DistributedNotificationCenter.default().addObserver(
            forName: name, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.systemInputDidChange()
            }
        }
    }

    func systemInputDidChange() {
        guard followsSystemInput else { return }
        refreshVoiceShortcut()
    }

    public func setFollowsSystemInput(_ enabled: Bool) {
        guard canConfigureVoice, enabled != followsSystemInput else { return }
        // Preserve the original pinned tool even if it was seeded from the current keyboard.
        if enabled && voice.automatic { voice.save(to: defaults) }
        followsSystemInput = enabled
        defaults.set(enabled, forKey: MacVoiceConfiguration.followKey)
        applyVoiceSelection(resolvedVoiceSelection())
        pushHostState()
    }

    private func resolvedVoiceSelection() -> MacVoiceConfiguration {
        if followsSystemInput, let method = currentInputMethod() {
            return MacVoiceConfiguration(method: method,
                manual: MacVoiceConfiguration.manualShortcut(for: method, in: defaults), read: readVoiceShortcut)
        }
        return MacVoiceConfiguration.load(from: defaults, read: readVoiceShortcut)
    }

    private func applyVoiceSelection(_ resolved: MacVoiceConfiguration) {
        let changedMethod = resolved.method != voice.method
        if changedMethod { cancelMicrophoneSetup() }
        voice = resolved
        if changedMethod { monitorVoiceInput(for: authorizedSessionID) }
    }

    public func selectVoiceInputMethod(_ method: MacVoiceInputMethod) {
        configureVoice(method, manual: MacVoiceConfiguration.manualShortcut(for: method, in: defaults))
    }

    public func configureVoice(_ method: MacVoiceInputMethod, manual: MacVoiceShortcut? = nil) {
        guard canConfigureVoice else { return }
        if followsSystemInput {
            followsSystemInput = false
            defaults.set(false, forKey: MacVoiceConfiguration.followKey)
        }
        saveVoiceShortcut(manual, for: method, pinMethod: true)
    }

    /// Change the displayed tool's shortcut without pinning a transient system selection.
    public func updateVoiceShortcut(_ shortcut: MacVoiceShortcut?, for method: MacVoiceInputMethod) {
        guard canConfigureVoice else { return }
        if followsSystemInput { refreshVoiceShortcut() }
        guard method == voice.method else { return }
        saveVoiceShortcut(shortcut, for: method, pinMethod: !followsSystemInput || currentInputMethod() == nil)
    }

    private func saveVoiceShortcut(_ shortcut: MacVoiceShortcut?, for method: MacVoiceInputMethod, pinMethod: Bool) {
        let resolved = MacVoiceConfiguration(method: method, manual: shortcut, read: readVoiceShortcut)
        resolved.save(to: defaults, pinMethod: pinMethod)
        applyVoiceSelection(resolved)
        pushHostState()
    }

    /// Re-read on demand so changing a shortcut does not require restarting or re-pairing.
    public func refreshVoiceShortcut() {
        if reloadVoiceShortcut() { pushHostState() }
    }

    @discardableResult
    func reloadVoiceShortcut() -> Bool {
        guard canConfigureVoice, followsSystemInput || voice.automatic else { return false }
        let resolved = followsSystemInput ? resolvedVoiceSelection()
            : MacVoiceConfiguration(method: voice.method, read: readVoiceShortcut)
        guard resolved != voice else { return false }
        applyVoiceSelection(resolved)
        return true
    }

    func triggerVoice(local: Bool, completion: (@MainActor (PadCommandExecutionResult) -> Void)? = nil) {
        if microphone != nil {
            finishMicrophone()
            completion?(.init(ok: true))
            return
        }
        // Release any silent setup device before the input method opens the Mac microphone.
        cancelMicrophoneSetup()
        retiringMic?.route.close()
        retiringMic = nil
        refreshVoiceShortcut()
        let requester = local ? nil : authorizedSessionID
        let respond: @MainActor (PadCommandExecutionResult) -> Void = { [weak self] result in
            if !result.ok, let self, let requester, self.authorizedSessionID == requester,
               let session = self.sessions[requester] {
                self.send(.smartActionFailed(message: result.message ?? "无法触发 Mac 听写。"), to: session)
            }
            completion?(result)
        }
        guard let shortcut = local ? voice.localShortcut : voice.shortcut else {
            let message = voice.issue ?? "请在 Mac 云板的「语音配置」中设置快捷键。"
            lastError = message
            respond(.init(ok: false, message: message))
            return
        }
        lastCommandSummary = "\(local ? "本机" : "手机")语音 · \(shortcut.label)"
        if local && authorizedSessionID == nil && voiceInputActive != true {
            monitorVoiceInput(for: nil, local: true)
        }
        enqueueVoice(shortcut, completion: respond)
    }

    func enqueueVoice(_ shortcut: MacVoiceShortcut, microphoneID: UUID? = nil,
                      completion: (@MainActor (PadCommandExecutionResult) -> Void)? = nil) {
        let executor = executor
        commandScheduler { [weak self] in
            let result = executor.executeVoiceShortcut(shortcut)
            Task { @MainActor [weak self] in
                if !result.ok {
                    self?.lastError = result.message
                    if let microphoneID, self?.microphone?.id == microphoneID {
                        self?.finishMicrophone(error: result.message, ended: true)
                    }
                }
                completion?(result)
            }
        }
    }

    func monitorVoiceInput(for sessionID: UUID?, local: Bool = false) {
        voiceMonitor?.cancel()
        voiceInputActive = nil
        let method = voice.method
        guard sessionID != nil || local, method.bundleIdentifier != nil, #available(macOS 14.2, *) else { return }
        voiceMonitor = Task.detached(priority: .utility) { [weak self] in
            let localDeadline = ContinuousClock.now + .seconds(4)
            while !Task.isCancelled, self != nil {
                let active = method.isActive()
                let hasMic = await self?.updateVoiceInputAndCheckMic(active, for: sessionID) ?? false
                // A standalone local trigger needs polling only until the input method has stopped.
                if sessionID == nil, active != true, ContinuousClock.now >= localDeadline { return }
                let intervalMs = (active != nil || hasMic || local) ? 400 : 2500
                try? await Task.sleep(for: .milliseconds(intervalMs))
            }
        }
    }

    private func updateVoiceInputAndCheckMic(_ active: Bool?, for sessionID: UUID?) -> Bool {
        guard !Task.isCancelled, authorizedSessionID == sessionID else { return false }
        if active != voiceInputActive {
            let stopped = voiceInputActive == true && active != true
            if stopped, microphone?.triggered == true { finishMicrophone(ended: true) }
            voiceInputActive = active
            if stopped { reloadVoiceShortcut() }
            pushHostState()
        }
        return microphone != nil
    }

    // MARK: - Phone Microphone Relay

    /// Publish silence for device selection without requesting audio from the phone.
    public func prepareMicrophoneSetup() {
        guard !configuringMicrophone else { return }
        guard microphone == nil, retiringMic == nil else {
            microphoneSetupError = "请先结束手机收音。"
            return
        }
        guard voice.method.bundleIdentifier != nil else {
            microphoneSetupError = "手机收音需要选择豆包输入法或微信输入法。"
            return
        }
        let route = makeMicrophoneRoute(voice.method)
        microphoneSetupError = route.prepare()
        guard microphoneSetupError == nil else {
            route.close()
            return
        }
        setupRoute = route
        setupTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled else { return }
            self?.cancelMicrophoneSetup()
        }
    }

    public func cancelMicrophoneSetup() {
        setupTimer?.cancel()
        setupTimer = nil
        setupRoute?.close()
        setupRoute = nil
        microphoneSetupError = nil
    }

    func finishMicrophone(error: String? = nil, notify: Bool = true, ended: Bool = false) {
        guard let mic = microphone else { return }
        microphone = nil
        microphoneWatchdog?.cancel()
        if notify, let id = authorizedSessionID, let session = sessions[id] {
            send(.microphoneStop(id: mic.id, error: error), to: session)
        }
        if mic.triggered && !ended {
            enqueueVoice(mic.shortcut)
        }
        // A source change during relay must only take effect after queuing the original stop chord.
        if notify { systemInputDidChange() }
        // Give the selected input method time to release its input before removing the aggregate.
        if mic.triggered && notify && !ended {
            retiringMic = mic
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(350))
                guard self?.retiringMic === mic else { return }
                mic.route.close()
                self?.retiringMic = nil
            }
        } else {
            mic.route.close()
        }
    }

    func beginMicrophone(id: UUID, peer: Data, on session: ClientSession) {
        refreshVoiceShortcut()
        guard voice.supportsPhoneMicrophone, let shortcut = voice.shortcut else {
            let error = voice.issue ?? "手机收音需要在 Mac 云板选择豆包输入法或微信输入法。"
            send(.microphoneStop(id: id, error: error), to: session)
            return
        }
        guard microphone == nil, retiringMic == nil, voiceInputActive != true,
              let mic = try? PhoneMicrophone(id: id, peer: peer, route: setupRoute ?? makeMicrophoneRoute(voice.method),
                                             shortcut: shortcut) else {
            send(.microphoneStop(id: id, error: "请先结束当前听写，稍后重试。"), to: session)
            return
        }
        microphone = mic
        if setupRoute != nil {
            setupRoute = nil
            cancelMicrophoneSetup()
        } else if let error = mic.route.prepare() {
            finishMicrophone(error: error)
            return
        }
        send(.microphoneReady(id: id, publicKey: mic.wire.publicKey), to: session)
        microphoneWatchdog = Task { [weak self, weak mic] in
            let deadline = ContinuousClock.now + .seconds(300)
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, let mic, self.microphone === mic else { return }
                if mic.readerTimedOut(at: .now) {
                    self.finishMicrophone(error: "未接通云板麦克风。请检查\(self.voice.method.name)的麦克风选择和「仅系统录音」权限。", ended: self.voiceInputActive != true)
                    return
                }
                if ContinuousClock.now > deadline {
                    self.finishMicrophone(error: "本次收音已达 5 分钟，请重新开始。")
                    return
                }
                if mic.lastPacket.duration(to: .now) > .seconds(5) {
                    self.finishMicrophone(error: "iPhone 麦克风已超时，请重新开始。")
                    return
                }
            }
        }
    }
}
#endif
