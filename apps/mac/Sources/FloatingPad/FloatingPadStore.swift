import Foundation
import Observation
import PadProtocol

/// Persists macOS Floating Pad layout presets, pinned keys, and custom shortcuts using shared PadProtocol schemas.
@MainActor
@Observable
final class FloatingPadStore {
    static let shortcutsKey = "yunpad.shortcuts"
    static let autoFollowKey = "yunpad.macAutoFollowProfile"

    var layouts: PadLayouts {
        didSet {
            if layouts != oldValue {
                layouts.save(to: defaults)
            }
        }
    }

    var shortcuts: [PadShortcut] {
        didSet {
            if shortcuts != oldValue {
                saveShortcuts()
            }
        }
    }

    var autoFollowAppProfile: Bool {
        didSet {
            defaults.set(autoFollowAppProfile, forKey: Self.autoFollowKey)
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var lastPreset: PadLayouts.Preset?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var loaded = PadLayouts.load(from: defaults, defaultName: "默认")
        loaded.installLibrary()
        self.layouts = loaded
        if let data = defaults.data(forKey: Self.shortcutsKey),
           let decoded = try? JSONDecoder().decode([PadShortcut].self, from: data) {
            self.shortcuts = decoded
        } else {
            self.shortcuts = []
        }
        if defaults.object(forKey: Self.autoFollowKey) == nil {
            self.autoFollowAppProfile = true
        } else {
            self.autoFollowAppProfile = defaults.bool(forKey: Self.autoFollowKey)
        }
    }

    func syncFrontmostProfile(_ profile: PadAppProfile, isCustomizing: Bool) {
        guard !isCustomizing else { return }
        let target: PadLayouts.Preset? = autoFollowAppProfile ? PadLayouts.Preset(kind: profile.kind) : nil
        guard target != lastPreset else { return }
        lastPreset = target
        layouts.activate(target)
    }

    func selectLayout(_ id: UUID) {
        lastPreset = PadLayouts.Preset.matching(id)
        layouts.select(id)
    }

    func duplicateCurrentLayout() {
        let baseName = layouts.current.name
        var candidate = "\(baseName) 副本"
        var index = 2
        while layouts.items.contains(where: { $0.name == candidate }) {
            candidate = "\(baseName) 副本 \(index)"
            index += 1
        }
        layouts.duplicate(name: candidate)
    }

    func deleteCurrentLayout() {
        guard layouts.canDeleteCurrent else { return }
        layouts.deleteCurrent()
        lastPreset = PadLayouts.Preset.matching(layouts.selected)
    }

    func togglePinnedAction(_ id: String) {
        var current = layouts.current
        current.panel.toggle(id)
        layouts.current = current
    }

    func movePinnedAction(_ id: String, direction: Int, available: Set<String>) {
        var current = layouts.current
        let slots = current.panel.order.indices.filter { available.contains(current.panel.order[$0]) && current.panel.order[$0] != "more" }
        let visible = slots.map { current.panel.order[$0] }
        guard let index = visible.firstIndex(of: id) else { return }
        let destination = index + direction
        guard destination >= 0, destination < visible.count else { return }
        current.panel.move(id, to: visible[destination], available: available)
        layouts.current = current
    }

    func resetCurrentPanel() {
        var current = layouts.current
        current.panel = PadMainPanel()
        layouts.current = current
    }

    func toggleStripAction(_ id: String, available: [String]) {
        var current = layouts.current
        var resolved = current.strip.resolved(available: available)
        if resolved.hidden.contains(id) {
            resolved.hidden.remove(id)
        } else {
            resolved.hidden.insert(id)
        }
        current.strip = resolved
        layouts.current = current
    }

    func moveStripAction(_ id: String, direction: Int, available: [String]) {
        var current = layouts.current
        var resolved = current.strip.resolved(available: available)
        guard let index = resolved.order.firstIndex(of: id) else { return }
        let destination = index + direction
        guard destination >= 0, destination < resolved.order.count else { return }
        resolved.order.swapAt(index, destination)
        current.strip = resolved
        layouts.current = current
    }

    func resetCurrentStrip() {
        var current = layouts.current
        current.strip = PadLayouts.Preset.matching(current.id)?.strip ?? PadActionLayout()
        layouts.current = current
    }

    /// Adds a new custom shortcut without duplicating it onto the main panel (it automatically appears in Strip and More).
    func addShortcut(_ shortcut: PadShortcut) {
        guard shortcut.isValid else { return }
        shortcuts.append(shortcut)
    }

    func updateShortcut(_ shortcut: PadShortcut) {
        guard shortcut.isValid, let index = shortcuts.firstIndex(where: { $0.id == shortcut.id }) else { return }
        shortcuts[index] = shortcut
    }

    /// Removes a custom shortcut and cleans up references across ALL saved layouts.
    func deleteShortcut(id: UUID) {
        shortcuts.removeAll { $0.id == id }
        let actionID = "custom-\(id.uuidString)"
        for item in layouts.items {
            var updated = item
            updated.panel.order.removeAll { $0 == actionID }
            updated.strip.order.removeAll { $0 == actionID }
            updated.strip.hidden.remove(actionID)
            updated.more.order.removeAll { $0 == actionID }
            updated.more.hidden.remove(actionID)
            layouts.current = updated
        }
    }

    private func saveShortcuts() {
        if let data = try? JSONEncoder().encode(shortcuts) {
            defaults.set(data, forKey: Self.shortcutsKey)
        }
    }
}
