import PadClientCore
import PadProtocol
import Testing

@Test func appSwitcherPreservesRecencyAndPinOrder() throws {
    let zoom = PadRunningApp(bundleIdentifier: "us.zoom", name: "Zoom", isFrontmost: true)
    let notes = PadRunningApp(bundleIdentifier: "com.apple.Notes", name: "Notes")
    let mail = PadRunningApp(bundleIdentifier: "com.apple.mail", name: "Mail")
    let safari = PadRunningApp(bundleIdentifier: "com.apple.Safari", name: "Safari")
    let apps = [zoom, notes, mail, safari]
    var pins = PadAppPins()
    #expect(pins.ordered(apps, by: .recent) == apps)
    #expect(pins.ordered(apps, by: .name) == [mail, notes, safari, zoom])
    pins.toggle(safari)
    pins.toggle(notes)
    pins = try #require(PadAppPins(rawValue: pins.rawValue))
    #expect(pins.ordered(apps, by: .recent) == [safari, notes, zoom, mail])
    #expect(pins.ordered(apps, by: .name) == [safari, notes, mail, zoom])
    #expect(pins.ordered(apps, by: .name, query: " APPLE ") == [safari, notes, mail])
    #expect(pins.ordered(apps, by: .recent, query: "zoo") == [zoom])
    #expect(pins.ordered([zoom, notes], by: .recent) == [notes, zoom])
    pins.toggle(notes)
    #expect(pins.ordered(apps, by: .recent) == [safari, zoom, notes, mail])
}

@Test func reorderedPinsKeepHiddenSlotsAcrossReloads() throws {
    let apps = ["Zoom", "Mail", "Safari", "Notes"].map { PadRunningApp(bundleIdentifier: $0, name: $0) }
    var pins = PadAppPins()
    for app in apps.prefix(3) { pins.toggle(app) }
    pins.reorderVisiblePins([apps[2], apps[0]])
    let restored = try #require(PadAppPins(rawValue: pins.rawValue))
    for sort in [PadAppSort.name, .recent] {
        #expect(restored.ordered(apps, by: sort) == [apps[2], apps[1], apps[0], apps[3]])
    }
}
