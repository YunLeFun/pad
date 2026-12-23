import PadProtocol
import Foundation
import Testing
import PadClientCore

@Test func namedLayoutsPreserveLegacyAndIsolateEdits() throws {
    let suite = UUID().uuidString
    let defaults = makeInMemoryTestDefaults(suite: suite)
    defer { cleanupTestDefaults(defaults, suite: suite) }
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

@Test func paseoUsesOrderedTabsAndSeparateRecentSwitcher() {
    let profile = PadAppProfile.resolve(frontmostAppName: nil, bundleIdentifier: "sh.paseo.desktop")
    #expect(profile.kind == .paseo)
    #expect(PadAppProfile.resolve(frontmostAppName: "Paseo", bundleIdentifier: nil).kind == .paseo)
    #expect(PadAppProfile.resolve(frontmostAppName: "Paseo", bundleIdentifier: "other.app").kind == .standard)

    let items = PadStripItem.catalog(profile: profile, shortcuts: [], bundle: "sh.paseo.desktop").filter(\.active)
    #expect(items.map(\.title) == ["智能确认", "切换应用", "上一会话", "下一会话", "上一标签", "下一标签", "最近会话"])
    #expect(items.map(\.legend) == ["下一步/提交", "⌘Tab", "⌘[", "⌘]", "⇧⌘[", "⇧⌘]", "⌃Tab"])
    #expect(items.allSatisfy { $0.command(extendedKeys: true) != nil })
    #expect(items.filter { $0.command(extendedKeys: false) != nil }.map(\.id) == ["smart-confirm", "app-switch", "paseo-recent"])
    let catalog = PadStripItem.catalog(profile: .standard, shortcuts: [], bundle: nil)
    #expect(catalog.first { $0.id == "paseo-recent" }?.active == false)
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
    #expect(PadLayouts.codexStrip.visible.contains("archive-chat"))
    #expect(ids.filter { $0 == "archive-chat" }.count == 1)
    let archive = try #require(codex.first { $0.id == "archive-chat" })
    #expect(archive.sensitive)
    #expect(archive.action == .archiveThread)
    #expect(archive.command(extendedKeys: true) == nil)
    #expect(archive.legend == "当前会话")
    #expect(codex.last?.action == .shortcut(scoped))
    #expect(codex.last?.sensitive == true)
    let other = PadStripItem.catalog(profile: .antigravity, shortcuts: [], bundle: nil)
    #expect(codex.first { $0.id == "focus-composer" }?.command(extendedKeys: false) == .focusCodexComposer)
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
    let defaults = makeInMemoryTestDefaults(suite: suite)
    defer { cleanupTestDefaults(defaults, suite: suite) }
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
        ["voice-f6", "return"], ["escape", "tab", "undo-voice", "backspace"],
        ["select-all", "copy", "find", "more"]
    ])
    panel.order = ["copy", "return", "shift-tab", "copy", "custom-a", "removed", "more"]
    let active = available.union(["shift-tab", "custom-a"])
    #expect(panel.rows(available: active, accessible: false) == [["copy", "return", "shift-tab"], ["custom-a", "more"]])
    #expect(panel.rows(available: available, accessible: true) == [["copy"], ["return"], ["more"]])
    #expect(panel.order.contains("custom-a"))
    #expect(PadMainPanel(order: []).rows(available: active, accessible: false) == [["more"]])
}

@Test func mainPanelMigratesAndPersistsPerLayout() throws {
    let suite = UUID().uuidString
    let defaults = makeInMemoryTestDefaults(suite: suite)
    defer { cleanupTestDefaults(defaults, suite: suite) }
    let old = PadLayouts(name: "Old")
    old.save(to: defaults)
    var layouts = PadLayouts.load(from: defaults, defaultName: "Default")
    #expect(layouts.current.panel.order == PadMainPanel.defaults)
    layouts.current.panel.toggle("voice-f6")
    layouts.current.panel.toggle("shift-tab")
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
    #expect(loaded.current.panel.order.last == "shift-tab")
}

