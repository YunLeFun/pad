import AppKit
import PadHostCore
import SwiftUI

@main
struct YunPadMacApp: App {
    #if DEBUG
    init() {
        if ProcessInfo.processInfo.arguments.contains("--motion-lan-only") {
            UserDefaults.standard.set(true, forKey: "yunpad.localNetworkOnly")
        }
    }
    #endif

    @AppStorage("yunpad.localNetworkOnly") private var localNetworkOnly = false
    @NSApplicationDelegateAdaptor(YunPadMacAppDelegate.self) private var appDelegate

    private var server: PadLANServer {
        appDelegate.server
    }

    private var iconMode: MenuBarIconMode {
        MenuBarIconMode.resolve(for: server)
    }

    var body: some Scene {
        MenuBarExtra {
            YunPadPopover(
                server: server,
                permissions: appDelegate.permissions,
                localNetworkOnly: $localNetworkOnly,
                isFloatingPadVisible: appDelegate.floatingPad.isVisible,
                onToggleFloatingPad: { appDelegate.floatingPad.toggle(server: server, permissions: appDelegate.permissions) },
                onFocusPairingPanel: { appDelegate.bringPairingPanelToFront() },
                onFocusReminderPanel: { appDelegate.bringReminderPanelToFront() },
                onQuit: { NSApp.terminate(nil) }
            )
        } label: {
            Image(nsImage: MenuBarStatusIcon.image(for: iconMode))
                .accessibilityLabel(iconMode.accessibilityLabel)
        }
        .menuBarExtraStyle(.window)
    }
}
