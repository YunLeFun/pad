import Foundation

/// Drives single-tap and press-and-hold repeat actions bound to an originating connection session,
/// cancelling cleanly on drag-out, gesture interruption, session changes, or view disappearance.
@MainActor
public final class PadRepeatablePressController {
    public private(set) var isPressed = false
    public private(set) var didCancelCurrentPress = false
    public private(set) var originatingSessionID: UUID?

    private let initialDelay: Duration
    private let repeatInterval: Duration
    private var repeatTask: Task<Void, Never>?
    private var hasFired = false

    public init(
        initialDelay: Duration = .milliseconds(380),
        repeatInterval: Duration = .milliseconds(85)
    ) {
        self.initialDelay = initialDelay
        self.repeatInterval = repeatInterval
    }

    public func pressBegan(
        sessionID: UUID? = nil,
        inBounds: Bool,
        firesOnPress: Bool = false,
        action: @escaping @MainActor (UUID?) -> Void
    ) {
        guard !isPressed else { return }
        if !inBounds {
            didCancelCurrentPress = true
            return
        }
        isPressed = true
        didCancelCurrentPress = false
        hasFired = firesOnPress
        originatingSessionID = sessionID
        repeatTask?.cancel()
        if firesOnPress {
            action(sessionID)
            guard isPressed, originatingSessionID == sessionID else { return }
        }
        repeatTask = Task { @MainActor [weak self, initialDelay, repeatInterval, sessionID] in
            do {
                try await Task.sleep(for: initialDelay)
            } catch {
                return
            }
            guard let self,
                  self.isPressed,
                  !self.didCancelCurrentPress,
                  self.originatingSessionID == sessionID,
                  !Task.isCancelled else {
                return
            }
            self.hasFired = true
            while self.isPressed,
                  !self.didCancelCurrentPress,
                  self.originatingSessionID == sessionID,
                  !Task.isCancelled {
                action(sessionID)
                do {
                    try await Task.sleep(for: repeatInterval)
                } catch {
                    return
                }
            }
        }
    }

    public func dragChanged(inBounds: Bool) {
        if !inBounds, isPressed {
            cancel()
        }
    }

    public func pressEnded(inBounds: Bool, action: @escaping @MainActor (UUID?) -> Void) {
        let boundSessionID = originatingSessionID
        let shouldTap = isPressed && !didCancelCurrentPress && !hasFired && inBounds
        reset()
        if shouldTap {
            action(boundSessionID)
        }
    }

    public func cancelIfSessionChanged(activeSessionID: UUID?) {
        if isPressed && originatingSessionID != activeSessionID {
            cancel()
        }
    }

    public func cancel() {
        didCancelCurrentPress = true
        reset()
    }

    private func reset() {
        repeatTask?.cancel()
        repeatTask = nil
        isPressed = false
        hasFired = false
        originatingSessionID = nil
    }
}
