import Foundation
import Network

/// High-level category for discovery and connection issues shown in the client UI.
public enum PadNetworkIssueKind: Equatable, Sendable {
    case localNetworkDenied
    case transientReset
    case networkUnavailable
    case connectionLost
    case other
}

/// Structured, user-friendly representation of a discovery or connection error.
public struct PadNetworkIssue: Equatable, Sendable {
    public let kind: PadNetworkIssueKind
    public let title: String
    public let guidance: String
    public let technicalDetail: String

    public var suggestsOpenSettings: Bool {
        kind == .localNetworkDenied
    }

    public init(
        kind: PadNetworkIssueKind,
        title: String,
        guidance: String,
        technicalDetail: String
    ) {
        self.kind = kind
        self.title = title
        self.guidance = guidance
        self.technicalDetail = technicalDetail
    }

    public static func from(nwError: NWError, isDiscovery: Bool) -> PadNetworkIssue {
        let detail = nwError.localizedDescription
        switch nwError {
        case let .dns(code):
            switch code {
            case -65570, -65555: // kDNSServiceErr_PolicyDenied, kDNSServiceErr_NoAuth
                return make(kind: .localNetworkDenied, isDiscovery: isDiscovery, technicalDetail: detail)
            case -65569: // kDNSServiceErr_DefunctConnection
                return make(kind: .transientReset, isDiscovery: isDiscovery, technicalDetail: detail)
            default:
                return from(message: detail, isDiscovery: isDiscovery)
            }
        case let .posix(code):
            switch code {
            case .ENETDOWN, .ENETUNREACH, .EHOSTUNREACH, .EHOSTDOWN, .ENETRESET:
                return make(kind: .networkUnavailable, isDiscovery: isDiscovery, technicalDetail: detail)
            case .ECONNREFUSED, .ECONNRESET, .ECONNABORTED, .EPIPE, .ETIMEDOUT, .ENOTCONN:
                return make(kind: .connectionLost, isDiscovery: isDiscovery, technicalDetail: detail)
            case .ECANCELED:
                return make(kind: .transientReset, isDiscovery: isDiscovery, technicalDetail: detail)
            default:
                return from(message: detail, isDiscovery: isDiscovery)
            }
        default:
            return from(message: detail, isDiscovery: isDiscovery)
        }
    }

    public static func from(message: String, isDiscovery: Bool) -> PadNetworkIssue {
        let lower = message.lowercased()
        let kind: PadNetworkIssueKind
        if lower.contains("-65570") || lower.contains("policydenied") || lower.contains("policy denied")
            || lower.contains("-65555") || lower.contains("noauth") {
            kind = .localNetworkDenied
        } else if lower.contains("-65569") || lower.contains("defunct") {
            kind = .transientReset
        } else if lower.contains("network is down") || lower.contains("network down")
            || lower.contains("no route to host") || lower.contains("host is down")
            || lower.contains("unreachable") {
            kind = .networkUnavailable
        } else if lower.contains("refused") || lower.contains("reset by peer")
            || lower.contains("broken pipe") || lower.contains("timed out")
            || lower.contains("not connected") || lower.contains("aborted") {
            kind = .connectionLost
        } else {
            kind = .other
        }
        return make(kind: kind, isDiscovery: isDiscovery, technicalDetail: message)
    }

    public static func hostRejected(message: String) -> PadNetworkIssue {
        PadNetworkIssue(
            kind: .connectionLost,
            title: message.count <= 14 ? message : "连接未通过",
            guidance: message,
            technicalDetail: message
        )
    }

    private static func make(
        kind: PadNetworkIssueKind,
        isDiscovery: Bool,
        technicalDetail: String
    ) -> PadNetworkIssue {
        switch kind {
        case .localNetworkDenied:
            return PadNetworkIssue(
                kind: kind,
                title: "未开启本地网络权限",
                guidance: "请在 iPhone「设置」中为云板开启「本地网络」权限，然后重新搜索。",
                technicalDetail: technicalDetail
            )
        case .transientReset:
            return PadNetworkIssue(
                kind: kind,
                title: isDiscovery ? "搜索连接已重置" : "网络连接已重置",
                guidance: "网络状态刚发生变化（例如从后台切回），请点击重试恢复连接。",
                technicalDetail: technicalDetail
            )
        case .networkUnavailable:
            return PadNetworkIssue(
                kind: kind,
                title: "局域网暂不可用",
                guidance: "请检查 Wi-Fi 是否已开启，并确认 iPhone 与 Mac 处于同一局域网。",
                technicalDetail: technicalDetail
            )
        case .connectionLost:
            return PadNetworkIssue(
                kind: kind,
                title: isDiscovery ? "搜索 Mac 失败" : "与 Mac 连接中断",
                guidance: "请确认 Mac 端云板正在运行，且网络畅通后重试。",
                technicalDetail: technicalDetail
            )
        case .other:
            return PadNetworkIssue(
                kind: kind,
                title: isDiscovery ? "搜索 Mac 受阻" : "连接 Mac 失败",
                guidance: "请确认 Mac 端云板正在运行，并与 iPhone 处于同一局域网。",
                technicalDetail: technicalDetail
            )
        }
    }
}
