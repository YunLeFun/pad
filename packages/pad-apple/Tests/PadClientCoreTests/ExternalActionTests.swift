import Foundation
import Testing
@testable import PadClientCore

@Suite("PadExternalAction")
struct ExternalActionTests {
    @Test("Resolves voice action against current phone dictation preference")
    func resolveActions() {
        #expect(PadActionButtonAction.voice.resolved(phoneDictation: false) == .macVoice)
        #expect(PadActionButtonAction.voice.resolved(phoneDictation: true) == .phoneDictation)
        #expect(PadActionButtonAction.macVoice.resolved(phoneDictation: true) == .macVoice)
        #expect(PadActionButtonAction.phoneDictation.resolved(phoneDictation: false) == .phoneDictation)
        #expect(PadActionButtonAction.returnKey.resolved(phoneDictation: false) == .returnKey)
        #expect(PadActionButtonAction.undo.resolved(phoneDictation: false) == .undo)
        #expect(PadActionButtonAction.liveView.resolved(phoneDictation: false) == .liveView)
        #expect(PadActionButtonAction.screenCapture.resolved(phoneDictation: false) == .screenCapture)

        #expect(PadResolvedExternalAction.phoneDictation.requiresConnectedHost)
        #expect(PadResolvedExternalAction.macVoice.requiresConnectedHost)
        #expect(PadResolvedExternalAction.returnKey.requiresConnectedHost)
        #expect(PadResolvedExternalAction.undo.requiresConnectedHost)
        #expect(PadResolvedExternalAction.liveView.requiresConnectedHost)
        #expect(PadResolvedExternalAction.screenCapture.requiresConnectedHost)
    }

    @Test("Consumes immediately when scene is active and connected")
    func consumeImmediatelyWhenReady() {
        var queue = PadPendingExternalActionQueue()
        queue.enqueue(.macVoice, now: 10)

        let resolved = queue.consumeIfReady(
            now: 10.2,
            isSceneActive: true,
            isConnected: true,
            hasPendingApproval: false,
            phoneDictation: false
        )
        #expect(resolved == .macVoice)
        #expect(queue.pending == nil)
    }

    @Test("Phone microphone waits for a connected, approved host")
    func phoneMicrophoneRequiresHost() {
        var queue = PadPendingExternalActionQueue()
        queue.enqueue(.phoneDictation, now: 20)

        #expect(
            queue.consumeIfReady(
                now: 20.5,
                isSceneActive: false,
                isConnected: false,
                hasPendingApproval: false,
                phoneDictation: false
            ) == nil
        )
        #expect(queue.pending != nil)

        let resolved = queue.consumeIfReady(
            now: 21.0,
            isSceneActive: true,
            isConnected: false,
            hasPendingApproval: true,
            phoneDictation: false
        )
        #expect(resolved == nil)
        #expect(queue.consumeIfReady(now: 22, isSceneActive: true, isConnected: true,
                                     hasPendingApproval: false, phoneDictation: false) == .phoneDictation)
        #expect(queue.pending == nil)
    }

    @Test("Host-requiring actions wait for active, connected, and approved state")
    func hostActionsWaitUntilReady() {
        var queue = PadPendingExternalActionQueue()
        queue.enqueue(.returnKey, now: 100, ttl: 6)

        #expect(
            queue.consumeIfReady(
                now: 100.5,
                isSceneActive: false,
                isConnected: true,
                hasPendingApproval: false,
                phoneDictation: false
            ) == nil
        )
        #expect(
            queue.consumeIfReady(
                now: 101.0,
                isSceneActive: true,
                isConnected: false,
                hasPendingApproval: false,
                phoneDictation: false
            ) == nil
        )
        #expect(
            queue.consumeIfReady(
                now: 102.0,
                isSceneActive: true,
                isConnected: true,
                hasPendingApproval: true,
                phoneDictation: false
            ) == nil
        )
        #expect(queue.pending != nil)

        let resolved = queue.consumeIfReady(
            now: 103.0,
            isSceneActive: true,
            isConnected: true,
            hasPendingApproval: false,
            phoneDictation: false
        )
        #expect(resolved == .returnKey)
        #expect(queue.pending == nil)
    }

    @Test("Expired actions are dropped even if app later becomes ready")
    func expiresAfterTTL() {
        var queue = PadPendingExternalActionQueue()
        queue.enqueue(.macVoice, now: 50, ttl: 6)

        let expired = queue.consumeIfReady(
            now: 56.01,
            isSceneActive: true,
            isConnected: true,
            hasPendingApproval: false,
            phoneDictation: false
        )
        #expect(expired == nil)
        #expect(queue.pending == nil)
    }

    @Test("Prune expired removes stale requests without discarding fresh ones")
    func pruneExpiredBehavior() {
        var queue = PadPendingExternalActionQueue()
        queue.enqueue(.undo, now: 10, ttl: 4)
        queue.pruneExpired(now: 13.5)
        #expect(queue.pending != nil)

        queue.pruneExpired(now: 14.1)
        #expect(queue.pending == nil)
    }

    @Test("Enqueuing a new action replaces the previous pending request")
    func enqueueReplacesPrevious() {
        var queue = PadPendingExternalActionQueue()
        let first = queue.enqueue(.macVoice, now: 1)
        let second = queue.enqueue(.liveView, now: 2)

        #expect(queue.pending?.id == second.id)
        #expect(queue.pending?.id != first.id)
        #expect(
            queue.consumeIfReady(
                now: 2.5,
                isSceneActive: true,
                isConnected: true,
                hasPendingApproval: false,
                phoneDictation: false
            ) == .liveView
        )
        #expect(queue.pending == nil)
    }

    @Test("Resolves hardware volume action with legacy boolean compatibility")
    func resolveHardwareVolumeAction() {
        #expect(PadHardwareVolumeAction.resolve(storedRawValue: nil, legacyEnabled: false) == .off)
        #expect(PadHardwareVolumeAction.resolve(storedRawValue: nil, legacyEnabled: true) == .macVolume)
        #expect(PadHardwareVolumeAction.resolve(storedRawValue: "invalid", legacyEnabled: true) == .macVolume)
        #expect(PadHardwareVolumeAction.resolve(storedRawValue: "off", legacyEnabled: true) == .off)
        #expect(PadHardwareVolumeAction.resolve(storedRawValue: "voiceInput", legacyEnabled: false) == .voiceInput)
        #expect(PadHardwareVolumeAction.resolve(storedRawValue: "macVolume", legacyEnabled: false) == .macVolume)
    }

    @Test("Volume voice trigger gate suppresses presses inside cooldown and resets cleanly")
    func volumeVoiceTriggerGateBehavior() {
        var gate = PadVolumeVoiceTriggerGate(cooldown: 0.45)
        let first = gate.shouldTrigger(now: 10.0)
        #expect(first)
        let tooSoon = gate.shouldTrigger(now: 10.2)
        #expect(!tooSoon)
        let stillTooSoon = gate.shouldTrigger(now: 10.44)
        #expect(!stillTooSoon)
        let afterCooldown = gate.shouldTrigger(now: 10.45)
        #expect(afterCooldown)

        let suppressedAgain = gate.shouldTrigger(now: 10.6)
        #expect(!suppressedAgain)
        gate.reset()
        let afterReset = gate.shouldTrigger(now: 10.65)
        #expect(afterReset)
    }
}
