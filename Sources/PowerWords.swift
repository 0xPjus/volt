import Foundation

/// What the power panel says, in plain words. No drawing and no sensors in here.
enum PowerWords {
    /// Everything the words depend on.
    struct Facts {
        var kind: FlowKind
        var pluggedIn = false
        var percent = 0
        var isFull = false
        /// The charge limit from Battery Settings, 100 when there's none.
        var limit = 100
        /// What macOS itself says about the time left, in minutes.
        var minutesToFull: Int?
        var minutesToEmpty: Int?
        /// The battery's watts over the last while, negative while it gives power.
        var battery: Double?
        /// What the charger gives now, and what's written on it.
        var charger = 0.0
        var chargerRating: Int?
        /// How much a full battery holds, in watt-hours.
        var capacity: Double?
    }

    static func title(_ kind: FlowKind) -> String {
        switch kind {
        case .charging: return "Charging"
        case .resting: return "Battery Resting"
        case .draining: return "Draining"
        case .onBattery: return "On Battery"
        }
    }

    static func detail(_ facts: Facts) -> String {
        switch facts.kind {
        case .charging:
            // macOS can go past the limit, like after "Charge to Full Now". Then the limit is off.
            if facts.limit < 100, facts.percent <= facts.limit {
                guard facts.percent < facts.limit else { return "Topping up at your \(facts.limit)% limit" }
                // It gets slower toward the end, so this is only true at this pace.
                let time = about(minutes(from: facts.percent, to: facts.limit, facts))
                return time.map { "\($0) to your \(facts.limit)% limit at this pace" } ?? "Charging to your \(facts.limit)% limit"
            }
            if facts.limit == 100, let minutes = facts.minutesToFull, minutes > 0 {
                return minutes > 600 ? "More than 10 hours until full" : "\(duration(minutes)) until full"
            }
            return about(minutes(from: facts.percent, to: 100, facts)).map { "\($0) until full at this pace" } ?? "Filling up the battery"
        case .resting:
            if facts.isFull || facts.percent >= 100 { return "Full, running on the charger" }
            if facts.limit < 100 {
                if facts.percent > facts.limit + 1 { return "Above your \(facts.limit)% limit, running on the charger" }
                // macOS starts charging again once the battery is more than 5% under the limit.
                if facts.percent >= facts.limit - 5 { return "At your \(facts.limit)% limit, running on the charger" }
            }
            return "Not charging, running on the charger"
        case .draining:
            // macOS sometimes uses the battery on purpose, and then the charger is barely used.
            guard facts.charger >= 0.5 * Double(facts.chargerRating ?? 0) else { return "Plugged in, but using the battery" }
            let time = about(minutes(from: facts.percent, to: 0, facts)).map { ". About \($0) left" } ?? ""
            return "Charger can't keep up" + time
        case .onBattery:
            if facts.pluggedIn { return "Charger connected, getting started" }
            if let minutes = facts.minutesToEmpty, minutes > 0 { return "\(duration(minutes)) left" }
            return about(minutes(from: facts.percent, to: 0, facts)).map { "About \($0) left" } ?? "Working out the time left"
        }
    }

    // MARK: - Watts

    /// "27.4 W"
    static func watts(_ value: Double) -> String {
        value < 0.05 ? "0 W" : String(format: "%.1f W", value)
    }

    /// The battery's gain or loss: "+18.4 W", "−4.2 W" or "0 W".
    static func change(_ battery: Double) -> String {
        if abs(battery) < 0.05 { return "0 W" }
        return (battery > 0 ? "+" : "−") + watts(abs(battery))
    }

    /// For single apps, which mostly use a fraction of a watt: "212 mW", "1.4 W" or "<1 mW".
    static func smallWatts(_ value: Double) -> String {
        let milliwatts = (value * 1000).rounded()
        if milliwatts < 1, value > 0 { return "<1 mW" }
        return milliwatts < 1000 ? "\(Int(milliwatts)) mW" : String(format: "%.1f W", value)
    }

    // MARK: - Time

    /// "48 min", "1 hr", "1 hr 24 min"
    static func duration(_ minutes: Int) -> String {
        let hours = minutes / 60
        let rest = minutes % 60
        if hours == 0 { return "\(rest) min" }
        return rest == 0 ? "\(hours) hr" : "\(hours) hr \(rest) min"
    }

    /// Volt's own estimate at the current pace.
    private static func minutes(from: Int, to: Int, _ facts: Facts) -> Double? {
        guard let capacity = facts.capacity, let battery = facts.battery, abs(battery) >= 0.3, (to > from) == (battery > 0) else { return nil }
        return Double(abs(to - from)) / 100 * capacity / abs(battery) * 60
    }

    /// An estimate shouldn't look more exact than it is, so it's rounded: "40 min", "2 hr 30 min",
    /// "7 hr". nil when it's too far off to mean anything.
    static func about(_ minutes: Double?) -> String? {
        guard let minutes, minutes.isFinite, minutes >= 0, minutes <= 24 * 60 else { return nil }
        let step: Double
        switch minutes {
        case ..<10: step = 1
        case ..<60: step = 5
        case ..<180: step = 15
        case ..<360: step = 30
        default: step = 60
        }
        return duration(max(1, Int((minutes / step).rounded() * step)))
    }
}
