import Foundation
import CryptoKit

/// Ephemeral keys exchanged over the approved control session.
public struct MicrophoneWire: Sendable {
    private let secret = Curve25519.KeyAgreement.PrivateKey()
    public init() {}
    public var publicKey: Data { secret.publicKey.rawRepresentation }

    public func channel(peer: Data, id: UUID) throws -> Channel {
        let shared = try secret.sharedSecretFromKeyAgreement(
            with: Curve25519.KeyAgreement.PublicKey(rawRepresentation: peer))
        return Channel(key: shared.hkdfDerivedSymmetricKey(using: SHA256.self,
            salt: Data(id.uuidString.utf8), sharedInfo: Data("yunpad.mic.v1".utf8), outputByteCount: 32))
    }

    /// Ordered 48 kHz mono signed 16-bit PCM on TCP.
    public struct Channel: Sendable {
        fileprivate let key: SymmetricKey
        private var sequence: UInt64 = 0
        fileprivate init(key: SymmetricKey) { self.key = key }
        private var counter: Data { withUnsafeBytes(of: sequence.bigEndian) { Data($0) } }

        public mutating func seal(_ pcm: Data) throws -> Data {
            let packet = try ChaChaPoly.seal(pcm, using: key, authenticating: counter).combined
            sequence += 1
            return packet
        }

        public mutating func open(_ packet: Data) throws -> Data {
            guard (30...32796).contains(packet.count), packet.count.isMultiple(of: 2) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let pcm = try ChaChaPoly.open(ChaChaPoly.SealedBox(combined: packet),
                                          using: key, authenticating: counter)
            sequence += 1
            return pcm
        }
    }
}
