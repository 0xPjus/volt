import Foundation

/// The slow-moving facts about the battery, from macOS's own record of it. Where they are has
/// changed over the years: macOS 27.2 moved the capacities into "BatteryData".
struct BatteryDetails: Equatable {
    var cycleCount: Int?
    /// What the battery holds when full, now and when it was new, in mAh.
    var fullCharge: Int?
    var design: Int?
    /// In volts.
    var voltage: Double?
    /// In amps, negative while the battery gives power.
    var current: Double?
    /// macOS's own power numbers in watts. They only change every 10 to 60 seconds, so they're the
    /// fallback for Macs without live sensors.
    var recordedCharger: Double?
    var recordedBattery: Double?
    var recordedMac: Double?

    init() {}

    init(properties: [String: Any]) {
        let nested = properties["BatteryData"] as? [String: Any] ?? [:]
        func number(_ key: String) -> Int? {
            Self.number(properties[key]) ?? Self.number(nested[key])
        }
        func positive(_ keys: String...) -> Int? {
            keys.lazy.compactMap { number($0) }.first { $0 > 0 }
        }
        cycleCount = number("CycleCount").flatMap { $0 >= 0 ? $0 : nil }
        fullCharge = positive("NominalChargeCapacity", "AppleRawMaxCapacity", "FullChargeCapacity")
        design = positive("DesignCapacity")
        voltage = positive("Voltage", "AppleRawBatteryVoltage").map { Double($0) / 1000 }
        current = number("InstantAmperage").map { Double($0) / 1000 } ?? number("Amperage").map { Double($0) / 1000 }

        if let telemetry = properties["PowerTelemetryData"] as? [String: Any] {
            func watts(_ key: String) -> Double? {
                Self.number(telemetry[key]).map { Double($0) / 1000 }
            }
            recordedCharger = watts("SystemPowerIn")
            recordedBattery = watts("BatteryPower")
            recordedMac = watts("SystemLoad")
        }
    }

    /// Battery health the way macOS counts it, for when macOS itself doesn't say.
    var healthPercent: Int? {
        guard let fullCharge, let design, design > 0 else { return nil }
        return Int(min(100, (Double(fullCharge) * 100 / Double(design)).rounded()))
    }

    /// How much a full battery holds, in watt-hours.
    var capacity: Double? {
        guard let fullCharge, let voltage, let cells = Self.cells(at: voltage) else { return nil }
        // A lithium cell is at about 3.85 volts on average between full and empty.
        return Double(fullCharge) / 1000 * 3.85 * Double(cells)
    }

    /// How many cells sit in a row, going by the voltage: each is between about 3 and 4.45 volts.
    static func cells(at voltage: Double) -> Int? {
        switch voltage {
        case 2.8..<4.6: return 1
        case 5.6..<8.95: return 2
        case 8.95..<13.5: return 3
        case 13.5..<18: return 4
        default: return nil
        }
    }

    /// Negative numbers sometimes arrive as huge positive ones, 32 bits wide.
    static func number(_ value: Any?) -> Int? {
        guard let value = value as? NSNumber else { return nil }
        let wide = value.int64Value
        if wide > Int64(Int32.max) && wide <= Int64(UInt32.max) {
            return Int(Int32(truncatingIfNeeded: wide))
        }
        return Int(wide)
    }
}
