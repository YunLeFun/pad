import LocalAuthentication

@MainActor
enum BiometricAuthService {
    private static var activeContext: LAContext?

    private static var availableBiometry: LABiometryType {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else {
            return .none
        }
        return context.biometryType
    }

    static var biometryLabel: String {
        switch availableBiometry {
        case .faceID: "面容 ID"
        case .touchID: "触控 ID"
        default: "设备密码"
        }
    }

    static var biometrySystemImage: String {
        switch availableBiometry {
        case .faceID: "faceid"
        case .touchID: "touchid"
        default: "lock.shield"
        }
    }

    static func cancelActiveAuthentication() {
        activeContext?.invalidate()
        activeContext = nil
    }

    static func authenticate(
        reason: String,
        requireBiometric: Bool = false
    ) async -> (succeeded: Bool, usedBiometrics: Bool, errorMessage: String?) {
        cancelActiveAuthentication()

        let context = LAContext()
        context.localizedCancelTitle = "取消"
        context.localizedFallbackTitle = ""
        activeContext = context
        defer {
            if activeContext === context {
                activeContext = nil
            }
        }

        let biometricPolicy = LAPolicy.deviceOwnerAuthenticationWithBiometrics
        do {
            var error: NSError?
            if context.canEvaluatePolicy(biometricPolicy, error: &error) {
                do {
                    let ok = try await context.evaluatePolicy(biometricPolicy, localizedReason: reason)
                    return (ok, ok, ok ? nil : "身份验证未通过，请重试。")
                } catch let failure as LAError where !requireBiometric && canUsePasscode(after: failure.code) {
                    // Caller explicitly permits passcode fallback if biometrics become unavailable/locked out.
                }
            } else if requireBiometric {
                if let failure = error as? LAError {
                    throw failure
                }
                return (false, false, "当前设备未启用面容或触控 ID，无法完成此验证。")
            } else if let error, let failure = error as? LAError, !canUsePasscode(after: failure.code) {
                throw failure
            }

            if requireBiometric {
                return (false, false, "此操作必须使用面容或触控 ID 确认。")
            }

            let fallback = LAContext()
            fallback.localizedCancelTitle = "取消"
            activeContext = fallback
            defer {
                if activeContext === fallback {
                    activeContext = nil
                }
            }
            let ok = try await fallback.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            return (ok, false, ok ? nil : "设备验证未通过，请重试。")
        } catch {
            switch (error as? LAError)?.code {
            case .userCancel, .appCancel, .systemCancel:
                return (false, false, "验证已取消，操作未执行。")
            case .biometryNotAvailable, .biometryNotEnrolled:
                return (false, false, requireBiometric ? "请先在系统设置中启用面容或触控 ID。" : "请先在系统设置中启用设备密码。")
            case .biometryLockout:
                return (false, false, "面容/触控 ID 已被暂时锁定，请先解锁手机后再试。")
            case .passcodeNotSet:
                return (false, false, "请先在系统设置中启用设备密码。")
            default:
                return (false, false, "身份验证未通过，请重试。")
            }
        }
    }

    private static func canUsePasscode(after code: LAError.Code) -> Bool {
        switch code {
        case .biometryNotAvailable, .biometryNotEnrolled, .biometryLockout: true
        default: false
        }
    }
}
