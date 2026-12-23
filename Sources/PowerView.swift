import AppKit

/// Everything the power panel shows, stacked like Volt's menu: what's going on, the picture of
/// where the power goes, the battery's details, and the apps that use the most.
final class PowerView: NSView {
    enum Place { case panel, window }

    struct Actions {
        var goBack: (@MainActor () -> Void)?
        var openWindow: (@MainActor () -> Void)?
        var toggleOnTop: (@MainActor () -> Void)?
        var openSettings: (@MainActor () -> Void)?
    }

    static let appCount = 5

    private let titleRow: PowerTitleRow
    private let detailRow = InfoRow("")
    private let flowView: FlowView
    private let level = DetailRow("Battery Level")
    private let capacity = DetailRow("Maximum Capacity")
    private let cycles = DetailRow("Cycle Count")
    private let adapter = DetailRow("Power Adapter")
    private let appsTitle = SectionHeaderRow("Top Apps by Power")
    private let appRows: [AppPowerRow]
    private var onTopRow: ActionRow?

    override var isFlipped: Bool { true }

    /// - Parameter movesDots: false for pictures.
    init(place: Place, movesDots: Bool = true, actions: Actions) {
        titleRow = PowerTitleRow(goBack: place == .panel ? actions.goBack : nil)
        detailRow.textX = titleRow.textX
        flowView = FlowView(movesDots: movesDots)
        appRows = (0..<Self.appCount).map { _ in AppPowerRow() }
        super.init(frame: NSRect(x: 0, y: 0, width: MenuMetrics.width, height: 0))

        var rows: [NSView] = [titleRow, detailRow, flowView, SeparatorRow(), level, capacity, cycles, adapter, SeparatorRow(), appsTitle]
        rows += appRows as [NSView]
        rows.append(SeparatorRow())
        switch place {
        case .panel:
            rows.append(ActionRow("Open in Window", action: actions.openWindow))
        case .window:
            let row = ActionRow("Keep on Top", checked: false, action: actions.toggleOnTop)
            onTopRow = row
            rows.append(row)
        }
        rows.append(ActionRow("Battery Settings…", action: actions.openSettings))

        var y: CGFloat = 6
        for row in rows {
            row.frame.origin = NSPoint(x: 0, y: y)
            addSubview(row)
            y += row.frame.height
        }
        setFrameSize(NSSize(width: MenuMetrics.width, height: ceil(y + 6)))

        appsTitle.note = "processor only"
        let explanation = "macOS only counts the processor for each app, not its share of the graphics, the screen or Wi-Fi. "
            + "It also keeps the parts of macOS that run for everyone to itself, like the one that draws the screen."
        appsTitle.toolTip = explanation
        for row in appRows { row.toolTip = explanation }
        showNothing()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Until the first reading is in, which takes a moment.
    func showNothing() {
        titleRow.show(title: "Power Flow", value: "", color: .secondaryLabelColor)
        detailRow.text = "Measuring…"
        flowView.clear()
        showApps(nil)
    }

    /// - Parameter snapshot: nil when the sensors don't answer.
    func show(_ snapshot: PowerSnapshot?) {
        guard let snapshot else {
            titleRow.show(title: "Power Flow", value: "", color: .secondaryLabelColor)
            detailRow.text = "This Mac doesn't say how much power it uses"
            flowView.clear()
            return
        }
        let flow = snapshot.flow
        titleRow.show(title: PowerWords.title(snapshot.kind), value: PowerWords.change(flow.battery), color: Self.color(of: snapshot.kind))
        detailRow.text = snapshot.detail
        flowView.show(flow, kind: snapshot.kind, percent: snapshot.status.percent)

        level.value = "\(snapshot.status.percent)%"
        capacity.value = snapshot.maximumCapacity.map { "\($0)%" } ?? "…"
        cycles.value = snapshot.cycleCount.map { "\($0)" } ?? "…"
        if snapshot.status.state == .onBattery {
            adapter.value = "Not connected"
        } else {
            adapter.value = snapshot.status.adapterWatts.map { "\($0) W" } ?? "Connected"
        }
        showApps(snapshot.apps)
    }

    /// Moving dots keep the screen busy, which costs a little power.
    var movesDots: Bool {
        get { flowView.movesDots }
        set { flowView.movesDots = newValue }
    }

    func showOnTop(_ onTop: Bool) {
        onTopRow?.isChecked = onTop
        onTopRow?.needsDisplay = true
    }

    private func showApps(_ apps: [EnergyMonitor.Use]?) {
        let biggest = apps?.first?.amount ?? 0
        if let first = apps?.first {
            appsTitle.text = first.unit == .watts ? "Top Apps by Power" : "Top Apps by Processor Use"
            appsTitle.note = first.unit == .watts ? "processor only" : ""
        }
        for (index, row) in appRows.enumerated() {
            let use = apps.flatMap { index < $0.count ? $0[index] : nil }
            row.show(use, biggest: biggest, placeholder: index == 0 ? "Measuring…" : "")
        }
    }

    static func color(of kind: FlowKind) -> NSColor {
        switch kind {
        case .charging: return .systemGreen
        case .draining: return .systemOrange
        case .resting, .onBattery: return .secondaryLabelColor
        }
    }
}