@Test func mainPanelAvoidsAnOrphanedMoreKey() {
    let panel = PadMainPanel(order: PadMainPanel.defaults + ["shift-tab"])
    let available = Set(panel.order)
    let wide = panel.rows(available: available, accessible: false, fitsFive: true)
    #expect(wide.count == 3)
    #expect(wide.last == ["select-all", "copy", "find", "shift-tab", "more"])
    let narrow = panel.rows(available: available, accessible: false)
    #expect(narrow.last == ["shift-tab", "more"])
    #expect(narrow.flatMap { $0 } == panel.order + ["more"])
}

@Test func codexLayoutRestoresManualChoiceAndPreservesEdits() throws {
    let suite = UUID().uuidString
    let defaults = makeInMemoryTestDefaults(suite: suite)
    defer { cleanupTestDefaults(defaults, suite: suite) }
    var layouts = PadLayouts(name: "Default")
    layouts.duplicate(name: "Codex")
    let manual = layouts.current
    layouts.activate(.codex)
    layouts.activate(.codex)
    #expect(layouts.items.count == 3)
    #expect(layouts.current.name == "Codex 2")
    #expect(layouts.current.strip.visible.prefix(5) == ["new-chat", "recent-chat", "focus-composer", "history-back", "history-forward"])
    layouts.current.strip.hidden.insert("history-back")
    layouts.current.name = "Work"
    layouts.save(to: defaults)
    var restored = PadLayouts.load(from: defaults, defaultName: "Default")
    #expect(restored.current == manual)
    restored.activate(.codex)
    #expect(restored.current == layouts.current)
    restored.activate(nil)
    #expect(restored.current == manual)
    layouts.duplicate(name: "Copy")
    layouts.activate(nil)
    #expect(layouts.current.name == "Copy")
}

@Test func migratesComposerActionWithoutReorderingExistingShortcuts() {
    var layouts = PadLayouts(name: "Default")
    layouts.activate(.codex)
    layouts.current.strip = PadActionLayout(order: ["recent-chat", "new-chat", "next-chat"], hidden: ["next-chat"])
    layouts.installLibrary()
    layouts.installLibrary()
    #expect(layouts.current.strip.visible == ["recent-chat", "new-chat", "focus-composer"])
    layouts.current.strip.hidden.insert("focus-composer")
    layouts.installLibrary()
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

@Test func libraryRestoresManualLayoutAcrossConsecutiveApps() throws {
    var layouts = PadLayouts(name: "Default")
    let original = layouts.current
    layouts.installLibrary()
    layouts.installLibrary()
    #expect(layouts.items.count == 4)
    #expect(!layouts.canDeleteCurrent)
    layouts.activate(.codex)
    layouts.activate(.paseo)
    #expect(layouts.current.strip.visible == ["smart-confirm", "paseo-prev", "paseo-next", "paseo-recent", "prev-tab", "next-tab", "app-switch"])
    layouts.current.strip.hidden.insert("next-tab")
    layouts.current.panel = PadMainPanel(order: ["tab", "return"])
    let paseo = layouts.current
    layouts.activate(.antigravity)
    #expect(layouts.current.strip.visible == ["new-chat", "prev-chat", "next-chat", "search-chat", "archive-chat", "app-switch"])
    #expect(layouts.current.panel == original.panel)
    #expect(!layouts.canDeleteCurrent)
    layouts.current.name = "AG"
    layouts.installLibrary()
    layouts.activate(.paseo)
    #expect(layouts.current == paseo)
    let suite = UUID().uuidString
    let defaults = makeInMemoryTestDefaults(suite: suite)
    defer { cleanupTestDefaults(defaults, suite: suite) }
    layouts.save(to: defaults)
    var restored = PadLayouts.load(from: defaults, defaultName: "Default")
    #expect(restored.current == original)
    restored.activate(.paseo)
    #expect(restored.current == paseo)
    restored.activate(.antigravity)
    #expect(restored.current.name == "AG")
    restored.activate(nil)
    #expect(restored.current == original)
    restored.duplicate(name: "Manual")
    restored.activate(.paseo)
    restored.activate(.antigravity)
    restored.activate(nil)
    #expect(restored.current.name == "Manual")
    restored.deleteCurrent()
    #expect(restored.current == original)
}

@Test func paseoMigratesWorkspaceNavigationWithoutLosingCustomizations() throws {
    var layouts = PadLayouts(name: "Default")
    layouts.activate(.paseo)
    layouts.current.strip = .init(order: ["prev-tab", "next-tab", "paseo-recent", "app-switch"], hidden: ["prev-tab"])
    layouts.installLibrary()
    #expect(layouts.current.strip.order == PadLayouts.Preset.paseo.strip.order)
    #expect(layouts.current.strip.hidden == ["prev-tab"])
    layouts.current.strip.order = ["next-tab", "app-switch", "prev-tab"]
    layouts.installLibrary()
    layouts.installLibrary()
    #expect(layouts.current.strip.order == ["smart-confirm", "paseo-prev", "paseo-next", "next-tab", "app-switch", "prev-tab"])
    layouts.duplicate(name: "Copy")
    let copy = try JSONDecoder().decode(PadLayouts.self, from: JSONEncoder().encode(layouts))
    #expect(copy.current.iconPreset == .paseo)
    #expect(copy.canDeleteCurrent)
    #expect(PadLayouts.Preset(kind: .standard) == nil)
}

@Test func shortcutGridRespectsPinsVisibilityAndActiveApp() {
    var layout = PadLayouts(name: "Grid").current
    layout.more = .init(order: ["save", "custom-a", "paste", "find"], hidden: ["paste"])
    let ids = ["find", "paste", "save", "cut"]
    #expect(layout.gridIDs(available: ids) == ["save", "cut"])
    layout.panel.toggle("save")
    #expect(layout.gridIDs(available: ids + ["custom-a"]) == ["custom-a", "cut"])
    #expect(layout.gridIDs(available: ["save", "paste"]) == [])
}

@Test func actionGroupsFollowVisibleOrderAndOmitEmptyCategories() {
    let layout = PadActionLayout(order: ["sleep-mac", "save", "new-tab", "lock-screen", "custom-a", "paste"],
                                 hidden: ["new-tab"])
    let ids = layout.resolved(available: ["paste", "new-tab", "save", "lock-screen", "sleep-mac",
                                         "custom-a", "context-key", "wake-display", "sleep-display"]).visible
    let groups = PadActionCategory.groups(for: ids)
    #expect(groups.map(\.id) == [.system, .editing, .custom, .input])
    #expect(groups.map(\.items) == [["sleep-mac", "lock-screen", "wake-display", "sleep-display"],
                                   ["save", "paste"], ["custom-a"], ["context-key"]])
    #expect(PadActionCategory(actionID: PadStripItem.focusButton.id) == .tabs)
    #expect(PadActionCategory.groups(for: []).isEmpty)
    #expect(ids == ["sleep-mac", "save", "lock-screen", "custom-a", "paste", "context-key", "wake-display", "sleep-display"])
}

