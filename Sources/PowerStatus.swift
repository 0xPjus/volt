import AppKit
import IOKit.ps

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

    /// At the charge limit macOS considers charging done ("Charged to 85% Limit"), even while the
    /// battery itself can still report charging. Volt follows macOS there, so the icon shows
    /// the plug.
    func applyingChargeLimit(_ limit: Int) -> PowerStatus {
        guard hasBattery, state == .charging, limit < 100, percent >= limit else { return self }
        var status = self
        status.state = .pluggedIn
        status.minutesToFull = nil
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
    var onChange: (@MainActor (PowerStatus) -> Void)?
    private var runLoopSource: CFRunLoopSource?
    private var timer: Timer?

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

        refresh(force: true)
    }

    func refresh(force: Bool = false) {
        let latest = PowerStatus.read().applyingChargeLimit(PowerControls.chargeLimit(maxAge: 0))
        guard force || latest != status else { return }
        status = latest
        onChange?(latest)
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
