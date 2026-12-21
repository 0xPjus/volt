import AppKit
import ServiceManagement

/// Open at Login, through macOS's Login Items.
enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("Volt: couldn't change Open at Login: %@", String(describing: error))
        }
        if enabled && SMAppService.mainApp.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }
}

/// An app opened straight from its disk image works, but it's gone once the image is
/// ejected and Open at Login can't find it. So it asks to be moved to Applications first.
@MainActor
enum InstallCheck {
    /// False when the person chose to quit and move the app.
    static func passes() -> Bool {
        let path = Bundle.main.bundlePath
        guard path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/") else { return true }
        let alert = NSAlert()
        alert.messageText = "Move Volt to Applications first"
        alert.informativeText = "Drag Volt into your Applications folder, then open it from there."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Continue Anyway")
        // A menu bar app can't come forward on its own, a normal one can.
        let policy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        defer { NSApp.setActivationPolicy(policy) }
        return alert.runModal() == .alertSecondButtonReturn
    }
}
