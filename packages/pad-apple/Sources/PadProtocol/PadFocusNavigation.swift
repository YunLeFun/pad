import Foundation

/// Navigation direction for on-demand macOS accessibility focus movement.
public enum PadFocusDirection: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
    case up
    case down
    case left
    case right
    case next
    case previous
}

/// Normalized accessibility role category for a focusable macOS control.
public enum PadFocusElementRole: String, Codable, Equatable, Hashable, Sendable {
    case button
    case textInput
    case link
    case checkbox
    case radioButton
    case popUpButton
    case tab
    case menuItem
    case listItem
    case slider
    case other

    public var displayName: String {
        switch self {
        case .button: "按钮"
        case .textInput: "输入框"
        case .link: "链接"
        case .checkbox: "复选框"
        case .radioButton: "单选项"
        case .popUpButton: "下拉菜单"
        case .tab: "标签"
        case .menuItem: "菜单项"
        case .listItem: "列表项"
        case .slider: "滑块"
        case .other: "控件"
        }
    }

    public var isTextInput: Bool {
        self == .textInput
    }
}

/// Compact description of the currently highlighted macOS element.
public struct PadFocusElementSummary: Codable, Equatable, Sendable {
    public let title: String
    public let role: PadFocusElementRole
    public let index: Int
    public let totalCount: Int
    public let isEnabled: Bool

    public init(
        title: String,
        role: PadFocusElementRole,
        index: Int,
        totalCount: Int,
        isEnabled: Bool = true
    ) {
        self.title = title
        self.role = role
        self.index = index
        self.totalCount = totalCount
        self.isEnabled = isEnabled
    }
}

/// Availability and runtime status of on-demand accessibility focus navigation.
public enum PadFocusNavStatus: String, Codable, Equatable, Sendable {
    case inactive
    case active
    case empty
    case permissionDenied
    case unavailable
}

/// Host-published focus navigation snapshot sent to the iOS controller.
public struct PadFocusNavState: Codable, Equatable, Sendable {
    public let status: PadFocusNavStatus
    public let appName: String?
    public let current: PadFocusElementSummary?
    public let message: String?
    public let boundaryHit: Bool?

    public static let inactive = PadFocusNavState(status: .inactive)

    public init(
        status: PadFocusNavStatus,
        appName: String? = nil,
        current: PadFocusElementSummary? = nil,
        message: String? = nil,
        boundaryHit: Bool? = nil
    ) {
        self.status = status
        self.appName = appName
        self.current = current
        self.message = message
        self.boundaryHit = boundaryHit
    }
}

/// Only button captions and a short description cross the paired connection.
public struct PadDialogPrompt: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let bundleID: String
    public let summary: String?
    public let confirm: String?
    public let cancel: String?

    public init(id: UUID, bundleID: String, summary: String?, confirm: String?, cancel: String?) {
        self.id = id
        self.bundleID = bundleID
        self.summary = summary
        self.confirm = confirm
        self.cancel = cancel
    }

    public func label(for action: PadDialogAction) -> String? {
        action == .confirm ? confirm : cancel
    }
}
