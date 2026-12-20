import CryptoKit
import Foundation
import PadProtocol

/// Each approved activation uses a new service UUID and ephemeral key pair.
/// Only public keys and the service UUID are exchanged over the control link.
public struct ReminderPairing: Sendable {
    private let key = Curve25519.KeyAgreement.PrivateKey()
    public init() {}
    public var publicKey: Data { key.publicKey.rawRepresentation }

    public func link(service: UUID, peer: Data) throws -> ReminderLink {
        let remote = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peer)
        let secret = try key.sharedSecretFromKeyAgreement(with: remote)
        let material = secret.hkdfDerivedSymmetricKey(
            using: SHA256.self, salt: Data(service.uuidString.utf8),
            sharedInfo: Data("fun.yunle.pad.reminders.v1".utf8), outputByteCount: 32
        )
        return ReminderLink(service: service, material: material.withUnsafeBytes { Data($0) })
    }
}

public struct ReminderLink: Codable, Sendable {
    public static let signal = "B17E30FD-1146-48CD-AA07-A39C71DEABA2"
    public static let mailbox = "541DBFF4-0D5B-433D-840F-69AE49302C74"
    public let service: UUID
    private let material: Data
    fileprivate init(service: UUID, material: Data) {
        self.service = service
        self.material = material
    }

    public var code: String {
        let digest = HMAC<SHA256>.authenticationCode(for: Data("verify".utf8), using: SymmetricKey(data: material))
        let number = digest.prefix(4).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return String(format: "%06llu", number % 1_000_000)
    }

    public enum Request: Codable, Equatable, Sendable {
        case subscribe(UUID)
        case reply(subscription: UUID, id: UUID, action: PadDialogAction)
        case disable(subscription: UUID)
    }

    public struct Update: Codable, Equatable, Sendable {
        public let subscription: UUID
        public let revision: UInt64
        public let prompt: PadDialogPrompt?
        public let appName: String
        public init(subscription: UUID, revision: UInt64, prompt: PadDialogPrompt?, appName: String) {
            self.subscription = subscription
            self.revision = revision
            self.prompt = prompt
            self.appName = appName
        }
    }

    /// Each connection starts a fresh subscription. Late reads from the
    /// previous connection must not replace or clear a newer notification.
    public struct Inbox: Sendable {
        public let subscription = UUID()
        public private(set) var latest: Update?
        public init() {}

        @discardableResult
        public mutating func accept(_ update: Update) -> Bool {
            guard update.subscription == subscription, update.revision > (latest?.revision ?? 0) else { return false }
            latest = update
            return true
        }

        public func reply(id: UUID, action: PadDialogAction) -> Request? {
            guard let prompt = latest?.prompt, prompt.id == id, prompt.label(for: action) != nil else { return nil }
            return .reply(subscription: subscription, id: id, action: action)
        }
    }

    private enum Failure: Error { case invalidSize }
    private func seal<T: Encodable>(_ value: T, direction: String) throws -> Data {
        let data = try JSONEncoder().encode(value)
        let sealed = try ChaChaPoly.seal(data, using: SymmetricKey(data: material),
                                         authenticating: Data(direction.utf8)).combined
        guard sealed.count <= 512 else { throw Failure.invalidSize }
        return sealed
    }

    private func open<T: Decodable>(_ data: Data, direction: String) throws -> T {
        guard data.count <= 512 else { throw Failure.invalidSize }
        let bytes = try ChaChaPoly.open(ChaChaPoly.SealedBox(combined: data), using: SymmetricKey(data: material),
                                        authenticating: Data(direction.utf8))
        return try JSONDecoder().decode(T.self, from: bytes)
    }

    public func encode(_ request: Request) throws -> Data { try seal(request, direction: "phone") }
    public func request(_ data: Data) throws -> Request { try open(data, direction: "phone") }
    public func update(_ data: Data) throws -> Update { try open(data, direction: "mac") }

    public func encode(_ update: Update) throws -> Data {
        do { return try seal(update, direction: "mac") }
        catch Failure.invalidSize {
            // ATT values are limited to 512 bytes. Never truncate a button label.
            let compact = update.prompt.map {
                PadDialogPrompt(id: $0.id, bundleID: "", summary: nil, confirm: $0.confirm, cancel: $0.cancel)
            }
            return try seal(Update(subscription: update.subscription, revision: update.revision,
                                   prompt: compact, appName: String(update.appName.prefix(12))), direction: "mac")
        }
    }
}
