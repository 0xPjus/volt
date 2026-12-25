import AppKit
import IOKit
import IOKit.ps

/// Command line modes:
///   Volt --dump-state                what Volt reads from macOS, for bug reports
///   Volt --power-log <seconds>       what the power sensors say, once a second
///   Volt --render-previews <folder>  the pictures in the README, with made-up battery levels
@MainActor
enum Diagnostics {
    // MARK: - Bug reports

    static func dumpState() {
        let raw = PowerStatus.read()
        let limit = PowerControls.chargeLimit(maxAge: 0)
        let sensors = PowerSensors()
        var watch = ChargeWatch()
        let status = settled(raw, by: &watch, sensors.read(raw), sensors.details, at: 0)
        let style = BatteryIcon.makeStyle(for: status)
        var lines: [String] = []
        lines.append("Volt \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") on macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        lines.append("macOS says: state=\(raw.state.rawValue)")
        lines.append("Volt shows at first look: hasBattery=\(status.hasBattery) percent=\(status.percent) state=\(status.state.rawValue) fullyCharged=\(status.isFullyCharged) lowPowerMode=\(status.lowPowerMode)")
        lines.append("minutesToEmpty=\(text(status.minutesToEmpty)) minutesToFull=\(text(status.minutesToFull)) adapterWatts=\(text(status.adapterWatts))")
        lines.append("charge limit: \(limit)%")
        lines += PowerControls.chargingPreferences().map { "  " + $0 }
        lines.append("icon: glyph=\(style.glyph.rawValue) level=\(style.level) systemArtwork=\(BatteryIcon.usesAppleArtwork)")
        lines.append("menu lines: \(BatteryMenu.infoLines(for: status, limit: limit))")
        if let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let providing = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue() {
            lines.append("providing power source: \(providing)")
        }
        if let battery = PowerStatus.batteryDescription() {
            lines.append("== what macOS says about the battery")
            lines += format(battery)
        }
        lines += powerState(raw, sensors)
        print(lines.joined(separator: "\n"))
    }

    /// What the icon makes of a reading.
    private static func settled(_ status: PowerStatus, by watch: inout ChargeWatch, _ reading: PowerReading, _ details: BatteryDetails, at time: Double) -> PowerStatus {
        guard status.state != .onBattery else {
            watch.unplug()
            return status
        }
        watch.startsAt = FlowTracker.restingWatts(capacity: details.capacity)
        watch.note(flag: status.state == .charging, watts: reading.battery ?? PowerFlow(reading)?.battery, at: time)
        return watch.isCharging.map { status.settled(isCharging: $0) } ?? status
    }

    private static func powerState(_ status: PowerStatus, _ sensors: PowerSensors) -> [String] {
        let reading = sensors.read(status)
        var lines = ["reduce motion: \(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)", "== power sensors"]
        lines += sensors.sensorReport().map { "  " + $0 }
        lines.append("reading: \(text(reading))")
        lines.append("fits together as: \(PowerFlow(reading).map { text($0) } ?? "nothing")")
        lines.append("battery record: \(sensors.details)")
        lines.append("full battery: \(sensors.details.capacity.map { String(format: "%.1f Wh", $0) } ?? "unknown")")
        lines.append("maximum capacity: \(text(BatteryHealth.maximumCapacity()))% in System Settings, \(text(sensors.details.healthPercent))% from the capacities")
        // Only the names, to see where macOS keeps things. No values, so no serial numbers.
        if let properties = PowerSensors.batteryProperties() {
            lines.append("battery record has: \(properties.keys.sorted().joined(separator: ", "))")
            for key in ["BatteryData", "PowerTelemetryData", "AdapterDetails"] {
                guard let nested = properties[key] as? [String: Any] else { continue }
                lines.append("  \(key) has: \(nested.keys.sorted().joined(separator: ", "))")
            }
        }
        return lines
    }

    // MARK: - Power log

