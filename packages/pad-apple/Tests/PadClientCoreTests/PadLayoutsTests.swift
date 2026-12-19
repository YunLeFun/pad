import PadProtocol
import Foundation
import Testing
import PadClientCore

@Test func namedLayoutsPreserveLegacyAndIsolateEdits() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let original = PadActionLayout(order: ["save", "paste"], hidden: ["save"])
    defaults.set(try JSONEncoder().encode(original), forKey: "yunpad.moreLayout")
    var layouts = PadLayouts.load(from: defaults, defaultName: "Default")
    #expect(layouts.current.more == original)
    layouts.current.strip = PadActionLayout(order: ["custom", "new-chat"])
    let first = layouts.current
    layouts.duplicate(name: "Work")
    #expect(layouts.current.strip == first.strip)
    layouts.current.strip.hidden.insert("custom")
    layouts.current.more.hidden.removeAll()
    layouts.current.name = "Coding"
    layouts.save(to: defaults)
    var restored = PadLayouts.load(from: defaults, defaultName: "Default")
    #expect(restored == layouts)
    #expect(restored.current.strip.visible == ["new-chat"])
    restored.select(first.id)
    #expect(restored.current == first)
    restored.deleteCurrent()
    restored.deleteCurrent()
    #expect(restored.items == [layouts.current])
}

@Test func stripResolvesCommandsAndScopeAcrossApps() throws {
    let scoped = PadShortcut(title: "Scoped", key: .k, modifiers: .command, appBundleID: "com.openai.codex")
    let standard = PadStripItem.catalog(profile: .standard, shortcuts: [scoped], bundle: nil)
    let saved = PadActionLayout(order: standard.map(\.id))
    #expect(saved.resolved(available: standard.filter(\.active).map(\.id)).visible == ["app-switch", "prev-tab", "next-tab"])
    let codex = PadStripItem.catalog(profile: .codex, shortcuts: [scoped], bundle: "com.openai.codex").filter(\.active)
    let ids = saved.resolved(available: codex.map(\.id)).visible
    #expect(ids.prefix(2) == ["app-switch", "new-chat"])
    #expect(codex.first { $0.id == "new-chat" }?.key.legend == "⌘N")
    #expect(codex.last?.key == scoped)
    #expect(codex.last?.sensitive == true)
    let other = PadStripItem.catalog(profile: .antigravity, shortcuts: [], bundle: nil)
    #expect(other.first { $0.id == "prev-chat" }?.key.key == .upArrow)
    #expect(other.first { $0.id == "archive-chat" }?.sensitive == true)
}

@Test func touchpadToolsMigrateReorderAndRemainAccessibleWhenUnpinned() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var old = PadLayouts(name: "Old")
    old.current.more.hidden.insert("cut")
    old.save(to: defaults)
    #expect(PadLayouts.load(from: defaults, defaultName: "New").current.tools.visible == ["liveView"])
    defaults.set(true, forKey: "yunpad.showAirMouse")
    var layouts = PadLayouts.load(from: defaults, defaultName: "New")
    #expect(layouts.current.tools.visible == ["liveView", "airMouse"])
    #expect(layouts.current.more == old.current.more)
    layouts.current.tools = .init(order: ["capture", "unknown", "capture", "airMouse"], hidden: ["liveView"])
    #expect(layouts.current.tools.visible == ["capture", "airMouse"])
    let original = layouts.current
    layouts.duplicate(name: "Minimal")
    #expect(layouts.current.tools == original.tools)
    layouts.current.tools.hidden = Set(PadTouchpadTool.ids)
    layouts.save(to: defaults)
    var restored = PadLayouts.load(from: defaults, defaultName: "New")
    #expect(restored.current.tools.visible.isEmpty)
    #expect(restored.current.tools.order == ["capture", "airMouse", "liveView"])
    restored.select(original.id)
    #expect(restored.current == original)
}
