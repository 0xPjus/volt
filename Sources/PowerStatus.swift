import AppKit
import IOKit.ps
import os

/// What the battery is doing, as far as the menu bar icon is concerned.
enum ChargeState: String {
    /// The adapter is connected and the battery is charging.
    case charging
    /// The adapter is connected but the battery isn't charging: it's held at the charge
    /// limit, already full, or paused by Optimized Battery Charging. The Mac runs on the adapter.
    case pluggedIn
    /// No adapter: the Mac runs on its battery.
    case onBattery
}

struct PowerStatus: Equatable {
    var hasBattery = false
    var percent = 0
    var state = ChargeState.pluggedIn
    var isFullyCharged = false
    /// Minutes left on battery. nil while macOS is still estimating.
    var minutesToEmpty: Int?
    /// Minutes until full while charging. nil when unknown.
    var minutesToFull: Int?
    var adapterWatts: Int?
    var lowPowerMode = false

    static func read() -> PowerStatus {
        var status = PowerStatus()
        status.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled

        if let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any],
           let watts = adapter[kIOPSPowerAdapterWattsKey] as? Int, watts > 0 {
            status.adapterWatts = watts
        }

        guard let battery = batteryDescription() else {
            // A desktop Mac: no battery, always on adapter power.
            return status
        }
        status.hasBattery = true

        let current = battery[kIOPSCurrentCapacityKey] as? Int ?? 0
        let maximum = battery[kIOPSMaxCapacityKey] as? Int ?? 100
        if maximum > 0 {
            let percent = (Double(current) * 100 / Double(maximum)).rounded()
            status.percent = min(100, max(0, Int(percent)))
        }

        let onAdapter = (battery[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
        let charging = battery[kIOPSIsChargingKey] as? Bool ?? false
        let charged = battery[kIOPSIsChargedKey] as? Bool ?? false

        if charging {
            status.state = .charging
            if let minutes = battery[kIOPSTimeToFullChargeKey] as? Int, minutes > 0 {
                status.minutesToFull = minutes
            }
        } else if onAdapter {
            status.state = .pluggedIn
        } else {
            status.state = .onBattery
            if let minutes = battery[kIOPSTimeToEmptyKey] as? Int, minutes > 0 {
                status.minutesToEmpty = minutes
            }
        }
        status.isFullyCharged = charged || (onAdapter && !charging && status.percent >= 100)
        return status
    }

    /// The same, with the battery's gauge deciding whether it's charging instead of macOS's flag. See
    /// `ChargeWatch`.
    func settled(isCharging: Bool) -> PowerStatus {
        guard hasBattery, state != .onBattery else { return self }
        var status = self
        status.state = isCharging ? .charging : .pluggedIn
        if !isCharging { status.minutesToFull = nil }
        return status
    }

    /// The description of the Mac's internal battery, if it has one.
    static func batteryDescription() -> [String: Any]? {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else {
            return nil
        }
        for source in sources {
            let unmanaged = IOPSGetPowerSourceDescription(snapshot, source)
            guard let description = unmanaged?.takeUnretainedValue() as? [String: Any] else { continue }
            let isBattery = (description[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType
            let isPresent = description[kIOPSIsPresentKey] as? Bool ?? true
            if isBattery && isPresent {
                return description
            }
        }
        return nil
    }
}

/// Keeps a fresh PowerStatus and reports each change.
@MainActor
final class PowerMonitor: NSObject {
    private(set) var status = PowerStatus.read()
    private var limit = 100
    var onChange: (@MainActor (PowerStatus) -> Void)?
    private var runLoopSource: CFRunLoopSource?
    private var timer: Timer?

    private var watch = ChargeWatch()
    /// The battery's gauge gets asked in the background. If an answer ever takes long, the icon goes
    /// by macOS's flag and the menu bar keeps working.
    private let queue = DispatchQueue(label: "Volt.icon", qos: .utility)
    private let sensors = PowerSensors()
    private var isLooking = false
    private var lastLook: TimeInterval?
    private var lastWatts: Double?
    private var quickTimer: Timer?
    private var quickUntil: TimeInterval = 0

    func start() {
        // IOKit calls this on every power source change: adapter plugged in or out,
        // charging started or stopped, percentage, time estimates. It runs on the main
        // run loop, so it's on the main thread.
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            let monitor = Unmanaged<PowerMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                monitor.refresh()
            }
        }
        if let source = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = source
        }

        NotificationCenter.default.addObserver(
            self, selector: #selector(lowPowerModeChanged(_:)),
            name: .NSProcessInfoPowerStateDidChange, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake(_:)),
            name: NSWorkspace.didWakeNotification, object: nil)

