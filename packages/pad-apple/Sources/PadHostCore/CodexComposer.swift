#if os(macOS)
import AppKit
import PadProtocol

enum CodexComposer {
    static func focus() -> Bool {
        guard AXIsProcessTrusted(),
              let process = NSRunningApplication.runningApplications(
                withBundleIdentifier: PadAppProfile.codexBundleID
              ).first(where: \.isActive) else { return false }
        let app = AXUIElementCreateApplication(process.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.3)
        guard let window = element(app, kAXFocusedWindowAttribute) else { return false }

        // Search the native window shell only. Chromium can search the entire
        // transcript for editable controls in a single accessibility request.
        var pending = [window]
        var matches = [AXUIElement]()
        let deadline = ContinuousClock.now + .milliseconds(750)
        while let node = pending.popLast() {
            guard ContinuousClock.now < deadline else { return false }
            if attribute(node, kAXRoleAttribute) as? String == "AXWebArea" {
                let query: [String: Any] = ["AXSearchKey": "AXTextFieldSearchKey",
                                            "AXDirection": "AXDirectionNext", "AXResultsLimit": 32]
                var value: CFTypeRef?
                guard AXUIElementCopyParameterizedAttributeValue(
                    node, "AXUIElementsForSearchPredicate" as CFString, query as CFDictionary, &value
                ) == .success, let fields = value as? [AXUIElement], fields.count < 32 else { return false }
                for field in fields {
                    guard attribute(field, kAXRoleAttribute) as? String == kAXTextAreaRole,
                          let parent = element(field, kAXParentAttribute),
                          isComposer(classes: classes(field), parentClasses: classes(parent)) else { continue }
                    matches.append(field)
                }
            } else if let children = attribute(node, kAXChildrenAttribute) as? [AXUIElement] {
                pending.append(contentsOf: children)
            }
        }
        guard matches.count == 1, let field = matches.first, process.isActive,
              let current = element(app, kAXFocusedWindowAttribute), CFEqual(current, window) else { return false }
        if attribute(field, kAXFocusedAttribute) as? Bool == true { return true }
        guard AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
        else { return false }
        // Chromium publishes the new focus asynchronously on its renderer thread.
        for _ in 0..<12 {
            usleep(10_000)
            if attribute(field, kAXFocusedAttribute) as? Bool == true { return process.isActive }
        }
        return false
    }

    static func isComposer(classes: [String], parentClasses: [String]) -> Bool {
        classes.contains("ProseMirror") && parentClasses.contains { $0.hasPrefix("ComposerLayoutBody-") }
    }

    private static func classes(_ node: AXUIElement) -> [String] {
        attribute(node, "AXDOMClassList") as? [String] ?? []
    }

    private static func element(_ node: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(node, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func attribute(_ node: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(node, name as CFString, &value)
        return value
    }
}
#endif
