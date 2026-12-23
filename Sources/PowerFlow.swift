import Foundation

/// What the sensors say at one moment, in watts. nil for a sensor this Mac doesn't have.
struct PowerReading: Equatable {
    var pluggedIn: Bool
    /// Coming in from the charger.
    var charger: Double?
    /// Going into the battery. Negative while the battery gives power.
    var battery: Double?
    /// Used by the Mac.
    var mac: Double?
    /// The cable went in or out, or the Mac woke up, only seconds ago. Until the sensors have caught
    /// up and the charger is going, they say little about how things will be.
    var isChanging = false
}

extension PowerReading {
    /// Picks between the two ways to read the battery. They should be the same. If one of them says
    /// nothing or has it the other way around, amps and volts win, because the direction is the one
    /// thing that has to be right.
    static func battery(gauge: Double?, ready: Double?) -> Double? {
        let gauge = gauge.flatMap { abs($0) < 300 ? $0 : nil }
        let ready = ready.flatMap { abs($0) < 300 ? $0 : nil }
        guard let gauge else { return ready }
        guard let ready else { return gauge }
        if gauge == 0 { return ready }
        return ready * gauge > 0 ? ready : gauge
    }
}

/// Where the power goes, in watts. The three always add up: charger = battery + mac, with
/// battery negative while it gives power.
struct PowerFlow: Equatable {
    var charger: Double
    var battery: Double
    var mac: Double

    init(charger: Double, battery: Double, mac: Double) {
        self.charger = charger
        self.battery = battery
        self.mac = mac
    }

    /// Fits the readings together. nil when there are too few of them.
    init?(_ reading: PowerReading) {
        guard reading.pluggedIn else {
            // Unplugged, the battery is the only source, whatever the charger sensor still says. Its
            // gauge needs a second to notice, and until then the Mac's own sensor knows better.
            let given = reading.battery.map { -$0 } ?? 0
            let used = given <= 0.01 || reading.isChanging ? max(given, reading.mac ?? 0) : given
            guard used > 0.01 else { return nil }
            self.init(charger: 0, battery: -used, mac: used)
            return
        }
        switch (reading.charger, reading.battery, reading.mac) {
        case let (charger?, battery?, mac):
            let rest = charger - battery
            // What the charger gives and the battery doesn't take is what the Mac uses. The Mac's own
            // sensor runs a second late, so it only steps in when the other two can't be right: when
            // the charger's is silent, or while everything is still changing.
            let isSilent = charger < 0.5 && (mac ?? 0) - rest > 1
            let isBehind = (reading.isChanging || rest < 0.3) && abs(rest - (mac ?? rest)) > Self.tolerance(charger, mac ?? 0)
            if let mac, isSilent || isBehind {
                let charger = max(0, mac + battery)
                self.init(charger: charger, battery: charger - mac, mac: mac)
            } else if rest >= 0 {
                self.init(charger: charger, battery: battery, mac: rest)
            } else {
                self.init(charger: charger, battery: charger, mac: 0)
            }
        case let (charger?, nil, mac?):
            self.init(charger: charger, battery: charger - mac, mac: mac)
        case let (nil, battery?, mac?):
            let charger = max(0, mac + battery)
            self.init(charger: charger, battery: charger - mac, mac: mac)
        default:
            return nil
        }
    }

    /// How far the readings may be apart and still describe the same moment. Turning the
    /// charger's voltage into the battery's costs a few percent, so they never match exactly.
    private static func tolerance(_ charger: Double, _ mac: Double) -> Double {
        max(2, 0.2 * max(charger, mac))
    }

    func moved(toward other: PowerFlow, by share: Double) -> PowerFlow {
        PowerFlow(charger: charger + (other.charger - charger) * share,
                  battery: battery + (other.battery - battery) * share,
                  mac: mac + (other.mac - mac) * share)
    }
}

/// What the battery is doing, going by the watts.
enum FlowKind: String, CaseIterable {
    /// The charger runs the Mac and fills the battery.
    case charging
    /// The charger runs the Mac and the battery does nothing.
    case resting
    /// It's plugged in, but the Mac uses more than the charger gives. The battery adds the rest.
    case draining
    /// Unplugged. Everything comes from the battery.
    case onBattery
}

/// Remembers when the cable last went in or out, or the Mac woke up. It takes a charger a few seconds
/// to get going after that, and the sensors a few to notice.
struct CableWatch {
    static let settlingTime = 8.0
    private var wasPluggedIn: Bool?
    private var lastChange: Double?

    /// - Parameter time: in seconds, on any clock that keeps running.
    mutating func note(pluggedIn: Bool, at time: Double) {
        if let wasPluggedIn, wasPluggedIn != pluggedIn { lastChange = time }
        wasPluggedIn = pluggedIn
    }

