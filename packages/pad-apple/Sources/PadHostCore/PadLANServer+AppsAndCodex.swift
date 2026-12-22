#if os(macOS)
import AppKit
import Foundation
import PadProtocol
import PadReminderTransport

extension PadLANServer {
    // MARK: - Bluetooth Reminders

    public func approveReminder(service: UUID) {
        guard let host = bluetoothReminder, host.link.service == service,
              connectedClientID == host.owner, trustedDevices.contains(where: { $0.id == host.owner }) else { return }
        reminderTimeout?.cancel()
        host.start()
        onBluetoothReminderChanged?(host)
    }

    public func stopReminder() {
        reminderTimeout?.cancel()
        reminderTimeout = nil
        guard let host = bluetoothReminder else { return }
        bluetoothReminder = nil
        host.stop()
        if let id = authorizedSessionID, let session = sessions[id], connectedClientID == host.owner {
            send(.reminderStop(service: host.link.service), to: session)
        }
    }

    func requestReminder(request: UUID, key: Data, session: ClientSession) {
        guard case let .authorized(owner, name) = session.authState, key.count == 32 else { return }
        let pairing = ReminderPairing()
        let service = UUID()
        guard let link = try? pairing.link(service: service, peer: key) else { return }
        if let previous = bluetoothReminder {
            guard previous.owner == owner else { return }
            stopReminder()
        }
        let host = BluetoothReminderHost(owner: owner, device: name, link: link) { [weak self] in
            guard let self else { return false }
            return self.bluetoothReminder?.link.service == service && self.pendingApproval == nil
                && self.trustedDevices.contains { $0.id == owner }
        }
        host.onDisable = { [weak self] in self?.stopReminder() }
        bluetoothReminder = host
        send(.reminderOffer(request: request, service: service, publicKey: pairing.publicKey), to: session)
        reminderTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(120)) } catch { return }
            if self?.bluetoothReminder?.link.service == service { self?.stopReminder() }
        }
    }

    // MARK: - Codex Threads & Selection

    func readSelection(_ request: UUID, session: ClientSession) {
        guard !session.readingSelection, !session.changingThread,
              frontmostBundleID == PadAppProfile.codexBundleID,
              ContinuousClock.now >= session.nextSelectionRead else { return }
        session.nextSelectionRead = .now + .milliseconds(650)
        session.readingSelection = true
        Task { [weak self, weak session] in
            let signal = await Task.detached(priority: .utility) { CodexSelection.read() }.value
            guard let self, let session else { return }
            defer { session.readingSelection = false }
            guard self.authorizedSessionID == session.id, self.sessions[session.id] === session,
                  case .authorized = session.authState, self.frontmostBundleID == PadAppProfile.codexBundleID else { return }
            if let signal, session.codexCatalog.resolve(signal) == nil, !session.listingThreads,
               session.lastLookup != signal || ContinuousClock.now >= session.nextLookup {
                session.lastLookup = signal
                session.nextLookup = .now + .seconds(30)
                let page = await Task.detached(priority: .utility) {
                    let id: UUID? = if case let .id(id) = signal { id } else { nil }
                    return try? CodexThreads.list(cursor: nil, threadID: id)
                }.value
                guard self.authorizedSessionID == session.id, self.sessions[session.id] === session,
                      case .authorized = session.authState,
                      self.frontmostBundleID == PadAppProfile.codexBundleID else { return }
                if let page { session.codexCatalog.indexSelection(page) }
            }
            let row = signal.flatMap { session.codexCatalog.resolve($0) }
            self.send(.codexSelection(request: request, thread: row), to: session)
        }
    }

    func listThreads(request: UUID, more: Bool, project: UUID?, session: ClientSession) {
        let directory = project.flatMap { session.codexCatalog.directory(for: $0) }
        let cursor = more ? session.codexCatalog.nextCursor(for: project) : nil
        let busy = project == nil ? session.listingThreads : session.listingProject
        guard !busy, project == nil || directory != nil, !more || cursor != nil else {
            send(.codexPage(request: request, threads: [], hasMore: false,
                            error: "列表正在更新或已过期，请稍后刷新。"), to: session)
            return
        }
        if project == nil { session.listingThreads = true } else { session.listingProject = true }
        Task { [weak self, weak session] in
            let result = await Task.detached(priority: .userInitiated) {
                try CodexThreads.list(cursor: cursor, directory: directory)
            }.result
            guard let self, let session, self.authorizedSessionID == session.id,
                  self.sessions[session.id] === session, case .authorized = session.authState else { return }
            if project == nil { session.listingThreads = false } else { session.listingProject = false }
            switch result {
            case .success(let page):
                let threads: [PadCodexThread]
                if let project {
                    threads = session.codexCatalog.consumeProject(page, project: project, more: more)
                } else {
                    threads = session.codexCatalog.consume(page, more: more)
                }
                self.send(.codexPage(request: request, threads: threads,
                                     hasMore: session.codexCatalog.nextCursor(for: project) != nil, error: nil), to: session)
            case .failure(let error):
                let failure = error as? CodexThreads.Failure ?? .unavailable
                self.send(.codexPage(request: request, threads: [], hasMore: false,
                                     error: failure.localizedDescription), to: session)
            }
        }
    }

    func archiveThread(request: UUID, thread: UUID, session: ClientSession) {
        guard !session.changingThread, session.codexCatalog.resolve(.id(thread)) != nil else {
            send(.codexArchived(request: request, error: CodexThreads.Failure.invalid.localizedDescription), to: session)
            return
        }
        session.changingThread = true
        Task { [weak self, weak session] in
            guard let self, let session, self.authorizedSessionID == session.id,
                  self.sessions[session.id] === session, case .authorized = session.authState else { return }
            let result = await Task.detached(priority: .userInitiated) {
                try CodexThreads.archive(thread)
            }.result
            guard self.authorizedSessionID == session.id, self.sessions[session.id] === session,
                  case .authorized = session.authState else { return }
            session.changingThread = false
            let message: String?
            switch result {
            case .success:
                session.codexCatalog.markArchived(thread)
                message = nil
            case .failure:
                message = "无法确认归档结果，请刷新会话列表并检查 Mac 上的 Codex CLI。"
            }
            self.send(.codexArchived(request: request, error: message), to: session)
        }
    }

    func openThread(request: UUID, thread: UUID, session: ClientSession) {
        guard !session.changingThread, let link = session.codexCatalog.link(for: thread) else {
            send(.codexOpened(request: request, error: CodexThreads.Failure.invalid.localizedDescription), to: session)
            return
        }
        session.changingThread = true
        Task { [weak self, weak session] in
            guard let self, let session, self.authorizedSessionID == session.id,
                  self.sessions[session.id] === session, case .authorized = session.authState else { return }
            var message: String?
            do { try await CodexThreads.open(link) }
            catch { message = "无法打开会话，请检查 Mac 上的 Codex 桌面版。" }
            session.changingThread = false
            guard self.authorizedSessionID == session.id, self.sessions[session.id] === session else { return }
            self.send(.codexOpened(request: request, error: message), to: session)
        }
    }

    // MARK: - Phone Microphone Relay

    /// Publish silence for device selection without requesting audio from the phone.
    public func prepareMicrophoneSetup() {
        guard !configuringMicrophone else { return }
        guard microphone == nil, retiringMic == nil else {
            microphoneSetupError = "请先结束手机收音。"
            return
        }
        let route = makeMicrophoneRoute()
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
            enqueue(Self.voiceKey)
        }
        // Give WeType time to release its input before removing the aggregate.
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
        guard microphone == nil, retiringMic == nil, voiceInputActive != true,
              let mic = try? PhoneMicrophone(id: id, peer: peer, route: setupRoute ?? makeMicrophoneRoute()) else {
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
                    self.finishMicrophone(error: "未接通云板麦克风。请在 Mac 云板菜单点「配置 iPhone 麦克风」，检查微信输入法的设备选择和仅系统录音权限。", ended: self.voiceInputActive != true)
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

    // MARK: - Frontmost App & Running Apps

    func observeFrontmostApp() {
        appObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateFrontmostApp()
                self?.pushHostState()
            }
        }
    }

    // Render a fixed-size thumbnail instead of transmitting the full app icon.
    static func thumbnail(_ image: NSImage) -> Data? {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 48, pixelsHigh: 48,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        image.draw(in: NSRect(x: 0, y: 0, width: 48, height: 48), from: .zero, operation: .copy, fraction: 1)
        return bitmap.representation(using: .png, properties: [:])
    }

    func cachedIconPNG(for bundleID: String?, fallbackIcon: NSImage?) -> Data? {
        if let key = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !key.isEmpty {
            if let cached = appIconCache[key] {
                return cached
            }
            if let icon = fallbackIcon, let png = Self.thumbnail(icon) {
                if appIconCache.count >= 64, let evictKey = appIconCache.keys.first {
                    appIconCache.removeValue(forKey: evictKey)
                }
                appIconCache[key] = png
                return png
            }
            return nil
        }
        return fallbackIcon.flatMap(Self.thumbnail)
    }

    static func prepareRunningApps(
        _ raw: [PadRunningApp],
        frontmostBundleID: String?,
        recentBundleIDs: [String],
        maxApps: Int = 64,
        maxIconBytesPerApp: Int = 16_384,
        maxTotalIconBytes: Int = 384 * 1024
    ) -> [PadRunningApp] {
        let normalizedFrontmost = frontmostBundleID.flatMap { id -> String? in
            let key = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return key.isEmpty ? nil : key
        }

        var recentRank: [String: Int] = [:]
        for (index, id) in recentBundleIDs.enumerated() {
            let key = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !key.isEmpty, recentRank[key] == nil else { continue }
            recentRank[key] = index
        }

        var deduplicated: [String: PadRunningApp] = [:]
        for entry in raw {
            let bundleID = entry.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bundleID.isEmpty else { continue }
            let key = bundleID.lowercased()
            let trimmedName = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = trimmedName.isEmpty ? bundleID : trimmedName
            let isFrontmost: Bool
            if let normalizedFrontmost {
                isFrontmost = (key == normalizedFrontmost)
            } else {
                isFrontmost = entry.isFrontmost
            }
            let normalized = PadRunningApp(
                bundleIdentifier: bundleID,
                name: name,
                isFrontmost: isFrontmost,
                isHidden: entry.isHidden,
                iconPNG: entry.iconPNG
            )
            if let existing = deduplicated[key] {
                let preferNew = (!existing.isFrontmost && normalized.isFrontmost)
                    || (existing.isFrontmost == normalized.isFrontmost && existing.isHidden && !normalized.isHidden)
                if preferNew {
                    deduplicated[key] = normalized
                }
            } else {
                deduplicated[key] = normalized
            }
        }

        let sorted = deduplicated.values.sorted { lhs, rhs in
            if lhs.isFrontmost != rhs.isFrontmost {
                return lhs.isFrontmost
            }
            let lhsRank = recentRank[lhs.bundleIdentifier.lowercased()]
            let rhsRank = recentRank[rhs.bundleIdentifier.lowercased()]
            switch (lhsRank, rhsRank) {
            case let (l?, r?) where l != r:
                return l < r
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                let nameOrder = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                if nameOrder != .orderedSame {
                    return nameOrder == .orderedAscending
                }
                return lhs.bundleIdentifier.localizedCaseInsensitiveCompare(rhs.bundleIdentifier) == .orderedAscending
            }
        }

        var totalIconBytes = 0
        var result: [PadRunningApp] = []
        result.reserveCapacity(min(sorted.count, maxApps))
        for item in sorted.prefix(max(0, maxApps)) {
            let icon: Data?
            if let data = item.iconPNG,
               !data.isEmpty,
               data.count <= maxIconBytesPerApp,
               totalIconBytes + data.count <= maxTotalIconBytes {
                icon = data
                totalIconBytes += data.count
            } else {
                icon = nil
            }
            result.append(
                PadRunningApp(
                    bundleIdentifier: item.bundleIdentifier,
                    name: item.name,
                    isFrontmost: item.isFrontmost,
                    isHidden: item.isHidden,
                    iconPNG: icon
                )
            )
        }
        return result
    }

    func collectWorkspaceRunningApps() -> [PadRunningApp] {
        let ownBundleID = Bundle.main.bundleIdentifier?.lowercased()
        let activeApps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated
        }
        var activeKeys = Set<String>()
        var raw: [PadRunningApp] = []
        raw.reserveCapacity(activeApps.count)

        for app in activeApps {
            guard let bundleID = app.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !bundleID.isEmpty else { continue }
            let key = bundleID.lowercased()
            if let ownBundleID, key == ownBundleID { continue }
            activeKeys.insert(key)

            let cachedIcon = cachedIconPNG(for: bundleID, fallbackIcon: app.icon)

            raw.append(
                PadRunningApp(
                    bundleIdentifier: bundleID,
                    name: app.localizedName ?? bundleID,
                    isFrontmost: app.isActive,
                    isHidden: app.isHidden,
                    iconPNG: cachedIcon
                )
            )
        }

        if appIconCache.count > 64 {
            appIconCache = appIconCache.filter { activeKeys.contains($0.key) }
        }
        return raw
    }

    /// Resolves and archives the currently selected Codex thread locally from the Mac UI.
    public func archiveCurrentCodexThreadLocal(
        completion: @escaping @MainActor (Bool, String) -> Void
    ) {
        guard frontmostBundleID == PadAppProfile.codexBundleID else {
            let message = "当前前台应用不是 Codex"
            lastError = message
            completion(false, message)
            return
        }
        lastCommandSummary = "本机触发: 归档 Codex 会话"
        Task { @MainActor [weak self] in
            let result: (Bool, String) = await Task.detached(priority: .userInitiated) {
                guard let signal = CodexSelection.read() else {
                    return (false, "未识别当前 Codex 会话")
                }
                let threadID: UUID?
                if case let .id(id) = signal {
                    threadID = id
                } else if let page = try? CodexThreads.list(cursor: nil, threadID: nil) {
                    var catalog = CodexThreads.Catalog()
                    catalog.indexSelection(page)
                    threadID = catalog.resolve(signal)?.id
                } else {
                    threadID = nil
                }
                guard let threadID else {
                    return (false, "无法匹配当前 Codex 会话")
                }
                do {
                    try CodexThreads.archive(threadID)
                    return (true, "已归档当前 Codex 会话")
                } catch {
                    return (false, "归档失败，请检查 Mac 上的 Codex CLI")
                }
            }.value
            if !result.0 {
                self?.lastError = result.1
            }
            completion(result.0, result.1)
        }
    }

    /// Returns running desktop apps sorted by focus recency for the local Mac Floating Pad switcher.
    public func runningAppsLocal() -> [PadRunningApp] {
        let source = runningAppsProvider?() ?? collectWorkspaceRunningApps()
        return Self.prepareRunningApps(
            source,
            frontmostBundleID: frontmostBundleID,
            recentBundleIDs: recentAppBundleIDs
        )
    }

    /// Activates an application locally by bundle identifier.
    public func activateAppLocal(bundleIdentifier: String) {
        let normalized = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return }
        if let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier?.lowercased() == normalized && !$0.isTerminated
        }) {
            app.activate()
        }
    }

    /// Lists local Codex threads for the Mac Floating Pad browser without requiring an iPhone session.
    public func listCodexThreadsLocal(
        more: Bool = false,
        completion: @escaping @MainActor ([PadCodexThread], Bool, String?) -> Void
    ) {
        let cursor = more ? localCodexCatalog.nextCursor(for: nil) : nil
        guard !more || cursor != nil else {
            completion([], false, nil)
            return
        }
        Task { @MainActor [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                try CodexThreads.list(cursor: cursor)
            }.result
            guard let self else { return }
            switch result {
            case .success(let page):
                let threads = self.localCodexCatalog.consume(page, more: more)
                completion(threads, self.localCodexCatalog.nextCursor(for: nil) != nil, nil)
            case .failure(let error):
                let failure = error as? CodexThreads.Failure ?? .unavailable
                completion([], false, failure.localizedDescription)
            }
        }
    }

    /// Opens a thread listed in the local Codex catalog.
    public func openCodexThreadLocal(
        _ thread: PadCodexThread,
        completion: @escaping @MainActor (Bool, String?) -> Void
    ) {
        guard let link = localCodexCatalog.link(for: thread.id) else {
            completion(false, CodexThreads.Failure.invalid.localizedDescription)
            return
        }
        Task { @MainActor in
            do {
                try await CodexThreads.open(link)
                completion(true, nil)
            } catch {
                completion(false, "无法打开会话，请检查 Mac 上的 Codex 桌面版。")
            }
        }
    }

    /// Archives a specific Codex thread from the local browser and updates the cached catalog.
    public func archiveCodexThreadLocal(
        _ thread: PadCodexThread,
        completion: @escaping @MainActor (Bool, String) -> Void
    ) {
        Task { @MainActor [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                try CodexThreads.archive(thread.id)
            }.result
            guard let self else { return }
            switch result {
            case .success:
                self.localCodexCatalog.markArchived(thread.id)
                completion(true, "已归档「\(thread.title)」")
            case .failure:
                let message = "无法确认归档结果，请刷新会话列表并检查 Codex CLI。"
                self.lastError = message
                completion(false, message)
            }
        }
    }

    func updateFrontmostApp() {
        let app = NSWorkspace.shared.frontmostApplication
        if let bundleID = app?.bundleIdentifier,
           let ownBundleID = Bundle.main.bundleIdentifier,
           bundleID.caseInsensitiveCompare(ownBundleID) == .orderedSame {
            return
        }
        frontmostApplication = app
        frontmostAppName = app?.localizedName ?? "桌面"
        frontmostBundleID = app?.bundleIdentifier
        frontmostAppIcon = app?.icon
        if let bundleID = frontmostBundleID?.trimmingCharacters(in: .whitespacesAndNewlines), !bundleID.isEmpty {
            let key = bundleID.lowercased()
            recentAppBundleIDs.removeAll { $0.lowercased() == key }
            recentAppBundleIDs.insert(bundleID, at: 0)
            if recentAppBundleIDs.count > 64 {
                recentAppBundleIDs.removeLast(recentAppBundleIDs.count - 64)
            }
        }
        if let active = activeLiveView {
            let liveSession = active.session
            Task {
                await liveSession.notifyFrontmostAppChanged()
            }
        }
        if focusNavSessionID != nil {
            focusNavProvider.notifyFrontmostAppChanged()
        }
    }

    func monitorVoiceInput(for sessionID: UUID?) {
        voiceMonitor?.cancel()
        voiceInputActive = nil
        guard let sessionID, #available(macOS 14.2, *) else { return }
        voiceMonitor = Task.detached(priority: .utility) { [weak self] in
            while !Task.isCancelled, self != nil {
                let active = WeTypeInput.isActive()
                let hasMic = await self?.updateVoiceInputAndCheckMic(active, for: sessionID) ?? false
                // Back off when WeType is not running and no phone mic relay is active.
                let intervalMs = (active != nil || hasMic) ? 400 : 2500
                try? await Task.sleep(for: .milliseconds(intervalMs))
            }
        }
    }

    private func updateVoiceInputAndCheckMic(_ active: Bool?, for sessionID: UUID) -> Bool {
        if authorizedSessionID == sessionID, active != voiceInputActive {
            if voiceInputActive == true, active == false, microphone?.triggered == true {
                finishMicrophone(ended: true)
            }
            voiceInputActive = active
            pushHostState()
        }
        return microphone != nil
    }

    func pushHostState() {
        guard let authorizedSessionID, let session = sessions[authorizedSessionID] else { return }
        let command = PadCommand.hostState(
            hostName: hostNameProvider(),
            appName: frontmostAppName,
            bundleIdentifier: frontmostBundleID,
            iconPNG: cachedIconPNG(for: frontmostBundleID, fallbackIcon: frontmostAppIcon),
            extendedKeys: true,
            mediaKeys: true,
            imagePaste: true,
            screenCapture: true,
            liveView: true,
            bracketKeys: true,
            composerFocus: true,
            voiceInputActive: voiceInputActive,
            appSwitcher: true, codexThreads: true, phoneMicrophone: true, codexSelection: true,
            focusNavigation: true, filePaste: true, codexArchive: true, smartAction: true, dialogPrompts: true, bluetoothReminders: true, wakeDisplay: true, sleepControl: true
        )
        send(command, to: session)
    }

    // MARK: - On-Demand Focus Navigation

    /// Stops active accessibility focus navigation (e.g. from the Mac menu bar) and notifies the client.
    public func stopFocusNavigation() {
        stopFocusNavigation(notifyClient: true)
    }

    func startFocusNavigation(for session: ClientSession) {
        let sessionID = session.id
        focusNavSessionID = sessionID
        isFocusNavActive = true
        focusNavCurrentTitle = nil
        focusNavProvider.start { [weak self] state in
            guard let self,
                  self.focusNavSessionID == sessionID,
                  self.authorizedSessionID == sessionID,
                  let target = self.sessions[sessionID],
                  case .authorized = target.authState else {
                return
            }
            if let current = state.current {
                self.focusNavCurrentTitle = "\(current.role.displayName) · \(current.title)"
            } else {
                self.focusNavCurrentTitle = state.appName
            }
            self.send(.focusNavState(state), to: target)
        }
    }

    func stopFocusNavigation(notifyClient: Bool) {
        let previousSessionID = focusNavSessionID
        focusNavSessionID = nil
        focusNavCurrentTitle = nil
        if isFocusNavActive || previousSessionID != nil {
            isFocusNavActive = false
            focusNavProvider.stop()
        }
        if notifyClient,
           let previousSessionID,
           let target = sessions[previousSessionID],
           case .authorized = target.authState {
            send(
                .focusNavState(PadFocusNavState(status: .inactive, message: "Mac 端已停止焦点导航")),
                to: target
            )
        }
    }
}
#endif
