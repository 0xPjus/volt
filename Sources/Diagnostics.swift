import AppKit
import IOKit
import IOKit.ps

/// Two command line modes:
///   Volt --dump-state                what Volt reads from macOS, for bug reports
///   Volt --render-previews <folder>  the pictures in the README, with made-up battery levels
@MainActor
enum Diagnostics {
    // MARK: - Bug reports

    static func dumpState() {
        let raw = PowerStatus.read()
        let limit = PowerControls.chargeLimit(maxAge: 0)
        let status = raw.applyingChargeLimit(limit)
        let style = BatteryIcon.makeStyle(for: status)
        var lines: [String] = []
        lines.append("Volt \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") on macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        lines.append("battery reports: state=\(raw.state.rawValue)")
        lines.append("Volt shows: hasBattery=\(status.hasBattery) percent=\(status.percent) state=\(status.state.rawValue) fullyCharged=\(status.isFullyCharged) lowPowerMode=\(status.lowPowerMode)")
        lines.append("minutesToEmpty=\(text(status.minutesToEmpty)) minutesToFull=\(text(status.minutesToFull)) adapterWatts=\(text(status.adapterWatts))")
        lines.append("charge limit: \(limit)%")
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
        print(lines.joined(separator: "\n"))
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

        let menus: [(String, PowerStatus, Int, Bool)] = [
            ("charging", sample(.charging, 62, minutesToFull: 48), 100, false),
            ("plugged", sample(.pluggedIn, 80), 80, false),
            ("options", sample(.pluggedIn, 80), 80, true),
        ]
        for (name, status, limit, options) in menus {
            drawMenu(status, limit: limit, options: options, appearance: .darkAqua, to: folder.appendingPathComponent("menu-\(name)-dark.png"))
            drawMenu(status, limit: limit, options: options, appearance: .aqua, to: folder.appendingPathComponent("menu-\(name)-light.png"))
        }
        print("previews written to \(folder.path)")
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

    private static func drawMenu(_ status: PowerStatus, limit: Int, options: Bool, appearance name: NSAppearance.Name, to url: URL) {
        let extras = options ? BatteryMenu.Extras(showPercentage: false, openAtLogin: true) : nil
        let rows = BatteryMenu.rows(status: status, limit: limit, apps: [], extras: extras, actions: BatteryMenu.Actions())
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
        guard let bitmap = bitmap(size: container.bounds.size, scale: 3) else { return }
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