@Test func spotlightGroupsWithInputAndLeavesFourSystemActions() {
    let system = ["lock-screen", "sleep-display", "wake-display", "sleep-mac"]
    let groups = PadActionCategory.groups(for: ["bare-shift", "spotlight"] + system)
    #expect(groups.map(\.id) == [.input, .system])
    #expect(groups.map(\.items) == [["bare-shift", "spotlight"], system])
}

@Test func eachMacKeepsItsOwnManualLayoutAndInheritsLegacySettings() throws {
    let suite = "layouts-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let a = UUID()
    let b = UUID()
    var legacy = PadLayouts(name: "My layout")
    legacy.current.more.hidden.insert("cut")
    legacy.save(to: defaults)
    var first = PadLayouts.load(from: defaults, defaultName: "Default", hostID: a)
    #expect(first == legacy)
    first.installLibrary()
    first.duplicate(name: "Work")
    let manual = first.selected
    first.current.panel.toggle("sleep-display")
    first.current.strip.order = ["custom-a"]
    first.current.tools.hidden.remove("capture")
    first.activate(.codex)
    first.save(to: defaults, hostID: a)
    var second = PadLayouts.load(from: defaults, defaultName: "Default", hostID: b)
    #expect(second == legacy)
    second.current.more.hidden.remove("cut")
    second.save(to: defaults, hostID: b)
    let restored = PadLayouts.load(from: defaults, defaultName: "Default", hostID: a)
    #expect(restored.selected == manual)
    #expect(restored.current.panel.order.contains("sleep-display"))
    #expect(restored.current.strip.order == ["custom-a"])
    #expect(restored.current.tools.visible.contains("capture"))
    #expect(restored.current.more.hidden == ["cut"])
    #expect(PadLayouts.load(from: defaults, defaultName: "Default", hostID: b) == second)
    #expect(PadLayouts.load(from: defaults, defaultName: "Default") == legacy)
}

