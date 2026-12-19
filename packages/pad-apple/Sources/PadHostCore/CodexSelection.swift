#if os(macOS)
import AppKit
import PadProtocol

/// Only inspect the foreground window shell and top-level document metadata.
/// No traversal into web content, no screen capture and no focus changes.
enum CodexSelection: Equatable, Sendable {
    case id(UUID)
    case title(String)

    static func parse(documents: [URL], title: String?) -> Self? {
        let ids = Set(documents.compactMap { url -> UUID? in
            guard let scheme = url.scheme?.lowercased(), ["codex", "app", "chatgpt"].contains(scheme) else { return nil }
            var components = url.pathComponents.filter { $0 != "/" }
            if let host = url.host, ["threads", "local", "thread"].contains(host) { components.insert(host, at: 0) }
            guard components.count == 2, ["threads", "local", "thread"].contains(components[0]) else { return nil }
            return UUID(uuidString: components[1])
        })
        if ids.count == 1, let id = ids.first { return .id(id) }
        guard ids.isEmpty, var name = title?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        for app in ["Codex", "ChatGPT"] {
            for separator in [" — ", " - ", " – "] {
                if name.hasSuffix(separator + app) { name.removeLast(separator.count + app.count) }
                if name.hasPrefix(app + separator) { name.removeFirst(separator.count + app.count) }
            }
        }
        guard !["", "Codex", "ChatGPT", "新建会话", "New chat"].contains(name), name.count <= 200 else { return nil }
        return .title(name)
    }

    static func read() -> Self? {
        guard AXIsProcessTrusted(),
              let process = NSRunningApplication.runningApplications(
                withBundleIdentifier: PadAppProfile.codexBundleID
              ).first(where: \.isActive) else { return nil }
        let app = AXUIElementCreateApplication(process.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.12)
        func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
            var result: CFTypeRef?
            AXUIElementCopyAttributeValue(element, attribute as CFString, &result)
            return result
        }
        guard let focused = value(app, kAXFocusedWindowAttribute),
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let window = focused as! AXUIElement
        let title = value(window, kAXTitleAttribute) as? String
        var documents = [URL]()
        func collect(_ node: AXUIElement) {
            for key in [kAXDocumentAttribute, kAXURLAttribute] {
                let raw = value(node, key)
                if let url = raw as? URL { documents.append(url) }
                else if let string = raw as? String, let url = URL(string: string) { documents.append(url) }
            }
        }
        collect(window)
        let deadline = ContinuousClock.now + .milliseconds(320)
        var pending = [window]
        for _ in 0..<48 {
            guard let node = pending.popLast(), ContinuousClock.now < deadline else { break }
            let role = value(node, kAXRoleAttribute) as? String
            if role == "AXWebArea" {
                collect(node)
            } else if [kAXWindowRole, kAXGroupRole, kAXScrollAreaRole, kAXSplitGroupRole].contains(role ?? ""),
                      let children = value(node, kAXChildrenAttribute) as? [AXUIElement] {
                pending.append(contentsOf: children.prefix(24).reversed())
            }
        }
        guard process.isActive, let current = value(app, kAXFocusedWindowAttribute),
              CFEqual(current, window) else { return nil }
        return parse(documents: documents, title: title)
    }
}
#endif
