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

@Test func windowsHwndPinsPersistAcrossHandleChangesAndReorderCleanly() throws {
    let codeOld = PadRunningApp(bundleIdentifier: "hwnd:1001", name: "Code · main.go")
    let codeRestarted = PadRunningApp(bundleIdentifier: "hwnd:9999", name: "Code · settings.json")
    let chrome1 = PadRunningApp(bundleIdentifier: "hwnd:2001", name: "chrome · GitHub")
    let chrome2 = PadRunningApp(bundleIdentifier: "hwnd:2002", name: "chrome · Docs")
    let notepad = PadRunningApp(bundleIdentifier: "hwnd:3001", name: "Untitled - Notepad")

    #expect(PadAppPins.pinKey(for: codeOld) == "winapp:code")
    #expect(PadAppPins.pinKey(for: codeRestarted) == "winapp:code")
    #expect(PadAppPins.pinKey(for: chrome1) == "winapp:chrome")
    #expect(PadAppPins.pinKey(for: chrome2) == "winapp:chrome")
    #expect(PadAppPins.pinKey(for: notepad) == "winapp:untitled - notepad")
    #expect(PadAppPins.pinKey(for: PadRunningApp(bundleIdentifier: "hwnd:4001", name: "微信")) == "winapp:微信")
    #expect(PadAppPins.pinKey(for: PadRunningApp(bundleIdentifier: "hwnd:4002", name: "微信 · 朋友圈")) == "winapp:微信")

    var pins = PadAppPins()
    pins.toggle(codeOld)
    pins.toggle(chrome1)
    let restored = try #require(PadAppPins(rawValue: pins.rawValue))
    #expect(restored.contains(codeRestarted))
    #expect(restored.contains(chrome2))

    let restartedApps = [notepad, chrome2, codeRestarted, chrome1]
    #expect(restored.ordered(restartedApps, by: .recent) == [codeRestarted, chrome2, chrome1, notepad])

    var reordered = restored
    reordered.reorderVisiblePins([chrome2, codeRestarted, chrome1])
    #expect(reordered.ordered(restartedApps, by: .recent) == [chrome2, chrome1, codeRestarted, notepad])
}
