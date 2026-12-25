import Foundation

// Checks the parts of Volt that don't need a Mac's screen or sensors. Run with Tests/run.sh.

var checks = 0
var failures: [String] = []

func expect(_ condition: Bool, _ message: @autoclosure () -> String, line: Int = #line) {
    checks += 1
    if !condition { failures.append("line \(line): \(message())") }
}

func equal<T: Equatable>(_ actual: T, _ expected: T, line: Int = #line) {
    expect(actual == expected, "got \(actual), expected \(expected)", line: line)
}

func close(_ actual: Double?, _ expected: Double, _ accuracy: Double = 0.01, line: Int = #line) {
    expect(actual.map { abs($0 - expected) <= accuracy } ?? false, "got \(actual.map { String($0) } ?? "nil"), expected \(expected)", line: line)
}

func adds(_ flow: PowerFlow?, line: Int = #line) {
    guard let flow else { return expect(false, "no flow", line: line) }
    expect(abs(flow.charger - flow.battery - flow.mac) < 0.0001, "\(flow) doesn't add up", line: line)
}

// MARK: - Sensor values

/// Readings published from real Macs running macOS 27 (github.com/k06a/macpow, dumps).
func testSensorValues() {
    func number(_ type: String, _ bytes: [UInt8], low: Bool = true) -> Double? {
        SMCValue(type: type, bytes: bytes).number(lowByteFirst: low)
    }
    // MacBook Pro M4, on battery.
    close(number("si16", [0xe2, 0xfd]), -542)
    close(number("si32", [0xd2, 0xe7, 0xff, 0xff]), -6190)
    close(number("ui16", [0x9e, 0x2c]), 11422)
    close(number("flt ", [0x69, 0x1a, 0xc6, 0x40]), 6.190724, 0.00001)
    close(number("flt ", [0xb1, 0xc0, 0x6c, 0x41]), 14.797044, 0.00001)
    close(number("si8 ", [0xff]), -1)
    close(number("ui8 ", [0x2b]), 43)
    close(number("ui32", [0x01, 0, 0, 0]), 1)
    // Intel: high byte first, and fixed point.
    close(number("ui16", [0x2c, 0x9e], low: false), 11422)
    close(number("sp78", [0x1e, 0x80]), 30.5)
    close(number("sp78", [0xff, 0x80]), -0.5)
    close(number("fpe2", [0x1f, 0x40]), 2000)
    // Nonsense stays out.
    expect(number("flt ", [0, 0, 0xc0, 0x7f]) == nil, "NaN")
    expect(number("flt ", [0, 0]) == nil, "too short")
    expect(number("{fds", [1, 2, 3, 4]) == nil, "not a number")
    expect(number("hex_", [1]) == nil, "not a number")
}

// MARK: - Fitting readings together

func testFlow() {
    // Charging. The charger's few percent of loss counts for the Mac.
    let charging = PowerFlow(PowerReading(pluggedIn: true, charger: 27.4, battery: 18.4, mac: 8.3))
    adds(charging)
    close(charging?.charger, 27.4); close(charging?.battery, 18.4); close(charging?.mac, 9)

    // The Mac needs more than a small charger gives.
    let draining = PowerFlow(PowerReading(pluggedIn: true, charger: 12.9, battery: -4.2, mac: 16.8))
    adds(draining)
    close(draining?.mac, 17.1)

    // Seconds after plugging in, when the charger's sensor is behind (measured on a MacBook Pro).
    for (battery, charger, mac) in [(-17.975, 14.530, 20.445), (-5.117, 31.686, 19.647), (9.093, 31.686, 19.647), (16.756, 37.393, 22.039)] {
        let flow = PowerFlow(PowerReading(pluggedIn: true, charger: charger, battery: battery, mac: mac, isChanging: true))
        adds(flow)
        close(flow?.mac, mac, 3.1)
    }

    // On battery only the battery counts, even with leftovers from the charger or a wrong sign.
    let unplugged = PowerFlow(PowerReading(pluggedIn: false, charger: 12, battery: -5.3, mac: 5))
    equal(unplugged, PowerFlow(charger: 0, battery: -5.3, mac: 5.3))
    let late = PowerFlow(PowerReading(pluggedIn: false, charger: 27, battery: 18, mac: 8))
    equal(late, PowerFlow(charger: 0, battery: -8, mac: 8))

    // Two sensors are enough, one isn't.
    adds(PowerFlow(PowerReading(pluggedIn: true, charger: 20, battery: nil, mac: 8)))
    close(PowerFlow(PowerReading(pluggedIn: true, charger: 20, battery: nil, mac: 8))?.battery, 12)
    close(PowerFlow(PowerReading(pluggedIn: true, charger: nil, battery: 12, mac: 8))?.charger, 20)
    expect(PowerFlow(PowerReading(pluggedIn: true, charger: 20, battery: nil, mac: nil)) == nil, "one sensor")
    expect(PowerFlow(PowerReading(pluggedIn: false)) == nil, "no sensor")
    // The battery can't take more than comes in.
    let odd = PowerFlow(PowerReading(pluggedIn: true, charger: 5, battery: 9, mac: nil))
    adds(odd)
    expect((odd?.mac ?? -1) >= 0, "negative Mac")
}

