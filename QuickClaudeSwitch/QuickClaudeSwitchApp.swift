import SwiftUI

@main
struct QuickClaudeSwitchApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate

    var body: some Scene {
        MenuBarExtra("QuickClaudeSwitch", systemImage: "rectangle.stack") {
            Button("Открыть лаунчер") { LauncherPanel.shared.toggle() }
            SettingsButton()
            Divider()
            Button("Выход") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        Settings { SettingsView() }
    }
}

/// SettingsLink alone would reopen the window behind other apps' windows:
/// a menu-bar app isn't active, so it has to bring itself forward first.
private struct SettingsButton: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("Настройки…") {
            NSApp.activate()
            openSettings()
        }
        .keyboardShortcut(",")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Hotkeys.register()
        SessionStore.shared.start()
    }
}
