import CryptoKit
import Foundation
import Network
import PadProtocol

/// Packet type carried on the encrypted live-view TCP stream.
public enum LiveViewPacketKind: UInt8, Sendable {
    case h264Config = 1
    case h264VideoFrame = 2
}

/// Decoded live-view media packet containing H.264 parameter sets or AVCC NAL units.
public struct LiveViewPacket: Equatable, Sendable {
    public let kind: LiveViewPacketKind
    public let isKeyframe: Bool
    public let width: UInt16
    public let height: UInt16
    public let sequence: UInt64
    public let timestampUs: UInt64
    public let payload: Data

    public init(
        kind: LiveViewPacketKind,
        isKeyframe: Bool,
        width: UInt16,
        height: UInt16,
        sequence: UInt64,
        timestampUs: UInt64,
        payload: Data
    ) {
        self.kind = kind
        self.isKeyframe = isKeyframe
        self.width = width
        self.height = height
        self.sequence = sequence
        self.timestampUs = timestampUs
        self.payload = payload
    }
}

/// Binary container for H.264 SPS and PPS parameter sets.
public struct LiveViewH264ParameterSets: Equatable, Sendable {
    public let sps: [Data]
    public let pps: [Data]

    public init(sps: [Data], pps: [Data]) {
        self.sps = sps
        self.pps = pps
    }

    /// Layout: `[2B spsCount][2B len][bytes]...[2B ppsCount][2B len][bytes]...` (big-endian).
    public func encode() -> Data {
        var data = Data()
        func appendList(_ items: [Data]) {
            let count = UInt16(min(items.count, Int(UInt16.max)))
            withUnsafeBytes(of: count.bigEndian) { data.append(contentsOf: $0) }
            for item in items.prefix(Int(count)) {
                let len = UInt16(min(item.count, Int(UInt16.max)))
                withUnsafeBytes(of: len.bigEndian) { data.append(contentsOf: $0) }
                data.append(item.prefix(Int(len)))
            }
        }
        appendList(sps)
        appendList(pps)
        return data
    }

    public static func decode(_ data: Data) -> LiveViewH264ParameterSets? {
        var offset = 0
        func readUInt16() -> UInt16? {
            guard offset + 2 <= data.count else { return nil }
            let value = data.withUnsafeBytes { bytes in
                UInt16(bigEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
            }
            offset += 2
            return value
        }
        func readList() -> [Data]? {
            guard let count = readUInt16() else { return nil }
            var items: [Data] = []
            items.reserveCapacity(Int(count))
            for _ in 0..<count {
                guard let len = readUInt16() else { return nil }
                let length = Int(len)
                guard length > 0, offset + length <= data.count else { return nil }
                let start = data.startIndex + offset
                items.append(Data(data[start..<(start + length)]))
                offset += length
            }
            return items
        }
        guard let sps = readList(),
              let pps = readList(),
              offset == data.count,
              !sps.isEmpty,
              !pps.isEmpty else {
            return nil
        }
        return LiveViewH264ParameterSets(sps: sps, pps: pps)
    }
}

public enum LiveViewWireError: Error, Equatable, Sendable {
    case invalidPacketLength(Int)
    case invalidHeader
    case unknownPacketKind(UInt8)
    case authenticationFailed
}

/// Encrypted length-prefixed framing and HMAC handshake helper for the live-view media stream.
public struct LiveViewWire: Sendable {
    public static let handshakeMagic = Data("YPLV".utf8)
    public static let handshakeLength = 36
    static let plaintextHeaderLength = 22
    private static let keyframeFlag: UInt8 = 1 << 0

    private let key: SymmetricKey

    public init(key: Data) {
        self.key = SymmetricKey(data: key)
    }

    public static func newKey() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    public static func parameters() -> NWParameters {
        let parameters = NWParameters.tcp
        parameters.serviceClass = .interactiveVideo
        parameters.includePeerToPeer = !UserDefaults.standard.bool(forKey: "yunpad.localNetworkOnly")
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        parameters.defaultProtocolStack.transportProtocol = tcpOptions
        return parameters
    }

    public func makeAuthHandshake(streamID: String) -> Data {
        let message = Data(("YPLV-AUTH-v1:" + streamID).utf8)
        let mac = HMAC<SHA256>.authenticationCode(for: message, using: key)
        var data = Data(capacity: Self.handshakeLength)
        data.append(Self.handshakeMagic)
        data.append(contentsOf: mac)
        return data
    }

    public func verifyAuthHandshake(_ data: Data, streamID: String) -> Bool {
        guard data.count == Self.handshakeLength,
              data.prefix(4) == Self.handshakeMagic else {
            return false
        }
        let message = Data(("YPLV-AUTH-v1:" + streamID).utf8)
        return HMAC<SHA256>.isValidAuthenticationCode(data.suffix(32), authenticating: message, using: key)
    }