func reading(_ charger: Double, _ battery: Double, _ mac: Double, plugged: Bool = true, changing: Bool = false) -> PowerReading {
    PowerReading(pluggedIn: plugged, charger: charger, battery: battery, mac: mac, isChanging: changing)
}

func testTracker() {
    var tracker = FlowTracker()
    expect(tracker.shown == nil && tracker.kind == nil, "starts empty")
    tracker.add(reading(27.4, 18.4, 8.8))
    equal(tracker.kind, .charging)
    equal(tracker.shown, PowerFlow(charger: 27.4, battery: 18.4, mac: 9))

    // One spike doesn't redraw everything.
    tracker.add(reading(27.4, -3, 30.4))
    equal(tracker.kind, .charging)
    adds(tracker.shown)
    for _ in 0..<8 { tracker.add(reading(27.4, 18.4, 9)) }
    equal(tracker.kind, .charging)

    // A change that lasts does.
    for _ in 0..<12 { tracker.add(reading(12.9, -4.2, 17.1)) }
    equal(tracker.kind, .draining)
    close(tracker.shown?.battery, -4.2)
    close(tracker.shown?.mac, 17.1)
    adds(tracker.shown)

    // Unplugging shows right away.
    tracker.add(reading(0, -5.3, 5.3, plugged: false))
    equal(tracker.kind, .onBattery)
    equal(tracker.shown, PowerFlow(charger: 0, battery: -5.3, mac: 5.3))

    // After plugging in, the battery works on for a moment. That's not a weak charger.
    for _ in 0..<4 {
        tracker.add(reading(0.4, -5, 5.4, changing: true))
        equal(tracker.kind, .onBattery)
        adds(tracker.shown)
    }
    tracker.add(reading(27, 18, 9, changing: true))
    equal(tracker.kind, .charging)
    equal(tracker.shown, PowerFlow(charger: 27, battery: 18, mac: 9))

    // But if it stays that way, it is.
    tracker.add(reading(0, -5, 5, plugged: false))
    var count = 0
    while tracker.kind == .onBattery && count < 20 {
        tracker.add(reading(4, -5, 9, changing: count < 6))
        count += 1
    }
    equal(tracker.kind, .draining)
    expect(count >= 5 && count <= 8, "took \(count) readings")

    // Opened seconds after the cable went in, while the battery still does the work: not draining.
    tracker.reset()
    for _ in 0..<4 { tracker.add(reading(0.3, -6, 6, changing: true)); equal(tracker.kind, .onBattery) }
    tracker.add(reading(18, 11, 6.2, changing: true))
    equal(tracker.kind, .charging)
    // At the limit it goes straight to resting.
    tracker.reset()
    for _ in 0..<3 { tracker.add(reading(0, -6, 6, changing: true)) }
    for _ in 0..<3 { tracker.add(reading(6, 0, 6, changing: true)); expect(tracker.kind != .draining, "draining at the limit") }
    equal(tracker.kind, .resting)

    // A 13 W charger while the Mac goes back and forth, with the Mac's own sensor a second late: the
    // charger never shows more than it gives, and no direction comes with 0 W.
    tracker.reset()
    var late = 6.0
    for second in 0..<200 {
        let mac = second / 10 % 2 == 0 ? 6.0 : 22.0
        tracker.add(reading(13, mac < 13 ? (13 - mac) * 0.95 : 13 - mac, late))
        late = mac
        let shown = tracker.shown ?? PowerFlow(charger: 0, battery: 0, mac: 0)
        close(shown.charger, 13)
        expect(abs(shown.battery) > 1, "\(tracker.kind?.rawValue ?? "") with \(shown.battery) W")
    }

    // Unplugging while the gauge is a second behind doesn't promise a day of battery.
    tracker.reset()
    for _ in 0..<4 { tracker.add(reading(8, -0.7, 8.7)) }
    tracker.add(reading(8, -0.7, 8.7, plugged: false, changing: true))
    for _ in 0..<3 { tracker.add(reading(0, -8.7, 8.7, plugged: false, changing: true)) }
    close(tracker.steadyBattery, -8.7, 0.5)

    // At the limit: small wobbles around zero stay "resting", and the numbers still add up.
    tracker.reset()
    for battery in [0, 0.2, -0.3, 0.4, -0.4, 0.1, -0.2] {
        tracker.add(reading(7.6 + battery, battery, 7.6))
        equal(tracker.kind, .resting)
        equal(tracker.shown?.battery, 0)
        adds(tracker.shown)
    }
    // Every step adds up, whatever comes in.
    var random = SystemRandomNumberGenerator()
    for _ in 0..<5000 {
        let plugged = Double.random(in: 0...1, using: &random) > 0.05
        tracker.add(PowerReading(pluggedIn: plugged, charger: Double.random(in: 0...30, using: &random),
                                 battery: Double.random(in: -20...20, using: &random), mac: Double.random(in: 1...30, using: &random)))
        adds(tracker.shown)
        let shown = tracker.shown ?? PowerFlow(charger: -1, battery: 0, mac: -1)
        expect(shown.charger >= 0 && shown.mac >= 0, "negative: \(shown)")
        expect(tracker.kind == .onBattery || plugged, "unplugged but \(tracker.kind?.rawValue ?? "")")
    }
}

