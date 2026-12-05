import AppKit
import SwiftUI

/// Floating Spotlight-style panel: over every Space and full-screen app, doesn't activate the app.
@MainActor
final class LauncherPanel {
    static let shared = LauncherPanel()

    let model = LauncherModel(store: .shared)
    private lazy var panel: NSPanel = makePanel()
    private var keyMonitor: Any?

    func toggle() {
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            model.prepareForShow()
            panel.center()
            panel.makeKeyAndOrderFront(nil)
        }
    }

    private func makePanel() -> NSPanel {
        let panel = KeyPanel(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 600),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = true
        }
        panel.contentView = NSHostingView(rootView: LauncherView(model: model))

        model.onOpen = { [weak panel] session in
            NSWorkspace.shared.open(session.url)
            panel?.orderOut(nil)
        }
        model.onNewSession = { [weak panel] url in
            NSWorkspace.shared.open(url)
            panel?.orderOut(nil)
        }
        // Keys are taken before the search field sees them, so ↑↓ ↵ work while typing.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak panel] event in
            guard event.window === panel, let key = LauncherModel.Key(event) else { return event }
            let consumed = MainActor.assumeIsolated {
                if self?.model.handle(key) == true { return true }
                guard key == .escape else { return false }
                panel?.orderOut(nil)
                return true
            }
            return consumed ? nil : event
        }
        return panel
    }
}

private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    // Hide when the user clicks elsewhere.
    override func resignKey() {
        super.resignKey()
        orderOut(nil)
    }
}

extension LauncherModel.Key {
    init?(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // By key position (43 is the comma key), so ⌘, works in any keyboard layout.
        if modifiers == .command, event.keyCode == 43 {
            self = .settings
            return
        }
        if modifiers == .command || modifiers == .option,
           let n = event.charactersIgnoringModifiers.flatMap(Int.init), (1...9).contains(n) {
            self = modifiers == .command ? .commandDigit(n) : .optionDigit(n)
            return
        }
        // Arrow keys carry .numericPad and .function; anything else (⇧, ⌥, ⌘) stays with the text field.
        guard modifiers.subtracting([.numericPad, .function]).isEmpty else { return nil }
        switch event.keyCode {
        case 126: self = .up
        case 125: self = .down
        case 123: self = .left
        case 124: self = .right
        case 48: self = .tab
        case 36, 76: self = .enter
        case 53: self = .escape
        default: return nil
        }
    }
}