        // Safety net, in case a change ever arrives without a notification.
        let timer = Timer(timeInterval: 30, target: self, selector: #selector(tick(_:)), userInfo: nil, repeats: true)
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        quickUntil = ProcessInfo.processInfo.systemUptime + 30
        refresh(force: true)
    }

    func refresh(force: Bool = false) {
        show(PowerStatus.read(), force: force)
        look()
    }

    /// One line for each time the icon changes, so a wrong one can still be explained later:
    /// log show --last 1d --predicate 'subsystem == "Volt"'
    private static let log = Logger(subsystem: "Volt", category: "icon")

    private func show(_ latest: PowerStatus, force: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        let flagged = latest.state
        var latest = latest
        if latest.state == .onBattery {
            watch.unplug()
        } else {
            // It takes a charger a few seconds to get going, and macOS up to a minute to notice.
            if status.state == .onBattery { quickUntil = now + 90 }
            if let isCharging = watch.isCharging, let lastLook, now - lastLook < 75 {
                latest = latest.settled(isCharging: isCharging)
            }
        }
        let limit = PowerControls.chargeLimit(maxAge: 0)
        let isNew = force || latest != status || limit != self.limit
        if force || latest.state != status.state {
            let gauge = lastWatts.map { PowerWords.change($0) } ?? "not read yet"
            let line = "\(latest.state.rawValue) at \(latest.percent)%, limit \(limit)%. macOS says \(flagged.rawValue), battery \(gauge)"
            Self.log.notice("\(line, privacy: .public)")
        }
        status = latest
        self.limit = limit
        setPace(now)
        if isNew { onChange?(latest) }
    }

    /// Asks the battery's gauge.
    private func look() {
        guard !isLooking, status.hasBattery, status.state != .onBattery else { return }
        isLooking = true
        let sensors = self.sensors
        queue.async { [weak self] in
            let status = PowerStatus.read()
            let reading = sensors.read(status)
            let details = sensors.details
            onMain {
                self?.isLooking = false
                self?.add(reading, details, isFlagged: status.state == .charging)
            }
        }
    }

    /// Takes in what the gauge says. While the power numbers are on screen they pass on theirs too, so
    /// the icon, the menu and the numbers all go by the same readings.
    func add(_ reading: PowerReading, _ details: BatteryDetails, isFlagged: Bool) {
        // The cable may have gone out in the meantime.
        let latest = PowerStatus.read()
        if reading.pluggedIn, latest.state != .onBattery {
            let now = ProcessInfo.processInfo.systemUptime
            lastLook = now
            lastWatts = reading.battery ?? PowerFlow(reading)?.battery
            watch.startsAt = FlowTracker.restingWatts(capacity: details.capacity)
            watch.note(flag: isFlagged, watts: lastWatts, at: now)
        }
        show(latest)
    }

    /// Looks every 2 seconds right after plugging in and while the gauge says something new.
    /// Otherwise every 30 seconds is plenty.
    private func setPace(_ now: TimeInterval) {
        guard status.state != .onBattery, watch.isUnsure || now < quickUntil else {
            quickTimer?.invalidate()
            quickTimer = nil
            return
        }
        guard quickTimer == nil else { return }
        let timer = Timer(timeInterval: 2, target: self, selector: #selector(quickTick(_:)), userInfo: nil, repeats: true)
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        quickTimer = timer
    }

    @objc private func quickTick(_ timer: Timer) {
        look()
    }

    @objc private func tick(_ timer: Timer) {
        refresh()
    }

    @objc private func didWake(_ notification: Notification) {
        refresh()
    }

    /// Low Power Mode changes are posted on a background queue.
    @objc nonisolated private func lowPowerModeChanged(_ notification: Notification) {
        Task { @MainActor [weak self] in
            self?.refresh()
        }
    }
}