func testGauges() {
    // The usual: both say the same.
    close(PowerReading.battery(gauge: -6.1907, ready: -6.1907), -6.1907)
    // One is missing, silent, or has it backwards: amps and volts win.
    close(PowerReading.battery(gauge: -4.2, ready: nil), -4.2)
    close(PowerReading.battery(gauge: nil, ready: 18), 18)
    close(PowerReading.battery(gauge: -4.2, ready: 0), -4.2)
    close(PowerReading.battery(gauge: -4.2, ready: 4.2), -4.2)
    close(PowerReading.battery(gauge: 0, ready: 0), 0)
    expect(PowerReading.battery(gauge: nil, ready: nil) == nil, "nothing")
    close(PowerReading.battery(gauge: 9999, ready: 5), 5)
    // Half a watt is a lot for a small battery and nothing for a big one.
    close(FlowTracker.restingWatts(capacity: 36.5), 0.438); close(FlowTracker.restingWatts(capacity: 99.6), 1.195, 0.001); close(FlowTracker.restingWatts(capacity: nil), 0.5)
    var tracker = FlowTracker()
    tracker.startsAt = FlowTracker.restingWatts(capacity: 36.5)
    for _ in 0..<8 { tracker.add(reading(7, -0.55, 7.5)) }
    equal(tracker.kind, .draining)
    tracker.reset()
    close(tracker.startsAt, 0.438)
}

/// What a MacBook's sensors said, second by second, after a small charger was plugged in:
/// charger, battery and Mac.
func testPluggingIn() {
    let recording = [(0.0, -2.98, 3.06), (0.89, -3.51, 3.28), (3.25, -3.14, 4.79), (4.53, -1.09, 6.63), (6.45, 0.03, 6.30), (8.29, 0.54, 6.85),
                     (8.11, 1.24, 7.94), (9.36, 1.70, 7.28), (8.87, 2.08, 7.82), (8.69, 2.45, 7.37), (8.89, 2.71, 6.36), (9.15, 3.11, 6.28),
                     (9.39, 3.28, 6.20), (10.94, 3.10, 6.17), (10.54, 2.73, 7.66), (11.42, 3.47, 7.64), (10.60, 0.19, 8.02), (9.23, 2.88, 12.14),
                     (9.65, 3.04, 6.89), (10.46, 3.14, 6.68)]
    var tracker = FlowTracker()
    tracker.startsAt = FlowTracker.restingWatts(capacity: 36.6)
    for _ in 0..<5 { tracker.add(PowerReading(pluggedIn: false, charger: 0, battery: -3.7, mac: 3.8)) }
    var kinds: [FlowKind] = []
    for (second, (charger, battery, mac)) in recording.enumerated() {
        tracker.add(PowerReading(pluggedIn: true, charger: charger, battery: battery, mac: mac, isChanging: second < 8))
        if let kind = tracker.kind, kinds.last != kind { kinds.append(kind) }
        if second >= 5 { expect(tracker.kind == .charging, "second \(second): \(String(describing: tracker.kind))") }
        if let flow = tracker.shown { close(flow.charger, flow.battery + flow.mac, 0.05) }
    }
    // Straight from the battery to charging, without calling it anything else in between.
    equal(kinds, [.onBattery, .charging])
}

