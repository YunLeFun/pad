#if os(macOS)
import Foundation

enum VoiceShortcutReader {
    enum Failure: Error {
        case unavailable, disabled, unsupported
    }

    /// Never open the input method's store for writing. Ignore unused capacity, old records and unrelated keys.
    static func read(_ method: MacVoiceInputMethod) throws -> MacVoiceShortcut {
        guard let relativePath = method.settingsFile,
              let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { throw Failure.unavailable }
        let file = directory.appendingPathComponent(relativePath)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let handle = try? FileHandle(forReadingFrom: file) else { throw Failure.unavailable }
        defer { try? handle.close() }
        let limit = 1_048_576
        guard let data = try? handle.read(upToCount: limit + 1), data.count <= limit else { throw Failure.unavailable }
        return try decode(method, data: data)
    }

    static func decode(_ method: MacVoiceInputMethod, data: Data) throws -> MacVoiceShortcut {
        switch method {
        case .doubao:
            let records = try SettingsRecords.read(data, keys: ["d"])
            guard let archive = records["d"], archive.starts(with: "bplist00".utf8),
                  let settings = try? NSKeyedUnarchiver.unarchivedObject(
                    ofClasses: [NSDictionary.self, NSArray.self, NSString.self, NSNumber.self, NSData.self, NSNull.self],
                    from: archive
                  ) as? [String: Any] else { throw Failure.unavailable }
            if settings["isStartASRShortcutEnable"] as? Bool == false { throw Failure.disabled }
            // asrLongPressShortcut* belongs to push-to-talk and cannot toggle a session.
            guard let key = settings["asrShortcutKeyCode"] as? Int,
                  let flags = settings["asrShortcutModifierFlags"] as? UInt64 else { throw Failure.unsupported }
            if key == -1 { throw Failure.disabled }
            // -2 denotes a chord made entirely of modifier keys.
            let keys = key == -2 ? [] : [key]
            guard let shortcut = MacVoiceShortcut(keyCodes: keys, modifierFlags: flags) else { throw Failure.unsupported }
            return shortcut
        case .weType:
            let records = try SettingsRecords.read(data, keys: [
                "voiceToggleHotKey", "voiceToggleShortcut_keyCodes", "voiceToggleShortcut_modifiers",
                "voiceToggleShortcut_tapCount"
            ])
            if let enabled = records["voiceToggleHotKey"], try SettingsRecords.integer(enabled) == 0 {
                throw Failure.disabled
            }
            guard let value = records["voiceToggleShortcut_keyCodes"],
                  let flags = records["voiceToggleShortcut_modifiers"] else { throw Failure.unavailable }
            var reader = SettingsRecords(data: value)
            let codes = try reader.bytes()
            let taps = try records["voiceToggleShortcut_tapCount"].map(SettingsRecords.integer) ?? 1
            guard reader.isAtEnd, let keys = try? JSONDecoder().decode([Int].self, from: codes),
                  let shortcut = MacVoiceShortcut(keyCodes: keys, modifierFlags: UInt64(try SettingsRecords.integer(flags)),
                                                  tapCount: taps) else { throw Failure.unsupported }
            return shortcut
        case .other:
            throw Failure.unavailable
        }
    }

    /// Read the length-prefixed key/value records in an unencrypted MMKV snapshot, including tombstones.
    private struct SettingsRecords {
        let data: Data
        var cursor = 0
        var isAtEnd: Bool { cursor == data.count }

        static func read(_ data: Data, keys: Set<String>) throws -> [String: Data] {
            guard data.count >= 4 else { throw Failure.unavailable }
            let length = Int(data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) })
            guard length <= data.count - 4 else { throw Failure.unavailable }
            var reader = Self(data: data.subdata(in: 4..<(4 + length)))
            _ = try reader.varint() // The first varint is a reserved size placeholder.
            var result: [String: Data] = [:]
            while !reader.isAtEnd {
                let key = try reader.bytes()
                let value = try reader.bytes()
                guard !key.isEmpty else { throw Failure.unavailable }
                if key.count <= 64, let name = String(data: key, encoding: .utf8), keys.contains(name) {
                    result[name] = value.isEmpty ? nil : value
                }
            }
            return result
        }

        static func integer(_ data: Data) throws -> Int {
            var reader = Self(data: data)
            let value = try reader.varint()
            guard reader.isAtEnd else { throw Failure.unsupported }
            return value
        }

        mutating func bytes() throws -> Data {
            let count = try varint()
            guard count <= data.count - cursor else { throw Failure.unavailable }
            defer { cursor += count }
            return data.subdata(in: cursor..<(cursor + count))
        }

        mutating func varint() throws -> Int {
            var value = 0
            for shift in stride(from: 0, through: 28, by: 7) {
                guard !isAtEnd else { throw Failure.unavailable }
                let byte = data[cursor]
                cursor += 1
                guard shift != 28 || byte <= 15 else { throw Failure.unavailable }
                value |= Int(byte & 0x7f) << shift
                if byte & 0x80 == 0 { return value }
            }
            throw Failure.unavailable
        }
    }
}
#endif
