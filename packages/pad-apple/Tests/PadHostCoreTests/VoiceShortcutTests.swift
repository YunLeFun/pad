#if os(macOS)
import CoreGraphics
import Foundation
import Testing
@testable import PadHostCore
import PadProtocol

@Suite("Voice shortcut adapters")
struct VoiceShortcutTests {
    private func varint(_ value: Int) -> Data {
        var result = Data()
        var remaining = value
        while remaining >= 128 {
            result.append(UInt8(remaining & 127) | 128)
            remaining >>= 7
        }
        result.append(UInt8(remaining))
        return result
    }

    private func bytes(_ value: Data) -> Data { varint(value.count) + value }

    private func snapshot(_ entries: [(String, Data)]) -> Data {
        var payload = Data([0xff, 0xff, 0xff, 0x07])
        for (key, value) in entries {
            payload += bytes(Data(key.utf8)) + bytes(value)
        }
        return withUnsafeBytes(of: UInt32(payload.count).littleEndian) { Data($0) } + payload
    }

    private func doubao(key: Int, flags: Int = 0, enabled: Bool = true) throws -> Data {
        try NSKeyedArchiver.archivedData(withRootObject: [
            "asrLongPressShortcutKeyCode": 63, "asrLongPressShortcutModifierFlags": 0,
            "isStartASRShortcutEnable": enabled, "asrShortcutKeyCode": key, "asrShortcutModifierFlags": flags
        ], requiringSecureCoding: true)
    }