// MARK: - Words

/// Bolt or plug: the battery's gauge decides, not macOS's flag.
func testChargeWatch() {
    var watch = ChargeWatch()
    watch.startsAt = FlowTracker.restingWatts(capacity: 36.6)
    expect(watch.isCharging == nil && !watch.isUnsure, "starts empty")
    var time = 0.0
    func note(_ watts: Double?, flag: Bool, seconds: Int = 1, every: Double = 1) {
        for _ in 0..<seconds {
            watch.note(flag: flag, watts: watts, at: time)
            time += every
        }
    }

    // After plugging in, macOS takes a minute to notice what the gauge shows within seconds.
    // Measured on a MacBook with a small charger.
    let ramp = [-2.98, -3.51, -3.14, -1.09, 0.03, 0.54, 1.24, 1.70, 2.08, 2.45, 2.71, 3.11, 3.28, 3.10, 2.73, 3.47, 0.19, 2.88, 3.04, 3.14]
    for (second, watts) in ramp.enumerated() {
        note(watts, flag: false)
        equal(watch.isCharging, second >= 8)
    }

    // At the charge limit the battery takes power for a while longer. That's charging.
    note(5.6, flag: true, seconds: 600)
    equal(watch.isCharging, true)
    note(5.6, flag: false, seconds: 600)
    equal(watch.isCharging, true)

    // A busy moment on a small charger doesn't change the icon, and neither does one after the other.
    note(-3.6, flag: true, seconds: 15)
    equal(watch.isCharging, true)
    equal(watch.isUnsure, true)
    note(4.9, flag: true)
    equal(watch.isUnsure, false)
    for second in 0..<300 {
        note(second / 10 % 2 == 0 ? -4 : 3, flag: true)
        equal(watch.isCharging, true)
    }

    // Once the battery is done it's a plug, whatever macOS still says, and it stays one.
    note(0.02, flag: true, seconds: 20)
    equal(watch.isCharging, true)
    note(0.02, flag: true)
    equal(watch.isCharging, false)
    for watts in [0, 0.2, -0.3, 0.4, -0.4, 0.1, -0.2, 0.43] {
        note(watts, flag: true, seconds: 5)
        equal(watch.isCharging, false)
    }
    note(3, flag: false, seconds: 2)
    note(0, flag: false)
    equal(watch.isCharging, false)

    // Calm times get a look every 30 seconds, and every 2 once something is new.
    note(0, flag: false, seconds: 10, every: 30)
    note(4, flag: false, seconds: 3, every: 2)
    equal(watch.isCharging, true)
    note(5, flag: true, seconds: 10, every: 30)
    note(-6, flag: true, seconds: 10, every: 2)
    equal(watch.isCharging, true)
    note(-6, flag: true, seconds: 2, every: 2)
    equal(watch.isCharging, false)

    // Plugging in again starts fresh. The first look can land on a busy moment.
    watch.unplug()
    expect(watch.isCharging == nil && !watch.isUnsure, "unplugged")
    note(-3, flag: true)
    equal(watch.isCharging, true)
    equal(watch.isUnsure, true)
    watch.unplug()
    note(5, flag: false)
    equal(watch.isCharging, true)

    // Without a gauge, or with one that only ever says zero, macOS decides.
    for watts in [nil, 0.0] {
        watch = ChargeWatch()
        for flag in [true, false, true] {
            note(watts, flag: flag, seconds: 60)
            equal(watch.isCharging, flag)
        }
    }
}

