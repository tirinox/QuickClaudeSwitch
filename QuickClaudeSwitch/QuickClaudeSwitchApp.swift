import SwiftUI

@main
struct QuickClaudeSwitchApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            WaitingMenuItems(store: .shared)
            Button("Открыть лаунчер") { LauncherPanel.shared.toggle() }
            SettingsButton()
            Divider()
            Button("Выход") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            MenuBarLabel(store: .shared)
        }
        Settings { SettingsView() }
    }
}

/// The menu bar icon, with the number of sessions waiting for you next to it.
private struct MenuBarLabel: View {
    let store: SessionStore

    var body: some View {
        let count = store.waiting.count
        HStack(spacing: 3) {
            Image(systemName: count > 0 ? "rectangle.stack.fill" : "rectangle.stack")
            if count > 0 { Text("\(count)") }
        }
        .accessibilityLabel(count > 0 ? "QuickClaudeSwitch: ждут тебя \(count)" : "QuickClaudeSwitch")
    }
}

/// Sessions waiting for you, at the top of the icon's menu: one click opens one.
private struct WaitingMenuItems: View {
    let store: SessionStore

    var body: some View {
        let waiting = store.waiting
        if !waiting.isEmpty {
            Section("Ждут тебя") {
                ForEach(waiting.prefix(9)) { session in
                    Button("\(session.title) — \(session.subtitle ?? "ждёт")") {
                        NSWorkspace.shared.open(session.url)
                    }
                }
            }
            Divider()
        }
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
