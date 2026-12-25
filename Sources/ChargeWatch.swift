import Foundation

/// Tells whether the battery is charging while the Mac is plugged in, for the icon and the menu.
///
/// macOS has a flag for that, but after plugging in it can be a minute late. And at the charge limit
/// macOS already calls the battery charged while it still takes power. The battery's own gauge knows
/// right away, so that one decides, just like in the power panel. The flag is for Macs without a
/// gauge that can be read.
struct ChargeWatch {
    /// nil until the first look.
    private(set) var isCharging: Bool?
    /// Since when the gauge says something else than `isCharging`.
    private var doubtSince: Double?
    /// A gauge that never says anything but zero doesn't work.
    private var gaugeWorks = false

    /// Watts into the battery from which it's charging, see `FlowTracker.restingWatts`.
    var startsAt = 0.5
    /// Once it charges, it takes less than this to call it done.
    private var stopsAt: Double { startsAt * 0.4 }

    /// How many seconds something new has to last before the icon changes. A busy Mac on a small
    /// charger borrows from the battery for a moment, and that shouldn't make the icon jump.
    static let timeToStart = 3.0
    static let timeToStop = 20.0

    /// The gauge says something new, and it hasn't lasted long enough yet.
    var isUnsure: Bool { doubtSince != nil }

    /// - Parameters:
    ///   - flag: what macOS says.
    ///   - watts: what goes into the battery, negative while it gives power. nil without a gauge.
    ///   - time: in seconds, on any clock that keeps running.
    mutating func note(flag: Bool, watts: Double?, at time: Double) {
        if let watts, abs(watts) > 0.05 { gaugeWorks = true }
        guard let watts, gaugeWorks else {
            isCharging = flag
            doubtSince = nil
            return
        }
        // The first look can land on one of those busy moments, so macOS gets a say too.
        let current = isCharging ?? (flag || watts >= startsAt)
        isCharging = current
        guard current ? watts < stopsAt : watts >= startsAt else {
            doubtSince = nil
            return
        }
        let since = doubtSince ?? time
        doubtSince = since
        if time - since >= (current ? Self.timeToStop : Self.timeToStart) {
            isCharging = !current
            doubtSince = nil
        }
    }

    /// Unplugged, there's nothing to watch. The next time starts fresh.
    mutating func unplug() {
        isCharging = nil
        doubtSince = nil
    }
}