func testWords() {
    var facts = PowerWords.Facts(kind: .charging, pluggedIn: true, percent: 62, limit: 85, battery: 18.4, charger: 27.4, chargerRating: 30, capacity: 36.5)
    equal(PowerWords.detail(facts), "25 min to your 85% limit at this pace")
    facts.battery = nil
    equal(PowerWords.detail(facts), "Charging to your 85% limit")
    facts.percent = 85
    equal(PowerWords.detail(facts), "Topping up at your 85% limit")
    // Past the limit it's on its way to full.
    facts.percent = 92; facts.battery = 11
    equal(PowerWords.detail(facts), "15 min until full at this pace")
    facts = PowerWords.Facts(kind: .charging, pluggedIn: true, percent: 34, minutesToFull: 84, battery: 18, capacity: 36.5)
    equal(PowerWords.detail(facts), "1 hr 24 min until full")
    facts.minutesToFull = nil
    equal(PowerWords.detail(facts), "1 hr 15 min until full at this pace")

    facts = PowerWords.Facts(kind: .resting, pluggedIn: true, percent: 85, limit: 85)
    equal(PowerWords.detail(facts), "At your 85% limit, running on the charger")
    facts.percent = 81
    equal(PowerWords.detail(facts), "At your 85% limit, running on the charger")
    facts.percent = 79
    equal(PowerWords.detail(facts), "Not charging, running on the charger")
    facts.percent = 95
    equal(PowerWords.detail(facts), "Above your 85% limit, running on the charger")
    facts.percent = 100; facts.isFull = true
    equal(PowerWords.detail(facts), "Full, running on the charger")
    facts = PowerWords.Facts(kind: .resting, pluggedIn: true, percent: 60)
    equal(PowerWords.detail(facts), "Not charging, running on the charger")

    facts = PowerWords.Facts(kind: .draining, pluggedIn: true, percent: 48, battery: -4.2, charger: 12.9, chargerRating: 13, capacity: 36.5)
    equal(PowerWords.detail(facts), "Charger can't keep up. About 4 hr left")
    facts.charger = 1.2; facts.chargerRating = 30; facts.battery = nil
    equal(PowerWords.detail(facts), "Plugged in, but using the battery")

    facts = PowerWords.Facts(kind: .onBattery, percent: 71, minutesToEmpty: 290, battery: -5.3, capacity: 36.5)
    equal(PowerWords.detail(facts), "4 hr 50 min left")
    facts.minutesToEmpty = nil
    equal(PowerWords.detail(facts), "About 5 hr left")
    facts.battery = nil
    equal(PowerWords.detail(facts), "Working out the time left")
    facts.pluggedIn = true
    equal(PowerWords.detail(facts), "Charger connected, getting started")

    equal(PowerWords.watts(27.44), "27.4 W"); equal(PowerWords.watts(0), "0 W"); equal(PowerWords.watts(126.7), "126.7 W")
    equal(PowerWords.change(18.4), "+18.4 W"); equal(PowerWords.change(-4.2), "−4.2 W"); equal(PowerWords.change(0), "0 W")
    equal(PowerWords.smallWatts(0.212), "212 mW"); equal(PowerWords.smallWatts(0.9996), "1.0 W"); equal(PowerWords.smallWatts(5.42), "5.4 W"); equal(PowerWords.smallWatts(0.0002), "<1 mW"); equal(PowerWords.smallWatts(0), "0 mW")
    equal(PowerWords.about(3.2), "3 min"); equal(PowerWords.about(0.1), "1 min"); equal(PowerWords.about(58), "1 hr"); equal(PowerWords.about(100), "1 hr 45 min")
    equal(PowerWords.about(500), "8 hr"); equal(PowerWords.about(3000), nil); equal(PowerWords.about(.infinity), nil); equal(PowerWords.about(nil), nil)
}

// MARK: - The battery record

