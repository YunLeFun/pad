import CoreHaptics
import UIKit

/// Crisp haptic feedback backed by Core Haptics with automatic UIImpactFeedbackGenerator fallback.
@MainActor
final class HapticEngine {
    static let shared = HapticEngine()

    enum Pattern {
        case click
        case rightClick
        case voiceTrigger
        case destructive
        case keyTap
        case caretTick
        case focusBoundary
        case approvalPrompt
        case connectedUnlock
    }

    private var players: [Pattern: any CHHapticPatternPlayer] = [:]
    private var engine: CHHapticEngine?
    private let supportsCoreHaptics: Bool
    private let selection = UISelectionFeedbackGenerator()
    private let lightImpact = UIImpactFeedbackGenerator(style: .light)
    private let mediumImpact = UIImpactFeedbackGenerator(style: .medium)
    private let rigidImpact = UIImpactFeedbackGenerator(style: .rigid)

    private init() {
        supportsCoreHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
        prepare()
    }

    func prepare() {
        selection.prepare()
        lightImpact.prepare()
        mediumImpact.prepare()
        rigidImpact.prepare()
        guard supportsCoreHaptics else { return }
        do {
            if engine == nil {
                let hapticEngine = try CHHapticEngine()
                hapticEngine.isAutoShutdownEnabled = true
                hapticEngine.resetHandler = { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.players.removeAll()
                        self?.startCoreHapticsIfNeeded()
                    }
                }
                engine = hapticEngine
            }
            startCoreHapticsIfNeeded()
        } catch {
            engine = nil
        }
    }

    func play(_ pattern: Pattern) {
        // Keep frequent pointer, repeat and scrub feedback off the pattern creation path.
        switch pattern {
        case .click, .keyTap:
            lightImpact.impactOccurred()
            return
        case .caretTick:
            selection.selectionChanged()
            selection.prepare()
            return
        default: break
        }
        if supportsCoreHaptics, let engine {
            do {
                try engine.start()
                if players[pattern] == nil {
                    let patternData = try CHHapticPattern(events: hapticEvents(for: pattern), parameters: [])
                    players[pattern] = try engine.makePlayer(with: patternData)
                }
                try players[pattern]?.start(atTime: CHHapticTimeImmediate)
                return
            } catch {
                players[pattern] = nil
                // Fall back to UIKit impact generators on transient audio/haptic interruption.
            }
        }

        switch pattern {
        case .caretTick:
            selection.selectionChanged()
            selection.prepare()
        case .focusBoundary:
            rigidImpact.impactOccurred(intensity: 0.55)
            rigidImpact.prepare()
        case .approvalPrompt:
            mediumImpact.impactOccurred()
            Task {
                try? await Task.sleep(for: .milliseconds(130))
                lightImpact.impactOccurred()
            }
        case .click, .keyTap:
            lightImpact.impactOccurred()
        case .rightClick, .voiceTrigger:
            mediumImpact.impactOccurred()
        case .destructive:
            rigidImpact.impactOccurred()
        case .connectedUnlock:
            lightImpact.impactOccurred()
        }
    }

    private func startCoreHapticsIfNeeded() {
        try? engine?.start()
    }

    private func hapticEvents(for pattern: Pattern) -> [CHHapticEvent] {
        switch pattern {
        case .caretTick:
            return [transient(intensity: 0.28, sharpness: 0.92, time: 0)]
        case .focusBoundary:
            return [
                transient(intensity: 0.42, sharpness: 0.95, time: 0),
                transient(intensity: 0.26, sharpness: 0.85, time: 0.055),
            ]
        case .approvalPrompt:
            return [
                transient(intensity: 0.78, sharpness: 0.55, time: 0),
                transient(intensity: 0.60, sharpness: 0.78, time: 0.13),
            ]
        case .click:
            return [transient(intensity: 0.45, sharpness: 0.85, time: 0)]
        case .keyTap:
            return [transient(intensity: 0.55, sharpness: 0.72, time: 0)]
        case .rightClick:
            return [
                transient(intensity: 0.65, sharpness: 0.80, time: 0),
                transient(intensity: 0.40, sharpness: 0.65, time: 0.045),
            ]
        case .voiceTrigger:
            return [
                transient(intensity: 0.85, sharpness: 0.60, time: 0),
                transient(intensity: 0.50, sharpness: 0.90, time: 0.055),
            ]
        case .destructive:
            return [transient(intensity: 0.90, sharpness: 0.95, time: 0)]
        case .connectedUnlock:
            return [
                transient(intensity: 0.42, sharpness: 0.55, time: 0),
                transient(intensity: 0.65, sharpness: 0.90, time: 0.065),
            ]
        }
    }

    private func transient(intensity: Float, sharpness: Float, time: TimeInterval) -> CHHapticEvent {
        CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness),
            ],
            relativeTime: time
        )
    }
}
