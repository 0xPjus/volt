import Foundation

/// The battery's maximum capacity, exactly as System Settings shows it. macOS keeps that number
/// to itself, except in Apple's own `system_profiler` tool, so Volt asks that.
enum BatteryHealth {
    /// Runs the tool and waits for it, which takes about half a second. Never call it from the
    /// main thread.
    static func maximumCapacity() -> Int? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPPowerDataType", "-json", "-timeout", "10"]
        let output = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return maximumCapacity(in: data)
    }

    static func maximumCapacity(in report: Data) -> Int? {
        guard let json = try? JSONSerialization.jsonObject(with: report) else { return nil }
        return find(in: json)
    }

    /// The value sits a few levels deep, under "sppower_battery_health_maximum_capacity".
    private static func find(in value: Any) -> Int? {
        if let list = value as? [Any] {
            return list.lazy.compactMap { find(in: $0) }.first
        }
        guard let dictionary = value as? [String: Any] else { return nil }
        for (key, entry) in dictionary where key.hasSuffix("maximum_capacity") {
            if let text = entry as? String, let percent = Int(text.filter(\.isNumber)), (1...100).contains(percent) {
                return percent
            }
        }
        return dictionary.values.lazy.compactMap { find(in: $0) }.first
    }
}
