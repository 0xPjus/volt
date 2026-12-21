import AppKit

/// Builds the battery menu's rows. A plain click shows the ones people know from macOS; a
/// right-click or Option-click adds Volt's own options at the bottom.
@MainActor
enum BatteryMenu {
    struct Actions {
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

    static func rows(status: PowerStatus, limit: Int, apps: [NSRunningApplication], extras: Extras?, actions: Actions) -> [NSView] {
        var rows: [NSView] = []
        rows.append(HeaderRow(title: "Battery", value: status.hasBattery ? "\(status.percent)%" : ""))
        for line in infoLines(for: status, limit: limit) {
            rows.append(InfoRow(line))
        }
        if showsChargeToFull(status: status, limit: limit) {
            rows.append(SeparatorRow())
            rows.append(ActionRow("Charge to Full…", action: actions.chargeToFull))
        }
        rows.append(SeparatorRow())
        rows.append(SectionHeaderRow("Energy Mode"))
        rows.append(ToggleRow("Low Power", symbolName: "battery.25percent", isOn: status.lowPowerMode, action: actions.toggleLowPower))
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
            if limit < 100 && status.percent < limit {
                lines.append("Charging to \(limit)% Limit")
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

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var monitor: PowerMonitor!
    private var energy: EnergyMonitor!
    private let showPercentageKey = "showPercentage"

    private var showPercentage: Bool {
        get { UserDefaults.standard.bool(forKey: showPercentageKey) }
        set { UserDefaults.standard.set(newValue, forKey: showPercentageKey) }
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

        monitor = PowerMonitor()
        monitor.onChange = { [weak self] status in
            self?.updateButton(with: status)
        }
        monitor.start()

        welcomeOnFirstLaunch()
    }

    // MARK: - First launch

    /// Volt has no window and no Dock icon, so the first launch says where it went.
    private func welcomeOnFirstLaunch() {
        let key = "didWelcome"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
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
        let status = monitor.status
        let limit = PowerControls.chargeLimit(maxAge: 0)
        let rightClick = NSEvent.pressedMouseButtons & 2 != 0 || NSApp.currentEvent?.type == .rightMouseDown
        let extras = rightClick || !NSEvent.modifierFlags.isDisjoint(with: [.option, .control])
            ? BatteryMenu.Extras(showPercentage: showPercentage, openAtLogin: LoginItem.isEnabled)
            : nil

        var actions = BatteryMenu.Actions()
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
        let rows = BatteryMenu.rows(status: status, limit: limit, apps: energy.significantApps(), extras: extras, actions: actions)
        for row in rows {
            let item = NSMenuItem()
            item.view = row
            menu.addItem(item)
        }
    }

    /// Runs `body` once the menu has finished closing, so an alert or the password prompt never
    /// opens while the menu is still on screen.
    private func afterMenuCloses(_ body: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            body()
        }
    }

    /// Only macOS's own battery menu can charge past the limit, so this explains that and offers
    /// Battery Settings, where the limit can be raised to 100%.
    private func chargeToFull() {
        afterMenuCloses {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Charge to full"
            alert.informativeText = "Only the built-in battery menu can charge past your limit. To charge to 100% from here, raise Charge Limit in Battery Settings, then set it back later."
            alert.addButton(withTitle: "Open Battery Settings")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn {
                PowerControls.openBatterySettings()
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