func testBatteryDetails() {
    func number(_ value: Int) -> NSNumber { NSNumber(value: value) }
    // macOS 26 and older: everything at the top.
    let old = BatteryDetails(properties: [
        "CycleCount": number(23), "DesignCapacity": number(6249), "NominalChargeCapacity": number(6055), "Voltage": number(13228), "Amperage": number(-1500),
        "PowerTelemetryData": ["SystemPowerIn": number(87770), "BatteryPower": number(-16920), "SystemLoad": number(104690)],
    ])
    equal(old.cycleCount, 23); equal(old.healthPercent, 97)
    close(old.voltage, 13.228); close(old.current, -1.5)
    close(old.recordedCharger, 87.77); close(old.recordedBattery, -16.92); close(old.recordedMac, 104.69)
    close(old.capacity, 69.9, 0.2)
    // macOS 27.2: the capacities moved.
    let new = BatteryDetails(properties: [
        "CycleCount": number(12), "Voltage": number(7700), "MaxCapacity": number(100),
        "BatteryData": ["DesignCapacity": number(6249), "AppleRawMaxCapacity": number(5750), "NominalChargeCapacity": number(5902)],
    ])
    equal(new.cycleCount, 12); equal(new.fullCharge, 5902); equal(new.design, 6249); equal(new.healthPercent, 94)
    // Better than new still reads 100%.
    equal(BatteryDetails(properties: ["DesignCapacity": number(4700), "NominalChargeCapacity": number(4810)]).healthPercent, 100)
    // Negative numbers that arrive as 32 bits without a sign.
    close(BatteryDetails(properties: ["Amperage": NSNumber(value: Int64(4_294_965_796))]).current, -1.5)
    let nothing = BatteryDetails(properties: [:])
    expect(nothing.healthPercent == nil && nothing.capacity == nil && nothing.recordedMac == nil, "empty record")
    equal(BatteryDetails.cells(at: 3.9), 1); equal(BatteryDetails.cells(at: 7.7), 2); equal(BatteryDetails.cells(at: 8.9), 2)
    equal(BatteryDetails.cells(at: 9.6), 3); equal(BatteryDetails.cells(at: 11.4), 3); equal(BatteryDetails.cells(at: 13.2), 3); equal(BatteryDetails.cells(at: 20), nil)
}

func testMaximumCapacity() {
    let report = """
    {"SPPowerDataType":[{"_name":"spbattery_information","sppower_battery_charge_info":{"sppower_battery_state_of_charge":100},
    "sppower_battery_health_info":{"sppower_battery_cycle_count":57,"sppower_battery_health":"Good","sppower_battery_health_maximum_capacity":"97%"}},{"_name":"sppower_information"}]}
    """
    equal(BatteryHealth.maximumCapacity(in: Data(report.utf8)), 97)
    equal(BatteryHealth.maximumCapacity(in: Data("{}".utf8)), nil)
    equal(BatteryHealth.maximumCapacity(in: Data("not json".utf8)), nil)
    equal(BatteryHealth.maximumCapacity(in: Data("{\"a_maximum_capacity\":\"\"}".utf8)), nil)
}

// MARK: - Apps

func testOwners() {
    func owner(_ path: String, _ responsible: String? = nil) -> String { AppEnergy.owner(path: path, responsible: responsible) }
    let chrome = "/Applications/Google Chrome.app"
    let safari = "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app"
    equal(owner(chrome + "/Contents/MacOS/Google Chrome"), chrome)
    equal(owner(chrome + "/Contents/Frameworks/Google Chrome Framework.framework/Versions/1/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)"), chrome)
    equal(owner(safari + "/Contents/MacOS/Safari"), safari)
    let page = "/System/Volumes/Preboot/Cryptexes/Incoming/OS/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.WebContent.xpc/Contents/MacOS/com.apple.WebKit.WebContent"
    equal(owner(page, safari + "/Contents/MacOS/Safari"), safari)
    equal(owner(page), "macOS")
    equal(owner("/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock"), "macOS")
    equal(owner("/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter"), "macOS")
    equal(owner("/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder"), "/System/Library/CoreServices/Finder.app")
    equal(owner("/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"), "/System/Applications/Utilities/Terminal.app")
    equal(owner("/usr/libexec/trustd"), "macOS")
    equal(owner("/usr/local/bin/node"), "/usr/local/bin/node")
    // A game counts for its launcher, a tool for the terminal it runs in.
    equal(owner("/Users/me/Library/Application Support/PrismLauncher/java/bin/java", "/Applications/Prism Launcher.app/Contents/MacOS/prismlauncher"), "/Applications/Prism Launcher.app")
    equal(owner("/opt/homebrew/bin/node", "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"), "/System/Applications/Utilities/Terminal.app")
    equal(owner("/opt/homebrew/bin/node"), "/opt/homebrew/bin/node")
}