    mutating func noteWake(at time: Double) {
        lastChange = time
    }

    func isChanging(at time: Double) -> Bool {
        lastChange.map { time - $0 < Self.settlingTime } ?? false
    }
}

/// Turns one reading after another into a steady picture. A single odd reading changes nothing, a
/// clear change shows with the second one, and a small one close to zero has to last. The words and
/// the numbers always change together.
struct FlowTracker {
    private(set) var kind: FlowKind?
    private var smooth: PowerFlow?
    private var slow: PowerFlow?
    private var count = 0
    private var doubts = 0

    /// A battery that moves less than this, in watts, is resting. Set for each battery's size, see
    /// `restingWatts`.
    var startsAt = 0.5
    /// Once it charges or drains, it takes less than this to call it resting again.
    private var stopsAt: Double { startsAt * 0.4 }

    /// Around 1% an hour is as good as resting. For a small battery that's under half a watt.
    static func restingWatts(capacity: Double?) -> Double {
        capacity.map { min(1.2, max(0.3, $0 * 0.012)) } ?? 0.5
    }

    /// This many watts away from what's shown is a clear change.
    static let clear = 1.5
    static let readingsToSwitch = 2
    /// Close to zero it has to last longer, or the picture would flip back and forth.
    static let readingsWhenClose = 5

    mutating func reset() {
        let startsAt = self.startsAt
        self = FlowTracker()
        self.startsAt = startsAt
    }

    /// False when the reading doesn't say enough to work with. Then everything stays as it was.
    @discardableResult
    mutating func add(_ reading: PowerReading) -> Bool {
        guard let flow = PowerFlow(reading) else { return false }
        guard reading.pluggedIn else {
            if kind == .onBattery { move(toward: flow) } else { start(with: flow, kind: .onBattery) }
            return true
        }
        var latest = kindWhilePluggedIn(flow)
        // It takes a charger a few seconds to agree on a voltage, and until then the battery does the
        // work. That isn't a charger that can't keep up.
        if latest == .draining && reading.isChanging { latest = .onBattery }

        guard let kind, let smooth else {
            start(with: flow, kind: latest)
            return true
        }
        guard latest != kind else {
            doubts = 0
            move(toward: flow)
            return true
        }
        // Words and numbers wait together until it has lasted, so they never contradict each other.
        doubts += 1
        let isClear = abs(flow.battery - smooth.battery) >= Self.clear
        let isStarting = kind == .onBattery || latest == .onBattery
        // A charger that's getting going passes through "the battery does nothing" on its way to
        // charging it, so that needs a moment more.
        let isPassing = latest == .resting && reading.isChanging
        let enough = isStarting ? (latest == .charging ? 1 : isPassing ? 3 : 2) : isClear ? Self.readingsToSwitch : Self.readingsWhenClose
        if doubts >= enough {
            start(with: flow, kind: latest)
        } else if !isClear {
            move(toward: flow)
        }
        return true
    }

    private mutating func start(with flow: PowerFlow, kind: FlowKind) {
        self.kind = kind
        smooth = flow
        slow = flow
        count = 1
        doubts = 0
    }

    private mutating func move(toward flow: PowerFlow) {
        count += 1
        smooth = smooth?.moved(toward: flow, by: 0.5)
        // A plain average at first, so one odd reading at the start doesn't linger for a minute.
        slow = slow?.moved(toward: flow, by: max(0.06, 1 / Double(count)))
    }

    private func kindWhilePluggedIn(_ flow: PowerFlow) -> FlowKind {
        if flow.battery > (kind == .charging ? stopsAt : startsAt) { return .charging }
        if -flow.battery > (kind == .draining ? stopsAt : startsAt) { return .draining }
        return .resting
    }

    /// The numbers to show, in tenths of a watt that still add up.
    var shown: PowerFlow? {
        guard let kind, let smooth else { return nil }
        let charger = Self.tenths(max(0, smooth.charger))
        switch kind {
        case .onBattery:
            let used = Self.tenths(max(0, smooth.mac))
            return PowerFlow(charger: 0, battery: -used, mac: used)
        case .resting:
            return PowerFlow(charger: charger, battery: 0, mac: charger)
        case .charging:
            let battery = min(charger, max(0, Self.tenths(smooth.battery)))
            return PowerFlow(charger: charger, battery: battery, mac: Self.tenths(charger - battery))
        case .draining:
            let given = max(0, Self.tenths(-smooth.battery))
            return PowerFlow(charger: charger, battery: -given, mac: Self.tenths(charger + given))
        }
    }

    /// The battery's watts averaged over roughly the last quarter of a minute, for time estimates.
    var steadyBattery: Double? {
        slow?.battery
    }

    private static func tenths(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }
}
