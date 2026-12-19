import Foundation

/// User-configurable action triggered by the iPhone Action Button or Shortcuts App Intents.
public enum PadActionButtonAction: String, CaseIterable, Codable, Sendable, Identifiable {
    public static let storageKey = "yunpad.actionButtonAction"

    case voice
    case macVoice
    case phoneDictation
    case returnKey
    case undo
    case liveView
    case screenCapture

    public var id: String { rawValue }

    /// Resolves the action against the current default voice mode setting.
    public func resolved(phoneDictation: Bool) -> PadResolvedExternalAction {
        switch self {
        case .voice:
            phoneDictation ? .phoneDictation : .macVoice
        case .macVoice:
            .macVoice
        case .phoneDictation:
            .phoneDictation
        case .returnKey:
            .returnKey
        case .undo:
            .undo
        case .liveView:
            .liveView
        case .screenCapture:
            .screenCapture
        }
    }
}

/// Concrete external action ready to be dispatched by the iOS app.
public enum PadResolvedExternalAction: Equatable, Sendable {
    case macVoice
    case phoneDictation
    case returnKey
    case undo
    case liveView
    case screenCapture

    /// Whether executing this action requires an active, approved connection to a Mac host.
    public var requiresConnectedHost: Bool {
        true
    }
}

/// Single-slot, TTL-bounded queue that bridges App Intent invocations into the active SwiftUI scene.
public struct PadPendingExternalActionQueue: Sendable {
    public static let defaultTTL: TimeInterval = 6.0

    public struct Request: Equatable, Sendable {
        public let id: UUID
        public let action: PadActionButtonAction
        public let expiresAt: TimeInterval

        public init(id: UUID, action: PadActionButtonAction, expiresAt: TimeInterval) {
            self.id = id
            self.action = action
            self.expiresAt = expiresAt
        }
    }

    public private(set) var pending: Request?

    public init() {}

    /// Enqueues a new external action, replacing any prior unconsumed request so rapid presses never double-fire.
    @discardableResult
    public mutating func enqueue(
        _ action: PadActionButtonAction,
        id: UUID = UUID(),
        now: TimeInterval,
        ttl: TimeInterval = Self.defaultTTL
    ) -> Request {
        let request = Request(id: id, action: action, expiresAt: now + ttl)
        pending = request
        return request
    }

    /// Consumes and resolves the pending action when preconditions are met, pruning it if expired.
    public mutating func consumeIfReady(
        now: TimeInterval,
        isSceneActive: Bool,
        isConnected: Bool,
        hasPendingApproval: Bool,
        phoneDictation: Bool
    ) -> PadResolvedExternalAction? {
        guard let request = pending else { return nil }
        if now > request.expiresAt {
            pending = nil
            return nil
        }
        guard isSceneActive else { return nil }

        let resolved = request.action.resolved(phoneDictation: phoneDictation)
        if resolved.requiresConnectedHost && (!isConnected || hasPendingApproval) {
            return nil
        }

        pending = nil
        return resolved
    }

    /// Drops the pending request if its TTL has elapsed.
    public mutating func pruneExpired(now: TimeInterval) {
        guard let request = pending, now > request.expiresAt else { return }
        pending = nil
    }

    /// Clears any pending request immediately.
    public mutating func clear() {
        pending = nil
    }
}

/// User-selectable foreground mapping for the iPhone physical side volume buttons.
public enum PadHardwareVolumeAction: String, CaseIterable, Codable, Sendable, Identifiable {
    public static let storageKey = "yunpad.hardwareVolumeAction"

    case off
    case macVolume
    case voiceInput

    public var id: String { rawValue }

    /// Resolves the effective volume button mode, migrating legacy boolean preferences when unset or invalid.
    public static func resolve(storedRawValue: String?, legacyEnabled: Bool) -> PadHardwareVolumeAction {
        if let storedRawValue, let parsed = PadHardwareVolumeAction(rawValue: storedRawValue) {
            return parsed
        }
        return legacyEnabled ? .macVolume : .off
    }
}

/// Cooldown gate preventing rapid volume-button KVO echoes or double presses from toggling voice input twice.
public struct PadVolumeVoiceTriggerGate: Sendable {
    public static let defaultCooldown: TimeInterval = 0.45

    public let cooldown: TimeInterval
    private var lastTriggerTime: TimeInterval?

    public init(cooldown: TimeInterval = Self.defaultCooldown) {
        self.cooldown = cooldown
    }

    /// Returns `true` and records `now` if enough time has elapsed since the previous trigger.
    public mutating func shouldTrigger(now: TimeInterval) -> Bool {
        if let last = lastTriggerTime, now >= last, now < last + cooldown {
            return false
        }
        lastTriggerTime = now
        return true
    }

    /// Clears the recorded trigger timestamp so the next press fires immediately.
    public mutating func reset() {
        lastTriggerTime = nil
    }
}
