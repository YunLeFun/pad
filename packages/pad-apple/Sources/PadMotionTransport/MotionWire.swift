import CryptoKit
import Foundation
import Network
import PadProtocol

public struct MotionWire: Sendable {
    private let key: SymmetricKey

    public init(key: Data) { self.key = SymmetricKey(data: key) }

    public static func newKey() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    public static func parameters() -> NWParameters {
        let parameters = NWParameters.udp
        parameters.includePeerToPeer = !UserDefaults.standard.bool(forKey: "yunpad.localNetworkOnly")
        parameters.serviceClass = .responsiveData
        return parameters
    }

    // Six big-endian 64-bit words and a SHA-256 authentication tag.
    public func encode(_ sample: PadMotionSnapshot) -> Data {
        var data = Data(capacity: 80)
        for word in [sample.epoch, sample.sequence, sample.x.bitPattern, sample.y.bitPattern,
                     sample.scrollX.bitPattern, sample.scrollY.bitPattern] {
            withUnsafeBytes(of: word.bigEndian) { data.append(contentsOf: $0) }
        }
        let tag = HMAC<SHA256>.authenticationCode(for: data, using: key)
        data.append(contentsOf: tag)
        return data
    }

    public func decode(_ data: Data) -> PadMotionSnapshot? {
        guard data.count == 80,
              HMAC<SHA256>.isValidAuthenticationCode(data.suffix(32), authenticating: data.prefix(48), using: key)
        else { return nil }
        return data.withUnsafeBytes { bytes in
            func word(_ index: Int) -> UInt64 {
                UInt64(bigEndian: bytes.loadUnaligned(fromByteOffset: index * 8, as: UInt64.self))
            }
            var sample = PadMotionSnapshot(epoch: word(0))
            sample.sequence = word(1)
            sample.x = Double(bitPattern: word(2))
            sample.y = Double(bitPattern: word(3))
            sample.scrollX = Double(bitPattern: word(4))
            sample.scrollY = Double(bitPattern: word(5))
            return sample.valid ? sample : nil
        }
    }
}
