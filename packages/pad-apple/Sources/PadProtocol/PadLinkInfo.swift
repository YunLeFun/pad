import Foundation

/// High-level physical or wireless transport medium carrying a YunPad session.
public enum PadLinkMedium: String, Equatable, Hashable, Sendable {
    case usbOrWired
    case wifiLAN
    case peerToPeer
    case loopback
    case unknown

    public var requiresPeerToPeer: Bool {
        self == .peerToPeer
    }

    public var displayName: String {
        switch self {
        case .usbOrWired: "USB / 有线直连"
        case .wifiLAN: "局域网 Wi-Fi"
        case .peerToPeer: "点对点直连 (AWDL)"
        case .loopback: "本机回环"
        case .unknown: "本地网络"
        }
    }

    public var shortLabel: String {
        switch self {
        case .usbOrWired: "USB"
        case .wifiLAN: "Wi-Fi"
        case .peerToPeer: "AWDL"
        case .loopback: "本机"
        case .unknown: "本地"
        }
    }
}

/// Snapshot of the active transport path used for internal diagnostics and P2P scheduling.
public struct PadLinkInfo: Equatable, Hashable, Sendable {
    public let medium: PadLinkMedium
    public let interfaceName: String?
    public let remoteAddress: String?
    public let peerToPeerActive: Bool

    public init(
        medium: PadLinkMedium,
        interfaceName: String? = nil,
        remoteAddress: String? = nil,
        peerToPeerActive: Bool = false
    ) {
        self.medium = medium
        self.interfaceName = interfaceName
        self.remoteAddress = remoteAddress
        self.peerToPeerActive = peerToPeerActive
    }

    public static func classify(
        interfaceName: String?,
        isWired: Bool,
        isWiFi: Bool,
        isLoopback: Bool,
        remoteAddress: String?,
        peerToPeerEnabled: Bool
    ) -> PadLinkInfo {
        let lower = interfaceName?.lowercased()
        let medium: PadLinkMedium
        if let lower, lower.hasPrefix("awdl") || lower.hasPrefix("llw") {
            medium = .peerToPeer
        } else if isLoopback || (lower?.hasPrefix("lo") == true) {
            medium = .loopback
        } else if isWired || (lower?.hasPrefix("anpi") == true) || (lower?.hasPrefix("bridge") == true) {
            medium = .usbOrWired
        } else if isWiFi {
            medium = .wifiLAN
        } else if let lower, lower.hasPrefix("en"), lower != "en0" {
            medium = .usbOrWired
        } else {
            medium = .unknown
        }
        return PadLinkInfo(
            medium: medium,
            interfaceName: interfaceName,
            remoteAddress: remoteAddress,
            peerToPeerActive: peerToPeerEnabled || medium == .peerToPeer
        )
    }
}
