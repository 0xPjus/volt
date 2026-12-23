import Foundation
import IOKit

/// Reads how much power comes in, how much the Mac uses, and what the battery adds or takes.
///
/// The live numbers come from the SMC, which measures them about once a second. macOS's own
/// battery record has the same numbers, but only refreshes them every 10 to 60 seconds, so it's
/// the fallback. Nothing here needs a password, and nothing here changes a setting.
///
/// All of it is meant for one background queue, never the main thread.
final class PowerSensors: @unchecked Sendable {
    private let smc = SMC()
    private(set) var details = BatteryDetails()
    private var detailsRead: TimeInterval?
    private var wasPluggedIn: Bool?

    func read(_ status: PowerStatus) -> PowerReading {
        let pluggedIn = status.state != .onBattery
        refreshDetails(pluggedIn: pluggedIn)
        return PowerReading(pluggedIn: pluggedIn, charger: charger(), battery: battery(pluggedIn: pluggedIn), mac: mac())
    }

    /// Makes the next reading start with a fresh battery record, like after sleep.
    func forgetDetails() {
        detailsRead = nil
    }

    // MARK: - The three numbers

    private func charger() -> Double? {
        Self.plausible(smc.number("PDTR")) ?? details.recordedCharger
    }

    private func mac() -> Double? {
        // A Mac that's on always uses something, so a zero means the sensor has nothing to say.
        if let watts = Self.plausible(smc.number("PSTR")), watts > 0.01 { return watts }
        return details.recordedMac
    }

    /// Positive into the battery, negative out of it.
    private func battery(pluggedIn: Bool) -> Double? {
        // The battery's own gauge says how many amps go in, and at how many volts.
        var gauge: Double?
        if let milliamps = smc.number("B0AC"), let millivolts = smc.number("B0AV"), millivolts > 1000 {
            gauge = milliamps / 1000 * millivolts / 1000
        }
        // The same thing in watts, which counts power going out as positive.
        let ready = (smc.number("SBAP").map { -$0 } ?? smc.number("B0AP").map { $0 / 1000 })
        if let watts = PowerReading.battery(gauge: gauge, ready: ready) { return watts }
        // This one is far off on some Macs, so it's only for when nothing else is there.
        if !pluggedIn, mac() == nil, let watts = Self.plausible(smc.number("PPBR")), watts > 0.01 { return -watts }
        // With live numbers for the other two, their difference beats a battery record that can
        // be a minute old.
        if pluggedIn, Self.plausible(smc.number("PDTR")) != nil, Self.plausible(smc.number("PSTR")) != nil { return nil }
        if let recorded = details.recordedBattery { return recorded }
        if let voltage = details.voltage, let current = details.current { return voltage * current }
        return nil
    }

    private static func plausible(_ watts: Double?) -> Double? {
        guard let watts, watts > -1, watts < 300 else { return nil }
        return max(0, watts)
    }

    // MARK: - The battery record

    private func refreshDetails(pluggedIn: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        if let detailsRead, now - detailsRead < 15, wasPluggedIn == pluggedIn { return }
        detailsRead = now
        wasPluggedIn = pluggedIn
        guard let properties = Self.batteryProperties() else { return }
        var latest = BatteryDetails(properties: properties)
        // What the record leaves out, the SMC often knows.
        func whole(_ key: String) -> Int? {
            smc.number(key).flatMap { Int(exactly: $0.rounded()) }
        }
        if latest.cycleCount == nil { latest.cycleCount = whole("B0CT") }
        if latest.fullCharge == nil { latest.fullCharge = whole("B0FC").flatMap { $0 > 0 ? $0 : nil } }
        if latest.design == nil { latest.design = whole("B0DC").flatMap { $0 > 0 ? $0 : nil } }
        if latest.voltage == nil { latest.voltage = smc.number("B0AV").map { $0 / 1000 } }
        details = latest
    }

    static func batteryProperties() -> [String: Any]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == kIOReturnSuccess else { return nil }
        return properties?.takeRetainedValue() as? [String: Any]
    }

    // MARK: - For bug reports

    static let sensorKeys = ["PDTR", "PSTR", "B0AC", "B0AV", "SBAP", "B0AP", "PPBR", "PBwo", "VD0R", "ID0R", "B0FC", "B0DC", "B0CT"]

    /// The numbers that change all the time, on one line.
    func sensorLine() -> String {
        ["PDTR", "PSTR", "B0AC", "B0AV", "SBAP", "B0AP", "PPBR", "PBwo"].map { key in
            "\(key)=\(smc.number(key).map { String(format: abs($0) < 100 ? "%.2f" : "%.0f", $0) } ?? "-")"
        }.joined(separator: " ")
    }

    /// Each sensor with its type and what it says, or "not on this Mac".
    func sensorReport() -> [String] {
        Self.sensorKeys.map { key in
            guard let value = smc.value(key) else { return "\(key): not on this Mac" }
            return "\(key): \(value.number().map { String(format: "%.3f", $0) } ?? "?") (\(value.type))"
        }
    }
}
