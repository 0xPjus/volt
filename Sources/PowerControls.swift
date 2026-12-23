import AppKit

/// The charge limit and Low Power Mode, using only public, documented parts of macOS:
/// powerd's world-readable charging preferences and Apple's `pmset` tool, run in its own
/// process (through `sudo -n` when the optional rule for that one command is installed).
@MainActor
enum PowerControls {
    // MARK: - Charge limit (Battery Settings > Charge Limit)

    private static var cachedLimit: (value: Int, date: Date)?

    /// The charge limit in percent, 100 when there's none. A plain file read, never blocks.
    static func chargeLimit(maxAge: TimeInterval = 60) -> Int {
        if let cachedLimit, Date().timeIntervalSince(cachedLimit.date) < maxAge {
            return cachedLimit.value
        }
        let value = limitFromPreferences() ?? 100
        cachedLimit = (value, Date())
        return value
    }

    /// powerd keeps the manual charge limit in a world-readable file.
    private static func limitFromPreferences() -> Int? {
        let url = URL(fileURLWithPath: "/Library/Preferences/com.apple.powerd.charging.plist")
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let policies = plist["policies"] as? Data,
              let archive = try? PropertyListSerialization.propertyList(from: policies, format: nil) as? [String: Any],
              let objects = archive["$objects"] as? [Any] else { return nil }
        guard objects.contains(where: { ($0 as? String) == "manualChargeLimit" }) else { return nil }
        for case let policy as [String: Any] in objects {
            if let limit = policy["soclimit"] as? Int, (50...100).contains(limit), (policy["terminated"] as? Bool) != true {
                return limit
            }
        }
        return nil
    }

    /// What's in that file, for when the limit looks wrong.
    static func chargingPreferences() -> [String] {
        let url = URL(fileURLWithPath: "/Library/Preferences/com.apple.powerd.charging.plist")
        guard let data = try? Data(contentsOf: url) else { return ["the charging preferences can't be read"] }
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return ["the charging preferences look different"]
        }
        return plist.keys.sorted().filter { !$0.hasSuffix("UUID") }.map { key in
            var value = plist[key] ?? ""
            if let nested = value as? Data {
                let archive = try? PropertyListSerialization.propertyList(from: nested, format: nil) as? [String: Any]
                value = archive?["$objects"] ?? "\(nested.count) bytes"
            }
            return "\(key) = \(String(describing: value).split(whereSeparator: \.isWhitespace).joined(separator: " "))"
        }
    }

    // MARK: - Low Power Mode

    /// The process switching Low Power Mode, kept alive until it finishes.
    private static var lowPowerProcess: Process?

    /// Turns Low Power Mode on or off with Apple's own `pmset` tool. When the optional sudo rule
    /// for exactly this command is installed, no password is needed; otherwise macOS shows its
    /// standard password prompt. Each step runs in its own process, so Volt never waits on it,
    /// and a second click while one is running does nothing.
    static func setLowPowerMode(_ on: Bool, completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        guard PowerControls.lowPowerProcess == nil else { return }
        let value = on ? "1" : "0"
        PowerControls.run("/usr/bin/sudo", ["-n", "/usr/bin/pmset", "-a", "lowpowermode", value]) { status in
            if status == 0 {
                completion(true)
                return
            }
            let command = "/usr/bin/pmset -a lowpowermode \(value)"
            let prompt = "Volt wants to turn \(on ? "on" : "off") Low Power Mode."
            let script = "do shell script \"\(command)\" with prompt \"\(prompt)\" with administrator privileges"
            PowerControls.run("/usr/bin/osascript", ["-e", script]) { status in
                completion(status == 0)
            }
        }
    }

    /// Runs a command in its own process and reports its exit status on the main actor.
    private static func run(_ path: String, _ arguments: [String], then: @escaping @MainActor @Sendable (Int32) -> Void) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { finished in
            let status = finished.terminationStatus
            Task { @MainActor in
                PowerControls.lowPowerProcess = nil
                then(status)
            }
        }
        do {
            try process.run()
            PowerControls.lowPowerProcess = process
        } catch {
            then(-1)
        }
    }

    // MARK: - System Settings

    static func openBatterySettings() {
        openSettings([
            "x-apple.systempreferences:com.apple.Battery-Settings.extension",
            "x-apple.systempreferences:com.apple.preference.battery",
        ])
    }

    /// Where the built-in battery icon can be turned off.
    static func openMenuBarSettings() {
        openSettings(["x-apple.systempreferences:com.apple.ControlCenter-Settings.extension"])
    }

    private static func openSettings(_ candidates: [String]) {
        for candidate in candidates {
            if let url = URL(string: candidate), NSWorkspace.shared.open(url) {
                return
            }
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }
}
