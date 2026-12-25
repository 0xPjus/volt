import AppKit

/// Everything the power panel shows at one moment.
struct PowerSnapshot {
    var flow: PowerFlow
    var kind: FlowKind
    var status: PowerStatus
    /// The charge limit from Battery Settings, 100 when there's none.
    var limit: Int
    /// System Settings' "Maximum Capacity", in percent. nil while macOS is still being asked.
    var maximumCapacity: Int?
    var cycleCount: Int?
    /// One line about what's going on, like "About 40 min to your 85% limit".
    var detail: String
    /// nil until the first measurement is in.
    var apps: [EnergyMonitor.Use]?
}

/// Live power numbers for the menu, the panel and the window.
///
/// It only measures while one of them is on screen. Everything that asks the system for something
/// happens on a background queue: if an answer ever takes long, the numbers pause, and the menu
/// bar keeps working.
@MainActor
final class PowerMeter: NSObject {
    enum Viewer: Hashable { case menu, panel, window }

    private(set) var snapshot: PowerSnapshot?
    /// What each viewer gets told: the latest numbers, or nil when there aren't any to be had.
    private var viewers: [Viewer: @MainActor (PowerSnapshot?) -> Void] = [:]
    /// Gets every reading: what the sensors say, the battery's record, and whether macOS says it's
    /// charging.
    var onReading: (@MainActor (PowerReading, BatteryDetails, Bool) -> Void)?
    private let energy: EnergyMonitor
    private let demo: PowerDemo?

    private let queue = DispatchQueue(label: "Volt.power", qos: .userInitiated)
    private let sensors = PowerSensors()
    private var tracker = FlowTracker()
    private var timer: Timer?
    private var ticks = 0
    private var isReading = false
    /// When the last numbers came in.
    private var lastReading: TimeInterval?
    private var cable = CableWatch()
    private var started: TimeInterval = 0
    private var apps: [EnergyMonitor.Use]?

    private var maximumCapacity: Int?
    private var maximumCapacityAsked: Date?
    private var maximumCapacityAnswered = false

    /// - Parameter demo: made-up numbers for pictures, instead of this Mac's.
    init(energy: EnergyMonitor, demo: PowerDemo? = nil) {
        self.energy = energy
        self.demo = demo
        super.init()
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(didWake(_:)), name: NSWorkspace.didWakeNotification, object: nil)
        center.addObserver(self, selector: #selector(screenWentOff(_:)), name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(screenCameOn(_:)), name: NSWorkspace.screensDidWakeNotification, object: nil)
    }

    // MARK: - Who's watching

    /// Starts measuring for `viewer` and reports about once a second. If there are recent numbers,
    /// it gets those right away. When none come in for a while, it gets nil.
    func watch(_ viewer: Viewer, _ update: @escaping @MainActor (PowerSnapshot?) -> Void) {
        viewers[viewer] = update
        if isFresh, let snapshot {
            update(snapshot)
        } else {
            tracker.reset()
            snapshot = nil
            apps = nil
        }
        // The panel and the window list the apps, the menu doesn't.
        if viewer != .menu { measureApps() }
        startTimer()
    }

    private func startTimer() {
        guard timer == nil, !viewers.isEmpty else { return }
        ticks = 0
        started = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1, target: self, selector: #selector(tick(_:)), userInfo: nil, repeats: true)
        timer.tolerance = 0.1
        // Also while a menu is open.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        measure()
    }

    func unwatch(_ viewer: Viewer) {
        viewers[viewer] = nil
        if viewers.isEmpty { stopTimer() }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    /// Nobody can see the numbers with the screen off.
    @objc private func screenWentOff(_ notification: Notification) {
        stopTimer()
    }

    @objc private func screenCameOn(_ notification: Notification) {
        startTimer()
    }

    /// Called for every change macOS reports, also while nobody's watching the numbers.
    func powerChanged(pluggedIn: Bool) {
        cable.note(pluggedIn: pluggedIn, at: ProcessInfo.processInfo.systemUptime)
        if timer != nil { measure() }
    }

    private var isFresh: Bool {
        guard let lastReading else { return false }
        return ProcessInfo.processInfo.systemUptime - lastReading < 5
    }

    // MARK: - Measuring

    @objc private func tick(_ timer: Timer) {
        ticks += 1
        measure()
        if ticks % 2 == 0 { measureApps() }
        // Old numbers shouldn't pass for live ones.
        if demo == nil, ProcessInfo.processInfo.systemUptime - max(started, lastReading ?? 0) > 6 {
            snapshot = nil
            for update in viewers.values { update(nil) }
        }
    }

    /// Whatever the numbers were before the Mac slept, they're not that anymore.
    @objc private func didWake(_ notification: Notification) {
        tracker.reset()
        snapshot = nil
        lastReading = nil
        started = ProcessInfo.processInfo.systemUptime
        cable.noteWake(at: started)
        let sensors = self.sensors
        queue.async { sensors.forgetDetails() }
    }

    private func measure() {
        if let demo {
            snapshot = demo.snapshot
            report()
            return
        }
        readMaximumCapacity()
        guard !isReading else { return }
        isReading = true
        let sensors = self.sensors
        queue.async { [weak self] in
            let status = PowerStatus.read()
            let reading = sensors.read(status)
            let details = sensors.details
            onMain { self?.finish(status, reading, details) }
        }
    }

    private func finish(_ status: PowerStatus, _ reading: PowerReading, _ details: BatteryDetails) {
        isReading = false
        onReading?(reading, details, status.state == .charging)
        let now = ProcessInfo.processInfo.systemUptime
        if let lastReading, now - lastReading > 5 { tracker.reset() }
        cable.note(pluggedIn: reading.pluggedIn, at: now)
        var reading = reading
        reading.isChanging = cable.isChanging(at: now)
        tracker.startsAt = FlowTracker.restingWatts(capacity: details.capacity)
        guard tracker.add(reading), let flow = tracker.shown, let kind = tracker.kind else { return }
        lastReading = now

        let limit = PowerControls.chargeLimit(maxAge: 30)
        let facts = PowerWords.Facts(
            kind: kind, pluggedIn: reading.pluggedIn, percent: status.percent, isFull: status.isFullyCharged, limit: limit,
            minutesToFull: status.minutesToFull, minutesToEmpty: status.minutesToEmpty,
            battery: tracker.steadyBattery, charger: flow.charger, chargerRating: status.adapterWatts,
            capacity: details.capacity)
        snapshot = PowerSnapshot(
            flow: flow, kind: kind, status: status, limit: limit,
            maximumCapacity: maximumCapacity ?? (maximumCapacityAnswered ? details.healthPercent : nil), cycleCount: details.cycleCount,
            detail: PowerWords.detail(facts), apps: apps)
        report()
    }

    private func report() {
        guard let snapshot else { return }
        for update in viewers.values { update(snapshot) }
    }

    private func measureApps() {
        guard demo == nil, viewers[.panel] != nil || viewers[.window] != nil else { return }
        energy.measure(count: 5) { [weak self] apps in
            self?.apps = apps
            self?.snapshot?.apps = apps
            self?.report()
        }
    }

    /// Asks once a day. Battery health doesn't change faster than that.
    private func readMaximumCapacity() {
        if let maximumCapacityAsked, Date().timeIntervalSince(maximumCapacityAsked) < 24 * 60 * 60 { return }
        maximumCapacityAsked = Date()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let percent = BatteryHealth.maximumCapacity()
            onMain {
                self?.maximumCapacityAnswered = true
                if let percent { self?.maximumCapacity = percent }
            }
        }
    }
}