    /// Prints a line a second: what macOS and each sensor say, and what the panel makes of it. Then
    /// the apps that used the most in that time.
    static func logPower(seconds: Int) {
        let sensors = PowerSensors()
        let scanner = ProcessScanner()
        var tracker = FlowTracker()
        var changes = CableWatch()
        var watch = ChargeWatch()
        let before = scanner.read()
        for second in 1...max(1, seconds) {
            let status = PowerStatus.read()
            var reading = sensors.read(status)
            let now = ProcessInfo.processInfo.systemUptime
            changes.note(pluggedIn: reading.pluggedIn, at: now)
            reading.isChanging = changes.isChanging(at: now)
            tracker.startsAt = FlowTracker.restingWatts(capacity: sensors.details.capacity)
            tracker.add(reading)
            let shown = tracker.shown.map { text($0) } ?? "nothing"
            let glyph = BatteryIcon.makeStyle(for: settled(status, by: &watch, reading, sensors.details, at: now)).glyph.rawValue
            print("\(second)s  icon \(glyph)  \(status.state.rawValue) \(status.percent)% \(text(status.adapterWatts)) W adapter\(reading.isChanging ? ", changing" : "")  \(sensors.sensorLine())  ->  \(tracker.kind?.rawValue ?? "?"): \(shown)")
            fflush(stdout)
            Thread.sleep(forTimeInterval: 1)
        }
        let after = scanner.read()
        print("apps, \(after.processes.count) processes readable:")
        let watts = AppEnergy.watts(from: before, to: after)
        let load = AppEnergy.load(from: before, to: after)
        for (owner, amount) in (watts.isEmpty ? load : watts).sorted(by: { $0.value > $1.value }).prefix(12) {
            print("  \(watts.isEmpty ? "no energy counters" : PowerWords.smallWatts(amount))  \(Int((load[owner] ?? 0) * 100))% of a core  \((owner as NSString).lastPathComponent)")
        }
    }

    private static func text(_ reading: PowerReading) -> String {
        func watts(_ value: Double?) -> String { value.map { String(format: "%.2f", $0) } ?? "-" }
        return "\(reading.pluggedIn ? "plugged in" : "on battery") charger=\(watts(reading.charger)) battery=\(watts(reading.battery)) mac=\(watts(reading.mac))"
    }

    private static func text(_ flow: PowerFlow) -> String {
        String(format: "charger %.1f W, battery %+.1f W, Mac %.1f W", flow.charger, flow.battery, flow.mac)
    }

    // MARK: - README pictures

    private static func sample(_ state: ChargeState, _ percent: Int, lowPower: Bool = false, minutesToFull: Int? = nil) -> PowerStatus {
        var status = PowerStatus()
        status.hasBattery = true
        status.state = state
        status.percent = percent
        status.lowPowerMode = lowPower
        status.isFullyCharged = state == .pluggedIn && percent >= 100
        status.minutesToFull = minutesToFull
        return status
    }

    static func renderPreviews(to folder: URL) {
        let icons = folder.appendingPathComponent("icons", isDirectory: true)
        try? FileManager.default.createDirectory(at: icons, withIntermediateDirectories: true)
        print("system artwork: \(BatteryIcon.usesAppleArtwork)")

        // Every icon the README shows, big and see-through, for dark and light menu bars.
        var shown: [(String, PowerStatus)] = []
        for percent in 20...85 {
            shown.append((String(format: "charging-%03d", percent), sample(.charging, percent)))
            shown.append((String(format: "battery-%03d", percent), sample(.onBattery, percent)))
        }
        shown.append(("plugged-080", sample(.pluggedIn, 80)))
        shown.append(("plugged-085", sample(.pluggedIn, 85)))
        shown.append(("plugged-100", sample(.pluggedIn, 100)))
        shown.append(("battery-012", sample(.onBattery, 12)))
        shown.append(("low-power-060", sample(.onBattery, 60, lowPower: true)))
        for (name, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", NSAppearance.Name.aqua)] {
            for (icon, status) in shown {
                // The light set is only needed for the few states shown side by side.
                if name == "light" && !["charging-062", "plugged-080", "battery-045", "battery-012", "low-power-060"].contains(icon) { continue }
                drawIcon(status, appearance: appearance, to: icons.appendingPathComponent("\(icon)-\(name).png"))
            }
        }
        // The same states with Volt's own shapes, used where macOS has no artwork to offer.
        BatteryIcon.prefersOwnShapes = true
        for (icon, status) in shown where ["charging-062", "plugged-080", "battery-045"].contains(icon) {
            drawIcon(status, appearance: .darkAqua, to: icons.appendingPathComponent("own-\(icon).png"))
        }
        BatteryIcon.prefersOwnShapes = false

        let menus: [(String, PowerStatus, Int, Double, Bool)] = [
            ("charging", sample(.charging, 62, minutesToFull: 48), 100, 18.4, false),
            ("plugged", sample(.pluggedIn, 80), 80, 0, false),
            ("options", sample(.pluggedIn, 80), 80, 0, true),
        ]
        for (name, status, limit, watts, options) in menus {
            for (look, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", NSAppearance.Name.aqua)] {
                drawMenu(status, limit: limit, watts: watts, options: options, appearance: appearance, to: folder.appendingPathComponent("menu-\(name)-\(look).png"))
            }
        }
        for kind in FlowKind.allCases {
            guard let demo = PowerDemo(name: kind.rawValue) else { continue }
            for (name, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", NSAppearance.Name.aqua)] {
                drawPower(demo.snapshot, appearance: appearance, to: folder.appendingPathComponent("power-\(kind.rawValue)-\(name).png"))
            }
        }
        print("previews written to \(folder.path)")
    }

