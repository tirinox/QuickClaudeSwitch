import SwiftUI

@main
struct QuickClaudeSwitchApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate

    var body: some Scene {
        MenuBarExtra("QuickClaudeSwitch", systemImage: "rectangle.stack") {
            Button("Открыть лаунчер") { LauncherPanel.shared.toggle() }
            SettingsLink { Text("Настройки…") }
                .keyboardShortcut(",")
            Divider()
            Button("Выход") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        Settings { SettingsView() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Hotkeys.register()
        SessionStore.shared.start()
    }
}
