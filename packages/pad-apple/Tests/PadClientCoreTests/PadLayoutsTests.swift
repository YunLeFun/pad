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
    #expect(codex.first { $0.id == "new-chat" }?.legend == "⌘N")
    #expect(codex.last?.action == .shortcut(scoped))
    #expect(codex.last?.sensitive == true)
    let other = PadStripItem.catalog(profile: .antigravity, shortcuts: [], bundle: nil)
    #expect(codex[2].command(extendedKeys: false) == .focusCodexComposer)
    #expect(other.first { $0.id == "focus-composer" }?.active == false)
    guard case .shortcut(let previous) = other.first(where: { $0.id == "prev-chat" })?.action else {
        Issue.record("Missing previous chat shortcut")
        return
    }
    #expect(previous.key == .upArrow)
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

@Test func mainPanelPreservesDefaultRowsAndResolvesScopedPins() {
    let available = Set(PadMainPanel.defaults)
    var panel = PadMainPanel()
    #expect(panel.rows(available: available, accessible: false) == [
        ["voice-f6", "return"], ["escape", "tab", "shift-tab", "backspace"],
        ["undo-voice", "copy", "select-all", "more"]
    ])
    panel.order = ["copy", "return", "paste", "copy", "custom-a", "removed", "more"]
    let active = available.union(["paste", "custom-a"])
    #expect(panel.rows(available: active, accessible: false) == [["copy", "return", "paste"], ["custom-a", "more"]])
    #expect(panel.rows(available: available, accessible: true) == [["copy"], ["return"], ["more"]])
    #expect(panel.order.contains("custom-a"))
    #expect(PadMainPanel(order: []).rows(available: active, accessible: false) == [["more"]])
}

@Test func mainPanelMigratesAndPersistsPerLayout() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let old = PadLayouts(name: "Old")
    old.save(to: defaults)
    var layouts = PadLayouts.load(from: defaults, defaultName: "Default")
    #expect(layouts.current.panel.order == PadMainPanel.defaults)
    layouts.current.panel.toggle("voice-f6")
    layouts.current.panel.toggle("paste")
    let original = layouts.current
    layouts.duplicate(name: "Copy")
    #expect(layouts.current.panel == original.panel)
    layouts.current.panel.order = ["backspace", "return"]
    layouts.save(to: defaults)
    var loaded = PadLayouts.load(from: defaults, defaultName: "Default")
    #expect(loaded.current.panel.order == ["backspace", "return"])
    loaded.select(original.id)
    #expect(loaded.current == original)
    #expect(!loaded.current.panel.order.contains("voice-f6"))
    #expect(loaded.current.panel.order.last == "paste")
}

@Test func mainPanelAvoidsAnOrphanedMoreKey() {
    let panel = PadMainPanel(order: PadMainPanel.defaults + ["paste"])
    let available = Set(panel.order)
    let wide = panel.rows(available: available, accessible: false, fitsFive: true)
    #expect(wide.count == 3)
    #expect(wide.last == ["undo-voice", "copy", "select-all", "paste", "more"])
    let narrow = panel.rows(available: available, accessible: false)
    #expect(narrow.last == ["paste", "more"])
    #expect(narrow.flatMap { $0 } == panel.order + ["more"])
}

@Test func codexLayoutRestoresManualChoiceAndPreservesEdits() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var layouts = PadLayouts(name: "Default")
    layouts.duplicate(name: "Codex")
    let manual = layouts.current
    layouts.setCodexActive(true)
    layouts.setCodexActive(true)
    #expect(layouts.items.count == 3)
    #expect(layouts.current.name == "Codex 2")
    #expect(layouts.current.strip.visible.prefix(5) == ["new-chat", "recent-chat", "focus-composer", "history-back", "history-forward"])
    layouts.current.strip.hidden.insert("history-back")
    layouts.current.name = "Work"
    layouts.save(to: defaults)
    var restored = PadLayouts.load(from: defaults, defaultName: "Default")
    #expect(restored.current == manual)
    restored.setCodexActive(true)
    #expect(restored.current == layouts.current)
    restored.setCodexActive(false)
    #expect(restored.current == manual)
    layouts.duplicate(name: "Copy")
    layouts.setCodexActive(false)
    #expect(layouts.current.name == "Copy")
}

@Test func migratesComposerActionWithoutReorderingExistingShortcuts() {
    var layouts = PadLayouts(name: "Default")
    layouts.setCodexActive(true)
    layouts.current.strip = PadActionLayout(order: ["recent-chat", "new-chat", "next-chat"], hidden: ["next-chat"])
    layouts.installCodexLayout()
    layouts.installCodexLayout()
    #expect(layouts.current.strip.visible == ["recent-chat", "new-chat", "focus-composer"])
    layouts.current.strip.hidden.insert("focus-composer")
    layouts.installCodexLayout()
    #expect(layouts.current.strip.visible == ["recent-chat", "new-chat"])
}

@Test func inlinePanelMovesInBothDirectionsAndKeepsInactiveSlots() {
    let available: Set<String> = ["return", "tab", "copy", "more"]
    let initial = PadMainPanel(order: ["return", "inactive", "tab", "copy"])
    var draft = initial
    draft.move("return", to: "copy", available: available)
    #expect(draft.order == ["tab", "inactive", "copy", "return"])
    draft.move("return", to: "tab", available: available)
    #expect(draft == initial)
    for id in ["inactive", "missing", "more", "tab"] {
        draft.move(id, to: "tab", available: available)
        draft.move("tab", to: id, available: available)
    }
    #expect(draft == initial)
}
