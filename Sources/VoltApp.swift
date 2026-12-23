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

        // Shows what the power sensors say, once a second.
        if let index = arguments.firstIndex(of: "--power-log") {
            Diagnostics.logPower(seconds: index + 1 < arguments.count ? Int(arguments[index + 1]) ?? 10 : 10)
            return
        }
        // Runs with made-up numbers: charging, resting, draining or onBattery.
        var demo: PowerDemo?
        if let index = arguments.firstIndex(of: "--demo") {
            demo = PowerDemo(name: index + 1 < arguments.count ? arguments[index + 1] : "") ?? PowerDemo(kind: .charging)
        }

        let app = NSApplication.shared
        let delegate = AppDelegate(demo: demo)
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