@Test func minimalStyleDefaultsTogglesAndPersists() throws {
    #expect(PadMinimalStyle.resolve(storedRawValue: nil) == .touchpad)
    #expect(PadMinimalStyle.resolve(storedRawValue: "unknown") == .touchpad)
    #expect(PadMinimalStyle.resolve(storedRawValue: PadMinimalStyle.touchpad.rawValue) == .touchpad)
    #expect(PadMinimalStyle.resolve(storedRawValue: PadMinimalStyle.largeButtons.rawValue) == .largeButtons)
    #expect(PadMinimalStyle.touchpad.toggled == .largeButtons)
    #expect(PadMinimalStyle.largeButtons.toggled == .touchpad)

    for style in PadMinimalStyle.allCases {
        let encoded = try JSONEncoder().encode(style)
        let decoded = try JSONDecoder().decode(PadMinimalStyle.self, from: encoded)
        #expect(decoded == style)
    }

    let suite = "minimal-\(UUID())"
    let defaults = makeInMemoryTestDefaults(suite: suite)
    defer { cleanupTestDefaults(defaults, suite: suite) }

    defaults.set(true, forKey: PadMinimalStyle.enabledStorageKey)
    defaults.set(PadMinimalStyle.largeButtons.rawValue, forKey: PadMinimalStyle.styleStorageKey)
    #expect(defaults.bool(forKey: PadMinimalStyle.enabledStorageKey))
    #expect(PadMinimalStyle.resolve(storedRawValue: defaults.string(forKey: PadMinimalStyle.styleStorageKey)) == .largeButtons)

    #expect(PadMinimalStyle.clampedTouchpadRatio(0.1, split: false) == PadMinimalStyle.touchpadHeightRatioRange.lowerBound)
    #expect(PadMinimalStyle.clampedTouchpadRatio(0.55, split: false) == 0.55)
    #expect(PadMinimalStyle.clampedTouchpadRatio(0.95, split: false) == PadMinimalStyle.touchpadHeightRatioRange.upperBound)
    #expect(PadMinimalStyle.clampedTouchpadRatio(PadMinimalStyle.defaultTouchpadHeightRatio, split: false) == PadMinimalStyle.defaultTouchpadHeightRatio)

    #expect(PadMinimalStyle.clampedTouchpadRatio(0.1, split: true) == PadMinimalStyle.touchpadWidthRatioRange.lowerBound)
    #expect(PadMinimalStyle.clampedTouchpadRatio(0.58, split: true) == 0.58)
    #expect(PadMinimalStyle.clampedTouchpadRatio(0.95, split: true) == PadMinimalStyle.touchpadWidthRatioRange.upperBound)
    #expect(PadMinimalStyle.clampedTouchpadRatio(PadMinimalStyle.defaultTouchpadWidthRatio, split: true) == PadMinimalStyle.defaultTouchpadWidthRatio)
}

@Test func minimalTouchpadSizingClampsDeadZonesOverflowAndIPadDefault() {
    // Saved ratio above new maxExtent (e.g. after adding 4 utility keys) must drag inward with zero dead zone.
    let clamped = PadMinimalTouchpadSizing.resolvePortrait(
        contentHeight: 700,
        minDockHeight: 200,
        gap: 10,
        savedRatio: 0.78,
        dragOffset: -20
    )
    #expect(clamped.canResize)
    #expect(clamped.maxExtent == 490)
    #expect(clamped.committedExtent == 490)
    #expect(clamped.currentExtent == 470)
    #expect(abs(clamped.committedRatio(afterDrag: -20, total: 700, split: false) - (470.0 / 700.0)) < 0.0001)

    // Tight space (e.g. iPhone landscape with accessibility text) disables fixed sizing to avoid overflow.
    let tight = PadMinimalTouchpadSizing.resolvePortrait(
        contentHeight: 324,
        minDockHeight: 300,
        gap: 6,
        savedRatio: PadMinimalStyle.defaultTouchpadHeightRatio,
        dragOffset: 0
    )
    #expect(!tight.canResize)

    // Default split dock width (savedRatio <= 0) caps at 420pt on large iPads while manual 0.56 is honored.
    let ipadDefault = PadMinimalTouchpadSizing.resolveSplit(
        contentWidth: 1320,
        savedRatio: 0,
        dragOffset: 0
    )
    #expect(ipadDefault.canResize)
    #expect(1320 - ipadDefault.committedExtent == 420)

    let ipadManualDefaultRatio = PadMinimalTouchpadSizing.resolveSplit(
        contentWidth: 1200,
        savedRatio: PadMinimalStyle.defaultTouchpadWidthRatio,
        dragOffset: 0
    )
    #expect(abs(ipadManualDefaultRatio.committedExtent - 672) < 0.0001)

    let ipadCustom = PadMinimalTouchpadSizing.resolveSplit(
        contentWidth: 1320,
        savedRatio: 0.50,
        dragOffset: 0
    )
    #expect(ipadCustom.committedExtent == 660)
}

