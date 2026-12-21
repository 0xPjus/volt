import AppKit

/// Volt: a menu bar battery icon that tells charging apart from plugged-in.
///   bolt  = the battery is charging
///   plug  = on adapter power but not charging (charge limit, full, or paused)
///   none  = running on battery
@main
struct VoltApp {
    @MainActor
    static func main() {
        let arguments = CommandLine.arguments

        // What Volt reads from macOS, for bug reports (no serial numbers).
        if arguments.contains("--dump-state") {
            Diagnostics.dumpState()
            return
        }
        // Draws the pictures in the README, then quits.
        if let index = arguments.firstIndex(of: "--render-previews"), index + 1 < arguments.count {
            _ = NSApplication.shared
            Diagnostics.renderPreviews(to: URL(fileURLWithPath: arguments[index + 1], isDirectory: true))
            return
        }

        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