    private static func drawPower(_ snapshot: PowerSnapshot, appearance name: NSAppearance.Name, to url: URL) {
        // With an arrow, like on screen.
        let view = PowerView(place: .panel, movesDots: false, actions: PowerView.Actions(goBack: {}))
        view.show(snapshot)
        let container = MenuBackground(frame: view.frame)
        container.appearance = NSAppearance(named: name)
        container.addSubview(view)
        guard let bitmap = bitmap(size: container.bounds.size, scale: 4) else { return }
        container.cacheDisplay(in: container.bounds, to: bitmap)
        write(bitmap, to: url)
    }

    private static func drawIcon(_ status: PowerStatus, appearance name: NSAppearance.Name, to url: URL) {
        guard let bitmap = bitmap(size: BatteryIcon.size, scale: 14),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
            let ink: NSColor = name == .darkAqua ? .white : .black
            BatteryIcon.draw(BatteryIcon.makeStyle(for: status), ink: ink, at: .zero)
        }
        NSGraphicsContext.restoreGraphicsState()
        write(bitmap, to: url)
    }

    private static func drawMenu(_ status: PowerStatus, limit: Int, watts: Double, options: Bool, appearance name: NSAppearance.Name, to url: URL) {
        let extras = options ? BatteryMenu.Extras(showPercentage: false, openAtLogin: true) : nil
        let actions = BatteryMenu.Actions()
        let battery = BatteryStatusRows(actions: actions)
        battery.show(status, limit: limit)
        battery.power.value = PowerWords.change(watts)
        let rows = BatteryMenu.rows(top: battery, lowPower: status.lowPowerMode, apps: [], extras: extras, actions: actions).filter { !$0.isLeftOut }
        let top: CGFloat = 6
        let bottom: CGFloat = 6.5
        let height = rows.reduce(top + bottom) { $0 + $1.frame.height }
        let container = MenuBackground(frame: NSRect(x: 0, y: 0, width: MenuMetrics.width, height: height))
        container.appearance = NSAppearance(named: name)
        var y = top
        for row in rows {
            row.frame.origin = NSPoint(x: 0, y: y)
            container.addSubview(row)
            y += row.frame.height
        }
        guard let bitmap = bitmap(size: container.bounds.size, scale: 4) else { return }
        container.cacheDisplay(in: container.bounds, to: bitmap)
        write(bitmap, to: url)
    }

    // MARK: - Helpers

    private static func bitmap(size: NSSize, scale: CGFloat) -> NSBitmapImageRep? {
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        bitmap?.size = size
        return bitmap
    }

    private static func write(_ bitmap: NSBitmapImageRep, to url: URL) {
        do {
            try bitmap.representation(using: .png, properties: [:])?.write(to: url)
        } catch {
            print("couldn't save \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    private static func text(_ value: Int?) -> String {
        value.map { String($0) } ?? "unknown"
    }

    /// One "key = value" line per entry, without serial numbers.
    private static func format(_ dictionary: [String: Any], indent: String = "  ") -> [String] {
        var lines: [String] = []
        for key in dictionary.keys.sorted() {
            if key.localizedCaseInsensitiveContains("serial") { continue }
            guard let value = dictionary[key] else { continue }
            if let nested = value as? [String: Any] {
                lines.append("\(indent)\(key):")
                lines += format(nested, indent: indent + "  ")
            } else {
                lines.append("\(indent)\(key) = \(value)")
            }
        }
        return lines
    }
}

/// The menu's background in the README pictures.
private final class MenuBackground: NSView {
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        (dark ? NSColor(srgbRed: 0.2, green: 0.2, blue: 0.2, alpha: 1) : NSColor(srgbRed: 0.965, green: 0.965, blue: 0.97, alpha: 1)).setFill()
        bounds.fill()
    }
}
