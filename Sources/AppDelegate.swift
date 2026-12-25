import AppKit

/// Builds the battery menu's rows. A plain click shows the ones people know from macOS; a
/// right-click or Option-click adds Volt's own options at the bottom.
@MainActor
enum BatteryMenu {
    struct Actions {
        var showPower: (@MainActor () -> Void)?
        var chargeToFull: (@MainActor () -> Void)?
        var toggleLowPower: (@MainActor () -> Void)?
        var openSettings: (@MainActor () -> Void)?
        var toggleShowPercentage: (@MainActor () -> Void)?
        var toggleOpenAtLogin: (@MainActor () -> Void)?
        var about: (@MainActor () -> Void)?
        var quit: (@MainActor () -> Void)?
    }

    struct Extras {
        var showPercentage: Bool
        var openAtLogin: Bool
    }

    /// - Parameter top: the rows about the battery itself.
    static func rows(top: BatteryStatusRows, lowPower: Bool, apps: [NSRunningApplication], extras: Extras?, actions: Actions) -> [MenuRowView] {
        var rows = top.all
        rows.append(SeparatorRow())
        rows.append(SectionHeaderRow("Energy Mode"))
        rows.append(ToggleRow("Low Power", symbolName: "battery.25percent", isOn: lowPower, action: actions.toggleLowPower))
        rows.append(SeparatorRow())
        if apps.isEmpty {
            rows.append(InfoRow("No Apps Using Significant Energy", height: MenuMetrics.rowHeight))
        } else {
            rows.append(SectionHeaderRow("Using Significant Energy"))
            for app in apps {
                rows.append(AppRow(name: app.localizedName ?? "App", icon: app.icon))
            }
        }
        rows.append(SeparatorRow())
        rows.append(ActionRow("Battery Settings…", action: actions.openSettings))
        if let extras {
            rows.append(SeparatorRow())
            rows.append(ActionRow("Show Percentage", checked: extras.showPercentage, action: actions.toggleShowPercentage))
            rows.append(ActionRow("Open at Login", checked: extras.openAtLogin, action: actions.toggleOpenAtLogin))
            rows.append(ActionRow("About Volt", action: actions.about))
            rows.append(ActionRow("Quit Volt", action: actions.quit))
        }
        return rows
    }

    /// The gray lines under "Battery", with Control Center's own wording.
    static func infoLines(for status: PowerStatus, limit: Int) -> [String] {
        guard status.hasBattery else { return ["Power Source: Power Adapter"] }
        switch status.state {
        case .onBattery:
            return ["Power Source: Battery"]
        case .charging:
            var lines = ["Power Source: Power Adapter"]
            // At the limit it often takes power for a while longer. Past it, macOS is filling the
            // battery up, like after its own "Charge to Full Now".
            if limit < 100 && status.percent <= limit {
                lines.append("Charging to \(limit)% Limit")
            } else if status.percent >= 100 {
                lines.append("Finishing Charge")
            } else if let minutes = status.minutesToFull {
                lines.append(minutes > 600 ? "More than 10 hours until fully charged" : "\(duration(minutes)) until fully charged")
            }
            return lines
        case .pluggedIn:
            var lines = ["Power Source: Power Adapter"]
            if status.isFullyCharged || status.percent >= 100 {
                lines.append("Fully Charged")
            } else if limit < 100 && status.percent >= limit - 1 {
                lines.append("Charged to \(limit)% Limit")
            } else {
                lines.append("Battery Is Not Charging")
            }
            return lines
        }
    }

    static func showsChargeToFull(status: PowerStatus, limit: Int) -> Bool {
        status.hasBattery && status.state == .pluggedIn && !status.isFullyCharged
            && status.percent < 100 && limit < 100 && status.percent >= limit - 1
    }

    static func duration(_ minutes: Int) -> String {
        let hours = minutes / 60
        let rest = minutes % 60
        if hours == 0 { return "\(rest) min" }
        return rest == 0 ? "\(hours) hr" : "\(hours) hr \(rest) min"
    }
}