    @Test func doubaoUsesLatestToggleAndPreservesRightOption() throws {
        let data = try snapshot([("d", doubao(key: 97)), ("d", doubao(key: 61))]) + Data(repeating: 0, count: 256)
        let shortcut = try VoiceShortcutReader.decode(.doubao, data: data)
        #expect(shortcut.label == "右⌥")
        #expect(shortcut.eventSpecs == [
            .flagsChanged(keyCode: 61, flagsRawValue: 0x80040, delayAfterUs: 40_000),
            .flagsChanged(keyCode: 61, flagsRawValue: 0, delayAfterUs: 0)
        ])
    }

    @Test func doubaoModifierOnlyAndCustomChords() throws {
        let modifiers = try VoiceShortcutReader.decode(.doubao, data: snapshot([("d", doubao(key: -2, flags: 0xc0021))]))
        #expect(modifiers.keyCodes == [59, 58])
        let shortcut = try VoiceShortcutReader.decode(.doubao, data: snapshot([("d", doubao(key: 9, flags: 0xc0041))]))
        #expect(shortcut.keyCodes == [59, 61, 9])
        #expect(shortcut.eventSpecs == [
            .flagsChanged(keyCode: 59, flagsRawValue: 0x40001, delayAfterUs: 12_000),
            .flagsChanged(keyCode: 61, flagsRawValue: 0xc0041, delayAfterUs: 12_000),
            .keyDown(keyCode: 9, flagsRawValue: 0xc0041, delayAfterUs: 25_000),
            .keyUp(keyCode: 9, flagsRawValue: 0xc0041, delayAfterUs: 12_000),
            .flagsChanged(keyCode: 61, flagsRawValue: 0x40001, delayAfterUs: 12_000),
            .flagsChanged(keyCode: 59, flagsRawValue: 0, delayAfterUs: 0)
        ])
    }

    @Test func weTypeIgnoresPushToTalkAndHonorsTapCount() throws {
        let records = [("voicePTTShortcut_keyCodes", bytes(Data("[63]".utf8))),
                       ("voiceToggleShortcut_keyCodes", bytes(Data("[97]".utf8))),
                       ("voiceToggleShortcut_modifiers", varint(0))]
        #expect(try VoiceShortcutReader.decode(.weType, data: snapshot(records)) == .f6)
        let updated = records + [("voiceToggleShortcut_keyCodes", bytes(Data("[63,49]".utf8))),
                                 ("voiceToggleShortcut_tapCount", varint(2))]
        let shortcut = try VoiceShortcutReader.decode(.weType, data: snapshot(updated))
        #expect(shortcut.label == "双击 Fn + 空格")
        #expect(shortcut.eventSpecs.count == 8)
        #expect(shortcut.eventSpecs[3] == .flagsChanged(keyCode: 63, flagsRawValue: 0, delayAfterUs: 80_000))
        #expect(shortcut.eventSpecs.last == .flagsChanged(keyCode: 63, flagsRawValue: 0, delayAfterUs: 0))
        #expect(throws: VoiceShortcutReader.Failure.disabled) {
            try VoiceShortcutReader.decode(.weType, data: snapshot(updated + [("voiceToggleHotKey", varint(0))]))
        }
        #expect(throws: VoiceShortcutReader.Failure.unavailable) {
            try VoiceShortcutReader.decode(.weType, data: snapshot(updated + [("voiceToggleShortcut_keyCodes", Data())]))
        }
    }

    @Test func neverFallsBackToAnUnrelatedShortcut() throws {
        for data in [Data(), Data([0xff, 0xff, 0xff, 0xff]), Data([1, 0, 0, 0, 128]),
                     snapshot([("d", Data("bplist00junk".utf8))]), try snapshot([("d", doubao(key: 97))]).dropLast(2)] {
            #expect(throws: (any Error).self) { try VoiceShortcutReader.decode(.doubao, data: data) }
        }
        let disabled = try snapshot([("d", doubao(key: 61, enabled: false))])
        #expect(throws: VoiceShortcutReader.Failure.disabled) { try VoiceShortcutReader.decode(.doubao, data: disabled) }
        for keys in [[], [999], [0], [61, 61], [58, 61], [55, 0, 1]] {
            #expect(MacVoiceShortcut(keyCodes: keys) == nil)
        }
        #expect(MacVoiceShortcut(keyCodes: [61], modifierFlags: 1 << 40) == nil)
        #expect(MacVoiceShortcut(keyCodes: [61], tapCount: 3) == nil)
    }

    @Test func missingAccessibilityPermissionDoesNotPostEvents() {
        let injector = MacCGEventInjector(
            accessibilityProvider: { false },
            eventBuilder: { _ in Issue.record("Unexpected event creation"); return nil },
            eventPoster: { _ in Issue.record("Unexpected keyboard event") }
        )
        let result = injector.executeVoiceShortcut(.f6)
        #expect(!result.ok)
        #expect(result.message?.contains("辅助功能") == true)
    }

    @Test func buildsEveryReleaseBeforePostingAnyPress() throws {
        let shortcut = try #require(MacVoiceShortcut(keyCodes: [61, 9]))
        let injector = MacCGEventInjector(
            accessibilityProvider: { true },
            eventBuilder: { spec in
                if case .flagsChanged(_, 0, _) = spec { return nil }
                return CGEvent(source: nil)
            },
            eventPoster: { _ in Issue.record("A failed sequence must post no events") }
        )
        #expect(!injector.executeVoiceShortcut(shortcut).ok)
    }

    @Test func configurationPersistsManualKeysWithoutCachingDetectedValues() throws {
        let defaults = makeInMemoryTestDefaults(suite: UUID().uuidString)
        defaults.set("fnSpace", forKey: "yunpad.macVoiceShortcut")
        let legacy = MacVoiceConfiguration.load(from: defaults)
        #expect(legacy.localShortcut?.keyCodes == [63, 49])
        #expect(legacy.shortcut == .f6)
        let custom = try #require(MacVoiceShortcut(keyCodes: [54, 9], tapCount: 2))
        let manual = MacVoiceConfiguration(method: .doubao, manual: custom)
        manual.save(to: defaults)
        #expect(MacVoiceConfiguration.load(from: defaults) == manual)
        MacVoiceConfiguration(method: .weType, manual: .f6).save(to: defaults)
        #expect(MacVoiceConfiguration.manualShortcut(for: .doubao, in: defaults) == custom)
        let detected = MacVoiceConfiguration(method: .doubao, read: { _ in custom })
        detected.save(to: defaults)
        #expect(MacVoiceConfiguration.manualShortcut(for: .doubao, in: defaults) == nil)
        #expect(MacVoiceConfiguration.manualShortcut(for: .weType, in: defaults) == .f6)
        #expect(!MacVoiceConfiguration(method: .other, manual: .f6).supportsPhoneMicrophone)
    }
}
#endif
