import CryptoKit
import Foundation
import PadProtocol
#if os(iOS)
import Security
#endif

public enum ControlWireError: Error, Equatable, Sendable {
    case invalidKeyLength
    case invalidChallengeLength
    case counterExhausted
    case authenticationFailed
}

/// Long-term Ed25519 signing identity proving a paired client owns its `clientID`.
public struct ControlIdentity: Sendable {
    private let privateKey: Curve25519.Signing.PrivateKey

    public init() {
        self.privateKey = Curve25519.Signing.PrivateKey()
    }

    public init(rawRepresentation: Data) throws {
        guard rawRepresentation.count == 32 else {
            throw ControlWireError.invalidKeyLength
        }
        self.privateKey = try Curve25519.Signing.PrivateKey(rawRepresentation: rawRepresentation)
    }

    public var rawRepresentation: Data {
        privateKey.rawRepresentation
    }

    public var publicKey: Data {
        privateKey.publicKey.rawRepresentation
    }

    public func sign(_ transcript: Data) throws -> Data {
        try privateKey.signature(for: transcript)
    }

    public static func verify(signature: Data, over transcript: Data, publicKey: Data) -> Bool {
        guard publicKey.count == 32,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey) else {
            return false
        }
        return key.isValidSignature(signature, for: transcript)
    }

    /// Persists the signing key in Keychain on iOS. On macOS/tests, returns an in-memory identity
    /// so non-interactive test runs never trigger Legacy Login Keychain prompts.
    public static func loadOrCreate(clientID: String) -> ControlIdentity {
        #if os(iOS)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "fun.yunle.pad.control.identity",
            kSecAttrAccount as String: clientID,
        ]
        var match = query
        match[kSecReturnData as String] = true
        var result: CFTypeRef?
        if SecItemCopyMatching(match as CFDictionary, &result) == errSecSuccess,
           let raw = result as? Data,
           let existing = try? ControlIdentity(rawRepresentation: raw) {
            return existing
        }
        let created = ControlIdentity()
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = created.rawRepresentation
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        _ = SecItemAdd(item as CFDictionary, nil)
        return created
        #else
        return ControlIdentity()
        #endif
    }
}

/// Ephemeral X25519 handshake deriving directional ChaCha20-Poly1305 control-channel keys.
public struct ControlHandshake: Sendable {
    private let ephemeral = Curve25519.KeyAgreement.PrivateKey()

    public init() {}

    public var publicKey: Data {
        ephemeral.publicKey.rawRepresentation
    }

    public static func randomChallenge() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    public static func authTranscript(
        clientID: String,
        clientEphemeralPublicKey: Data,
        serverEphemeralPublicKey: Data,
        challenge: Data
    ) -> Data {
        var transcript = Data()
        transcript.append(Data("fun.yunle.pad.auth.v1".utf8))
        let clientIDBytes = Data(clientID.utf8)
        var len = UInt32(clientIDBytes.count).bigEndian
        withUnsafeBytes(of: &len) { transcript.append(contentsOf: $0) }
        transcript.append(clientIDBytes)
        transcript.append(clientEphemeralPublicKey)
        transcript.append(serverEphemeralPublicKey)
        transcript.append(challenge)
        return transcript
    }

    public func deriveChannel(
        peerEphemeralPublicKey: Data,
        challenge: Data,
        isServer: Bool
    ) throws -> ControlChannel {
        guard peerEphemeralPublicKey.count == 32 else {
            throw ControlWireError.invalidKeyLength
        }
        guard challenge.count == 32 else {
            throw ControlWireError.invalidChallengeLength
        }
        let remote = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerEphemeralPublicKey)
        let secret = try ephemeral.sharedSecretFromKeyAgreement(with: remote)
        let c2s = secret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: challenge,
            sharedInfo: Data("fun.yunle.pad.control.v2.c2s".utf8),
            outputByteCount: 32
        )
        let s2c = secret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: challenge,
            sharedInfo: Data("fun.yunle.pad.control.v2.s2c".utf8),
            outputByteCount: 32
        )
        return ControlChannel(
            sendKey: isServer ? s2c : c2s,
            receiveKey: isServer ? c2s : s2c
        )
    }
}

/// Ordered AEAD framing channel over TCP using directional keys and strict monotonic nonces.
public struct ControlChannel: Sendable {
    public static let overheadBytes = 28 // 12-byte nonce + 16-byte Poly1305 tag

    private let sendKey: SymmetricKey
    private let receiveKey: SymmetricKey
    private var sendCounter: UInt64 = 0
    private var receiveCounter: UInt64 = 0

    fileprivate init(sendKey: SymmetricKey, receiveKey: SymmetricKey) {
        self.sendKey = sendKey
        self.receiveKey = receiveKey
    }

    private static func nonceAndAAD(for counter: UInt64) throws -> (ChaChaPoly.Nonce, Data) {
        var aad = Data(capacity: 8)
        var be = counter.bigEndian
        withUnsafeBytes(of: &be) { aad.append(contentsOf: $0) }
        var nonceData = Data(repeating: 0, count: 4)
        nonceData.append(aad)
        let nonce = try ChaChaPoly.Nonce(data: nonceData)
        return (nonce, aad)
    }

    public mutating func sealFrame(_ command: PadCommand) throws -> Data {
        guard sendCounter < UInt64.max else {
            throw ControlWireError.counterExhausted
        }
        let plaintext = try PadFrameCodec.encodePayload(command)
        let (nonce, aad) = try Self.nonceAndAAD(for: sendCounter)
        let sealed = try ChaChaPoly.seal(plaintext, using: sendKey, nonce: nonce, authenticating: aad).combined
        sendCounter += 1
        var length = UInt32(sealed.count).bigEndian
        var frame = Data(capacity: 4 + sealed.count)
        withUnsafeBytes(of: &length) { frame.append(contentsOf: $0) }
        frame.append(sealed)
        return frame
    }

    public mutating func openPayload(_ sealedBody: Data) throws -> PadCommand {
        guard receiveCounter < UInt64.max else {
            throw ControlWireError.counterExhausted
        }
        let maxSealedLength = PadServiceConstants.maxFrameSize + Self.overheadBytes
        guard sealedBody.count >= Self.overheadBytes, sealedBody.count <= maxSealedLength else {
            throw ControlWireError.authenticationFailed
        }
        let (expectedNonce, aad) = try Self.nonceAndAAD(for: receiveCounter)
        guard Data(sealedBody.prefix(12)) == Data(expectedNonce) else {
            throw ControlWireError.authenticationFailed
        }
        let box = try ChaChaPoly.SealedBox(combined: sealedBody)
        let plaintext = try ChaChaPoly.open(box, using: receiveKey, authenticating: aad)
        receiveCounter += 1
        return try PadFrameCodec.decodePayload(plaintext)
    }
}
