import KeyboardShortcuts
import SwiftUI

struct SettingsView: View {
    var body: some View {
        Form {
            KeyboardShortcuts.Recorder("Хоткей 1 — показать окно:", name: .showLauncher)
            KeyboardShortcuts.Recorder("Хоткей 2 — показать окно:", name: .showLauncherAlt)
        }
        .padding(20)
        .frame(width: 460)
    }
}
