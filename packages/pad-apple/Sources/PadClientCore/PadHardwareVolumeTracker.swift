import Foundation
import PadProtocol

/// Pure state machine tracking iOS hardware volume button presses via `outputVolume` deltas
/// while keeping the local volume clamped away from dead zones and suppressing programmatic reset echoes.
public struct PadHardwareVolumeTracker: Sendable {
    public struct ObservationResult: Equatable, Sendable {
        public let mediaKey: PadMediaKey?
        public let resetVolume: Float?

        public init(mediaKey: PadMediaKey?, resetVolume: Float?) {
            self.mediaKey = mediaKey
            self.resetVolume = resetVolume
        }
    }

    public static let minAnchor: Float = 0.125
    public static let maxAnchor: Float = 0.875
    public static let stepEpsilon: Float = 0.005
    public static let echoTolerance: Float = 0.015
    public static let resetSuppressionWindow: TimeInterval = 0.35

    public private(set) var isActive = false
    public private(set) var savedVolume: Float = 0.5
    public private(set) var anchorVolume: Float = 0.5

    private var lastVolume: Float = 0.5
    private var pendingResetTarget: Float?
    private var pendingResetDeadline: TimeInterval = 0

    public init() {}

    /// Activates tracking, saves the current phone volume for later restoration, and optionally returns
    /// a clamped anchor volume if the current volume sits in a 0% or 100% dead zone.
    public mutating func activate(initialVolume: Float, now: TimeInterval) -> Float? {
        let clampedInitial = Self.clamp(initialVolume, to: 0...1)
        savedVolume = clampedInitial
        anchorVolume = Self.clamp(clampedInitial, to: Self.minAnchor...Self.maxAnchor)
        isActive = true

        if abs(savedVolume - anchorVolume) > Self.stepEpsilon {
            lastVolume = anchorVolume
            pendingResetTarget = anchorVolume
            pendingResetDeadline = now + Self.resetSuppressionWindow
            return anchorVolume
        } else {
            lastVolume = savedVolume
            pendingResetTarget = nil
            pendingResetDeadline = 0
            return nil
        }
    }

    /// Re-anchors after an audio route change (e.g., Speaker <-> AirPods) without emitting a Mac command.
    public mutating func handleRouteChange(newVolume: Float, now: TimeInterval) -> Float? {
        guard isActive else { return nil }
        return activate(initialVolume: newVolume, now: now)
    }

    /// Processes an observed `outputVolume` value and returns any remote media key and reset target.
    public mutating func handleObservedVolume(_ observed: Float, now: TimeInterval) -> ObservationResult {
        guard isActive else {
            return ObservationResult(mediaKey: nil, resetVolume: nil)
        }

        let volume = Self.clamp(observed, to: 0...1)
        if pendingResetTarget != nil && now > pendingResetDeadline {
            pendingResetTarget = nil
        }
        if let target = pendingResetTarget, abs(volume - target) <= Self.echoTolerance {
            pendingResetTarget = nil
            lastVolume = volume
            return ObservationResult(mediaKey: nil, resetVolume: nil)
        }

        let delta = volume - lastVolume
        guard abs(delta) > Self.stepEpsilon else {
            return ObservationResult(mediaKey: nil, resetVolume: nil)
        }

        let key: PadMediaKey = delta > 0 ? .volumeUp : .volumeDown
        lastVolume = volume

        if abs(volume - anchorVolume) > Self.stepEpsilon {
            pendingResetTarget = anchorVolume
            pendingResetDeadline = now + Self.resetSuppressionWindow
            return ObservationResult(mediaKey: key, resetVolume: anchorVolume)
        }
        return ObservationResult(mediaKey: key, resetVolume: nil)
    }

    /// Stops tracking and returns the original saved volume to restore on the phone.
    public mutating func deactivate() -> Float? {
        guard isActive else { return nil }
        isActive = false
        pendingResetTarget = nil
        pendingResetDeadline = 0
        return savedVolume
    }

    private static func clamp(_ value: Float, to range: ClosedRange<Float>) -> Float {
        guard value.isFinite else { return range.lowerBound }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}