@Test func minimalUtilitiesSanitizeToggleReorderAndPersistEmpty() throws {
    #expect(PadMinimalUtilities().order == ["undo-voice", "backspace", "escape", PadMinimalUtilities.keyboardID])
    for id in PadMinimalUtilities.defaults where id != PadMinimalUtilities.keyboardID {
        #expect(PadMainPanel.defaults.contains(id))
    }

    let sanitized = PadMinimalUtilities(order: [
        "voice-f6", "return", "more", "copy", "copy", "tab", "paste", "find", "save"
    ])
    #expect(sanitized.order == ["copy", "tab", "paste", "find"])

    var utilities = PadMinimalUtilities(order: ["undo-voice", "backspace"])
    #expect(!utilities.isFull)
    let addedTab = utilities.toggle("tab")
    let addedCopy = utilities.toggle("copy")
    #expect(addedTab && addedCopy)
    #expect(utilities.isFull)
    let addedPaste = utilities.toggle("paste")
    #expect(!addedPaste)
    #expect(utilities.order == ["undo-voice", "backspace", "tab", "copy"])

    utilities.move(fromOffsets: IndexSet(integer: 0), toOffset: 2)
    #expect(utilities.order == ["backspace", "undo-voice", "tab", "copy"])
    utilities.move(fromOffsets: IndexSet(integer: 3), toOffset: 0)
    #expect(utilities.order == ["copy", "backspace", "undo-voice", "tab"])
    utilities.move(fromOffsets: IndexSet(integer: 1), toOffset: 4)
    #expect(utilities.order == ["copy", "undo-voice", "tab", "backspace"])

    let scoped = PadMinimalUtilities(order: ["custom-1", "copy", PadMinimalUtilities.keyboardID])
    #expect(scoped.visible(available: ["copy", "tab"]) == ["copy", PadMinimalUtilities.keyboardID])
    #expect(scoped.order == ["custom-1", "copy", PadMinimalUtilities.keyboardID])

    let removedCopy = utilities.toggle("copy")
    let removedUndo = utilities.toggle("undo-voice")
    let removedTab = utilities.toggle("tab")
    let removedBackspace = utilities.toggle("backspace")
    #expect(removedCopy && removedUndo && removedTab && removedBackspace)
    #expect(utilities.order.isEmpty)

    let suite = "minimal-utils-\(UUID())"
    let defaults = makeInMemoryTestDefaults(suite: suite)
    defer { cleanupTestDefaults(defaults, suite: suite) }

    #expect(PadMinimalUtilities.load(from: defaults) == PadMinimalUtilities())
    utilities.save(to: defaults)
    #expect(PadMinimalUtilities.load(from: defaults).order.isEmpty)

    let filled = PadMinimalUtilities(order: ["copy", PadMinimalUtilities.keyboardID])
    filled.save(to: defaults)
    #expect(PadMinimalUtilities.load(from: defaults) == filled)

    let raw = try JSONEncoder().encode(["order": ["voice-f6", "tab", "tab", "copy", "paste", "find", "save"]])
    defaults.set(raw, forKey: PadMinimalUtilities.storageKey)
    #expect(PadMinimalUtilities.load(from: defaults).order == ["tab", "copy", "paste", "find"])
}