    /// Serializes 22-byte header + payload, seals with AES-256-GCM, and prepends a 4-byte big-endian length.
    public func encodeFrame(_ packet: LiveViewPacket) throws -> Data {
        var plaintext = Data(capacity: Self.plaintextHeaderLength + packet.payload.count)
        plaintext.append(packet.kind.rawValue)
        plaintext.append(packet.isKeyframe ? Self.keyframeFlag : 0)
        withUnsafeBytes(of: packet.width.bigEndian) { plaintext.append(contentsOf: $0) }
        withUnsafeBytes(of: packet.height.bigEndian) { plaintext.append(contentsOf: $0) }
        withUnsafeBytes(of: packet.sequence.bigEndian) { plaintext.append(contentsOf: $0) }
        withUnsafeBytes(of: packet.timestampUs.bigEndian) { plaintext.append(contentsOf: $0) }
        plaintext.append(packet.payload)

        let sealed = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealed.combined else {
            throw LiveViewWireError.authenticationFailed
        }
        guard combined.count > 0, combined.count <= PadLiveViewLimits.maxPacketBytes else {
            throw LiveViewWireError.invalidPacketLength(combined.count)
        }

        var frame = Data(capacity: 4 + combined.count)
        let length = UInt32(combined.count).bigEndian
        withUnsafeBytes(of: length) { frame.append(contentsOf: $0) }
        frame.append(combined)
        return frame
    }

    public func decodeSealedBody(_ sealed: Data) throws -> LiveViewPacket {
        guard sealed.count > 0, sealed.count <= PadLiveViewLimits.maxPacketBytes else {
            throw LiveViewWireError.invalidPacketLength(sealed.count)
        }
        let box = try AES.GCM.SealedBox(combined: sealed)
        let plaintext = try AES.GCM.open(box, using: key)
        guard plaintext.count >= Self.plaintextHeaderLength else {
            throw LiveViewWireError.invalidHeader
        }
        return try plaintext.withUnsafeBytes { bytes in
            let rawKind = bytes[0]
            guard let kind = LiveViewPacketKind(rawValue: rawKind) else {
                throw LiveViewWireError.unknownPacketKind(rawKind)
            }
            let flags = bytes[1]
            let isKeyframe = (flags & Self.keyframeFlag) != 0
            let width = UInt16(bigEndian: bytes.loadUnaligned(fromByteOffset: 2, as: UInt16.self))
            let height = UInt16(bigEndian: bytes.loadUnaligned(fromByteOffset: 4, as: UInt16.self))
            let sequence = UInt64(bigEndian: bytes.loadUnaligned(fromByteOffset: 6, as: UInt64.self))
            let timestampUs = UInt64(bigEndian: bytes.loadUnaligned(fromByteOffset: 14, as: UInt64.self))
            let start = plaintext.startIndex + Self.plaintextHeaderLength
            let payload = Data(plaintext[start...])
            return LiveViewPacket(
                kind: kind,
                isKeyframe: isKeyframe,
                width: width,
                height: height,
                sequence: sequence,
                timestampUs: timestampUs,
                payload: payload
            )
        }
    }
}

/// Incremental TCP stream deframer that authenticates and decrypts length-prefixed live-view packets.
public struct LiveViewStreamBuffer: Sendable {
    private let wire: LiveViewWire
    private var storage = Data()

    public init(wire: LiveViewWire) {
        self.wire = wire
    }

    public mutating func append(_ chunk: Data) throws -> [LiveViewPacket] {
        storage.append(chunk)
        var packets: [LiveViewPacket] = []

        while storage.count >= 4 {
            let length = storage.withUnsafeBytes { bytes -> Int in
                Int(UInt32(bigEndian: bytes.loadUnaligned(fromByteOffset: 0, as: UInt32.self)))
            }
            guard length > 0, length <= PadLiveViewLimits.maxPacketBytes else {
                storage.removeAll(keepingCapacity: false)
                throw LiveViewWireError.invalidPacketLength(length)
            }
            let frameLength = 4 + length
            guard storage.count >= frameLength else {
                break
            }
            let bodyStart = storage.startIndex + 4
            let bodyEnd = storage.startIndex + frameLength
            let body = Data(storage[bodyStart..<bodyEnd])
            storage.removeSubrange(storage.startIndex..<bodyEnd)
            packets.append(try wire.decodeSealedBody(body))
        }

        return packets
    }

    public mutating func reset() {
        storage.removeAll(keepingCapacity: false)
    }
}
