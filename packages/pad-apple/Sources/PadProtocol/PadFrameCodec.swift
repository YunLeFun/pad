import Foundation

public enum PadFrameError: Error, Equatable, Sendable {
    case frameTooLarge(size: Int, limit: Int)
    case decodingFailed(String)
}

/// Encodes and decodes 4-byte big-endian length-prefixed JSON frames.
public enum PadFrameCodec {
    public static func encodePayload(_ command: PadCommand) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let payload = try encoder.encode(command)
        guard payload.count <= PadServiceConstants.maxFrameSize else {
            throw PadFrameError.frameTooLarge(size: payload.count, limit: PadServiceConstants.maxFrameSize)
        }
        return payload
    }

    public static func encode(_ command: PadCommand) throws -> Data {
        let payload = try encodePayload(command)
        var length = UInt32(payload.count).bigEndian
        var frame = Data(capacity: 4 + payload.count)
        withUnsafeBytes(of: &length) { frame.append(contentsOf: $0) }
        frame.append(payload)
        return frame
    }

    public static func decodePayload(_ payload: Data) throws -> PadCommand {
        do {
            return try JSONDecoder().decode(PadCommand.self, from: payload)
        } catch {
            throw PadFrameError.decodingFailed(error.localizedDescription)
        }
    }
}

/// Streaming reassembly buffer for arbitrary TCP chunk boundaries.
public struct PadFrameBuffer: Sendable {
    private var storage = Data()
    public let maxFrameSize: Int

    public init(maxFrameSize: Int = PadServiceConstants.maxFrameSize) {
        self.maxFrameSize = maxFrameSize
    }

    /// Appends raw incoming bytes for incremental framing via `nextRawPayload(maxLength:)`.
    public mutating func appendBytes(_ chunk: Data) {
        storage.append(chunk)
    }

    /// Returns the next complete length-prefixed raw payload without decoding JSON.
    public mutating func nextRawPayload(maxLength: Int? = nil) throws -> Data? {
        let limit = maxLength ?? maxFrameSize
        guard storage.count >= 4 else { return nil }
        let lengthBytes = storage.prefix(4)
        let length = lengthBytes.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        let frameLength = Int(length)

        guard frameLength <= limit else {
            storage.removeAll(keepingCapacity: false)
            throw PadFrameError.frameTooLarge(size: frameLength, limit: limit)
        }

        let totalNeeded = 4 + frameLength
        guard storage.count >= totalNeeded else {
            return nil
        }

        let start = storage.index(storage.startIndex, offsetBy: 4)
        let end = storage.index(start, offsetBy: frameLength)
        let payload = Data(storage[start..<end])
        storage.removeSubrange(storage.startIndex..<end)
        return payload
    }

    /// Appends incoming stream bytes and returns every complete decoded command.
    public mutating func append(_ chunk: Data) throws -> [PadCommand] {
        appendBytes(chunk)
        var commands: [PadCommand] = []
        while let payload = try nextRawPayload() {
            commands.append(try PadFrameCodec.decodePayload(payload))
        }
        return commands
    }
}
