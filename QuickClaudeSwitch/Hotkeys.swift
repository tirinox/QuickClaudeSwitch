import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    static let showLauncher = Self("showLauncher", default: .init(.f18))
    static let showLauncherAlt = Self("showLauncherAlt")
}

@MainActor
enum Hotkeys {
    static func register() {
        for name in [KeyboardShortcuts.Name.showLauncher, .showLauncherAlt] {
            KeyboardShortcuts.onKeyDown(for: name) { LauncherPanel.shared.toggle() }
        }
    }
}