/// The top of the menu: how the battery is doing. Plugging in or out changes these rows while the
/// menu is open.
@MainActor
final class BatteryStatusRows {
    private let header = HeaderRow("Battery")
    private let lines = [InfoRow(""), InfoRow("")]
    private let powerSeparator = SeparatorRow()
    let power: PowerFlowRow
    private let fullSeparator = SeparatorRow()
    private let full: ActionRow

    /// The menu's top left corner on the screen, from the moment Power Flow gets clicked. The panel
    /// opens right there. The icon's own place would do too, but macOS 27 doesn't always know that.
    private(set) var corner: NSPoint?

    init(actions: BatteryMenu.Actions) {
        power = PowerFlowRow(action: actions.showPower)
        full = ActionRow("Charge to Full…", action: actions.chargeToFull)
        power.onClick = { [weak self] in self?.rememberCorner() }
    }

    private func rememberCorner() {
        guard let window = header.window else { return }
        let row = window.convertToScreen(header.convert(header.bounds, to: nil))
        corner = NSPoint(x: row.minX, y: row.maxY + MenuMetrics.topPadding)
    }

    var all: [MenuRowView] {
        [header, lines[0], lines[1], powerSeparator, power, fullSeparator, full]
    }

    func show(_ status: PowerStatus, limit: Int) {
        header.value = status.hasBattery ? "\(status.percent)%" : ""
        let texts = BatteryMenu.infoLines(for: status, limit: limit)
        for (index, line) in lines.enumerated() {
            line.text = index < texts.count ? texts[index] : ""
            line.isLeftOut = index >= texts.count
        }
        powerSeparator.isLeftOut = !status.hasBattery
        power.isLeftOut = !status.hasBattery
        let canFill = BatteryMenu.showsChargeToFull(status: status, limit: limit)
        fullSeparator.isLeftOut = !canFill
        full.isLeftOut = !canFill
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var monitor: PowerMonitor!
    private var energy: EnergyMonitor!
    private var meter: PowerMeter!
    private var powerPanel: PowerPanel!
    private var powerWindow: PowerWindow!
    /// The changing rows of the menu that opened last.
    private var statusRows: BatteryStatusRows?
    /// Made-up numbers for pictures, see `Volt --demo`.
    private let demo: PowerDemo?
    private let showPercentageKey = "showPercentage"

    private var showPercentage: Bool {
        get { UserDefaults.standard.bool(forKey: showPercentageKey) }
        set { UserDefaults.standard.set(newValue, forKey: showPercentageKey) }
    }

    init(demo: PowerDemo? = nil) {
        self.demo = demo
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard InstallCheck.passes() else {
            NSApp.terminate(nil)
            return
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "VoltBattery"
        statusItem.button?.imageScaling = .scaleNone

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu

        energy = EnergyMonitor()
        energy.start()

        meter = PowerMeter(energy: energy, demo: demo)
        powerPanel = PowerPanel(meter: meter)
        powerWindow = PowerWindow(meter: meter)
        powerPanel.goBack = { [weak self] corner in self?.openMenu(at: corner) }
        powerPanel.openWindow = { [weak self] in self?.powerWindow.open() }
        powerWindow.onHidden = { [weak self] in self?.giveKeyboardBack() }

        monitor = PowerMonitor()
        monitor.onChange = { [weak self] status in self?.statusChanged(status) }
        meter.onReading = { [weak self] reading, details, isFlagged in
            self?.monitor.add(reading, details, isFlagged: isFlagged)
        }
        monitor.start()

        NotificationCenter.default.addObserver(
            self, selector: #selector(windowClosed(_:)), name: NSWindow.willCloseNotification, object: nil)

        if let demo {
            showDemo(demo)
        } else {
            welcomeOnFirstLaunch()
        }
    }

    /// Called for every change macOS reports, like the charger going in or out. The icon, an open
    /// menu and the power numbers all follow right away.
    private func statusChanged(_ status: PowerStatus) {
        let shown = demo?.snapshot.status ?? status
        updateButton(with: shown)
        statusRows?.show(shown, limit: demo?.snapshot.limit ?? PowerControls.chargeLimit())
        meter.powerChanged(pluggedIn: status.state != .onBattery)
    }

    /// `Volt --demo charging panel` opens the menu, the panel or the window by itself.
    private func showDemo(_ demo: PowerDemo) {
        updateButton(with: demo.snapshot.status)
        onMain(after: 1) { [weak self] in
            switch CommandLine.arguments.last {
            case "menu": self?.openMenu()
            case "panel": self?.showPower()
            case "window": self?.powerWindow.open()
            default: break
            }
        }
    }

    private var hasBattery: Bool { (demo?.snapshot.status ?? monitor.status).hasBattery }

    /// Opening Volt again while it's running, like from Spotlight, shows the power window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Not underneath one of Volt's alerts, or before it's done starting up.
        if NSApp.modalWindow == nil, monitor != nil, hasBattery { powerWindow.open() }
        return false
    }

    // MARK: - Giving the keyboard back

    @objc private func windowClosed(_ notification: Notification) {
        giveKeyboardBack()
    }

    /// Lets you type on in the app you see in the menu bar once Volt has no window left. macOS only
    /// does that by itself for apps with a Dock icon.
    private func giveKeyboardBack() {
        onMain(after: 0.1) {
            guard NSApp.isActive, NSApp.keyWindow == nil, NSApp.modalWindow == nil,
                  let app = NSWorkspace.shared.menuBarOwningApplication, app != .current else { return }
            NSApp.yieldActivation(to: app)
            app.activate(from: .current)
        }
    }

    // MARK: - First launch

    /// Volt has no window and no Dock icon, so the first launch says where it went.
    private func welcomeOnFirstLaunch() {
        let key = "didWelcome"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        onMain(after: 0.6) { [weak self] in
            let atLogin = NSButton(checkboxWithTitle: "Open Volt at login", target: nil, action: nil)
            atLogin.state = .on
            atLogin.sizeToFit()
            let alert = NSAlert()
            alert.messageText = "Volt is in your menu bar"
            alert.informativeText = "A bolt means the battery is charging. A plug means the Mac runs on the charger and the battery is resting.\n\nTwo batteries up there now? Turn off the built-in one in System Settings, under Menu Bar.\n\nRight-click Volt for its options and Quit."
            alert.accessoryView = atLogin
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Open System Settings")
            // A menu bar app can't come forward on its own, a normal one can.
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            let answer = alert.runModal()
            NSApp.setActivationPolicy(.accessory)
            LoginItem.setEnabled(atLogin.state == .on)
            if answer == .alertSecondButtonReturn {
                PowerControls.openMenuBarSettings()
            } else {
                self?.giveKeyboardBack()
            }
        }
    }

    private func showAbout() {
        let link = "https://github.com/0xPjus/volt"
        let credits = NSMutableAttributedString(
            string: "Tells charging apart from plugged in.\nVibecoded with Claude.\n",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor])
        credits.append(NSAttributedString(
            string: "github.com/0xPjus/volt",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .link: URL(string: link)!]))
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        credits.addAttribute(.paragraphStyle, value: centered, range: NSRange(location: 0, length: credits.length))
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    // MARK: - Menu bar button

    private func updateButton(with status: PowerStatus) {
        guard let button = statusItem.button else { return }
        button.image = BatteryIcon.image(for: status)
        if showPercentage && status.hasBattery {
            button.title = "\(status.percent)%"
            button.imagePosition = .imageRight
        } else {
            button.title = ""
            button.imagePosition = .imageOnly
        }
        let summary = Self.summary(of: status)
        button.toolTip = summary
        button.setAccessibilityLabel(summary)
    }

    static func summary(of status: PowerStatus) -> String {
        guard status.hasBattery else { return "No battery found" }
        let state: String
        switch status.state {
        case .charging: state = "Charging"
        case .pluggedIn: state = status.isFullyCharged ? "Fully Charged" : "Plugged In, Not Charging"
        case .onBattery: state = "On Battery"
        }
        return "Battery \(status.percent)%, \(state)"
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        monitor.refresh()
        let status = demo?.snapshot.status ?? monitor.status
        let limit = demo?.snapshot.limit ?? PowerControls.chargeLimit(maxAge: 0)
        let rightClick = NSEvent.pressedMouseButtons & 2 != 0 || NSApp.currentEvent?.type == .rightMouseDown
        let extras = rightClick || !NSEvent.modifierFlags.isDisjoint(with: [.option, .control])
            ? BatteryMenu.Extras(showPercentage: showPercentage, openAtLogin: LoginItem.isEnabled)
            : nil

        var actions = BatteryMenu.Actions()
        actions.showPower = { [weak self] in self?.showPower() }
        actions.chargeToFull = { [weak self] in self?.chargeToFull() }
        actions.toggleLowPower = { [weak self] in self?.toggleLowPower() }
        actions.openSettings = { PowerControls.openBatterySettings() }
        actions.toggleShowPercentage = { [weak self] in
            guard let self else { return }
            self.showPercentage.toggle()
            self.updateButton(with: self.monitor.status)
        }
        actions.toggleOpenAtLogin = { LoginItem.setEnabled(!LoginItem.isEnabled) }
        actions.about = { [weak self] in self?.afterMenuCloses { self?.showAbout() } }
        actions.quit = { NSApp.terminate(nil) }

        menu.removeAllItems()
        let top = BatteryStatusRows(actions: actions)
        top.show(status, limit: limit)
        statusRows = top
        for row in BatteryMenu.rows(top: top, lowPower: status.lowPowerMode, apps: energy.significantApps(), extras: extras, actions: actions) {
            let item = NSMenuItem()
            item.view = row
            item.isHidden = row.isLeftOut
            menu.addItem(item)
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        powerPanel.close()
        guard hasBattery else { return }
        meter.watch(.menu) { [weak self] snapshot in
            self?.statusRows?.power.value = snapshot.map { PowerWords.change($0.flow.battery) } ?? ""
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        meter.unwatch(.menu)
    }

    /// Opens the menu again where the panel is, or like a click on the icon does.
    private func openMenu(at corner: NSPoint? = nil) {
        // From a timer: this only returns once the menu is closed again, and nothing should wait
        // for that.
        onMain(after: 0) { [weak self] in
            guard let self, let button = self.statusItem.button else { return }
            guard let corner, let menu = self.statusItem.menu else { return button.performClick(nil) }
            button.highlight(true)
            // This puts the menu's first row there, not its edge.
            menu.popUp(positioning: nil, at: NSPoint(x: corner.x, y: corner.y - MenuMetrics.topPadding), in: nil)
            button.highlight(false)
        }
    }

    /// The panel takes the menu's place.
    private func showPower() {
        guard let button = statusItem.button else { return }
        powerPanel.open(at: statusRows?.corner ?? PowerPanel.corner(under: button))
    }

    /// Runs `body` once the menu has finished closing, so an alert or the password prompt never
    /// opens while the menu is still on screen.
    private func afterMenuCloses(_ body: @escaping @MainActor () -> Void) {
        onMain(after: 0.35, body)
    }

    /// Only macOS's own battery menu can charge past the limit, so this explains that and offers
    /// Battery Settings, where the limit can be raised to 100%.
    private func chargeToFull() {
        afterMenuCloses { [weak self] in
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Charge to full"
            alert.informativeText = "Only the built-in battery menu can charge past your limit. To charge to 100% from here, raise Charge Limit in Battery Settings, then set it back later."
            alert.addButton(withTitle: "Open Battery Settings")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn {
                PowerControls.openBatterySettings()
            } else {
                self?.giveKeyboardBack()
            }
        }
    }

    /// Low Power goes through Apple's `pmset` after the standard password prompt, in a separate
    /// process, so Volt itself never waits on it.
    private func toggleLowPower() {
        let turnOn = !ProcessInfo.processInfo.isLowPowerModeEnabled
        let monitor = self.monitor
        afterMenuCloses {
            PowerControls.setLowPowerMode(turnOn) { _ in
                monitor?.refresh(force: true)
            }
        }
    }
}