func testAppEnergy() {
    typealias Process = ProcessReading.Process
    let old = ProcessReading(uptime: 100, clock: 1000, processes: [
        1: Process(start: 1, time: 5_000_000_000, energy: 10_000_000_000, owner: "A"),
        2: Process(start: 2, time: 0, energy: 1_000_000_000, owner: "A"),
        3: Process(start: 3, time: 0, energy: 500, owner: "B"),
    ])
    let new = ProcessReading(uptime: 102, clock: 3000, processes: [
        1: Process(start: 1, time: 6_000_000_000, energy: 11_000_000_000, owner: "A"),
        2: Process(start: 2, time: 0, energy: 2_000_000_000, owner: "A"),
        // Another process that got the same number.
        3: Process(start: 2000, time: 0, energy: 400_000_000, owner: "C"),
        // Running all along, but only readable now.
        4: Process(start: 5, time: 0, energy: 900_000_000_000, owner: "D"),
    ])
    let watts = AppEnergy.watts(from: old, to: new)
    close(watts["A"], 1); close(watts["C"], 0.2)
    expect(watts["B"] == nil && watts["D"] == nil, "\(watts)")
    close(AppEnergy.load(from: old, to: new)["A"], 0.5)
    expect(AppEnergy.watts(from: new, to: new).isEmpty, "no time passed")
}

// MARK: - The picture

func testLayout() {
    let flows: [(FlowKind, PowerFlow)] = [
        (.charging, PowerFlow(charger: 27.4, battery: 18.4, mac: 9)), (.charging, PowerFlow(charger: 30, battery: 29.9, mac: 0.1)),
        (.resting, PowerFlow(charger: 7.6, battery: 0, mac: 7.6)), (.resting, PowerFlow(charger: 0, battery: 0, mac: 0)),
        (.draining, PowerFlow(charger: 12.9, battery: -4.2, mac: 17.1)), (.draining, PowerFlow(charger: 0, battery: -9, mac: 9)),
        (.onBattery, PowerFlow(charger: 0, battery: -5.3, mac: 5.3)),
    ]
    for (kind, flow) in flows {
        let layout = FlowLayout(flow: flow, kind: kind)
        for node in layout.nodes {
            expect(node.center.y - FlowLayout.tile / 2 >= 0 && node.center.y + FlowLayout.tile / 2 <= FlowLayout.size.height, "\(node) outside")
        }
        for ribbon in layout.ribbons {
            expect(ribbon.start.x < ribbon.end.x, "ribbon runs backwards")
            expect(ribbon.width >= 0 && ribbon.width <= FlowLayout.ribbonWidth + 0.001, "width \(ribbon.width)")
            let start = FlowLayout.point(on: ribbon, at: 0), end = FlowLayout.point(on: ribbon, at: 1)
            expect(abs(start.x - ribbon.start.x) < 0.001 && abs(end.y - ribbon.end.y) < 0.001, "ends")
            expect(FlowLayout.length(of: ribbon) >= ribbon.end.x - ribbon.start.x - 0.01, "length")
            let dots = FlowLayout.dots(on: ribbon, spacing: FlowLayout.dotSpacing)
            let gaps = zip(dots, dots.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
            expect(dots.count >= 6 && (gaps.max() ?? 0) - (gaps.min() ?? 0) < 0.6, "uneven dots \(gaps)")
        }
    }
    let charging = FlowLayout(flow: flows[0].1, kind: .charging)
    close(Double(charging.ribbons[0].width), 22 * 18.4 / 27.4, 0.001)
    // Side by side at the charger, touching, together as wide as they should be.
    close(Double(charging.ribbons[1].start.y - charging.ribbons[0].start.y), 11, 0.001)
    equal(FlowLayout(flow: flows[2].1, kind: .resting).ribbons[0].isIdle, true)
    expect(FlowLayout.dotSpeed(watts: 100) < 80 && FlowLayout.dotSpeed(watts: 0) >= 10, "dot speed")
}

@main
struct Tests {
    static func main() {
        testSensorValues(); testFlow(); testTracker(); testPluggingIn(); testChargeWatch(); testGauges(); testWords(); testBatteryDetails(); testMaximumCapacity(); testOwners(); testAppEnergy(); testLayout()
        print(failures.isEmpty ? "All \(checks) checks passed." : "\(failures.count) of \(checks) checks failed:\n" + failures.joined(separator: "\n"))
        exit(failures.isEmpty ? 0 : 1)
    }
}
