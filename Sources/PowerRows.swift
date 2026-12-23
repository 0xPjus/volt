import AppKit

/// "‹ Charging       +18.4 W": the panel's first line, which goes back to the menu. In a window there's
/// nothing to go back to, so there it's only a title.
final class PowerTitleRow: ActionRow {
    private var text = ""
    private var value = ""
    private var color = NSColor.secondaryLabelColor

    override var allowsVibrancy: Bool { false }

    init(goBack: (@MainActor () -> Void)?) {
        super.init("Back", height: 30, action: goBack)
        if goBack != nil { toolTip = "Back to the menu" }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Without an arrow, the window can be dragged here.
    override var mouseDownCanMoveWindow: Bool { action == nil }

    /// Where the title starts, and the line below it.
    var textX: CGFloat { action == nil ? MenuMetrics.inset : MenuMetrics.inset + 16 }

    func show(title: String, value: String, color: NSColor) {
        guard title != text || value != self.value || color != self.color else { return }
        text = title
        self.value = value
        self.color = color
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let centerY: CGFloat = 15
        if action != nil {
            drawHighlight()
            if let arrow = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
                    .applying(NSImage.SymbolConfiguration(paletteColors: [.labelColor]))) {
                let size = arrow.size
                arrow.draw(in: NSRect(x: MenuMetrics.inset, y: centerY - size.height / 2, width: size.width, height: size.height),
                           from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        }
        drawText(text, font: MenuMetrics.titleFont, color: .labelColor, x: textX, centerY: centerY)
        drawText(value, font: Self.valueFont, color: color, x: bounds.width - MenuMetrics.inset, centerY: centerY, rightAligned: true)
    }

    private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
}

/// "Cycle Count      12"
final class DetailRow: MenuRowView {
    private let name: String
    var value = "" {
        didSet { if value != oldValue { needsDisplay = true } }
    }

    init(_ name: String) {
        self.name = name
        super.init(height: 20)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        drawText(name, font: MenuMetrics.infoFont, color: .secondaryLabelColor, x: MenuMetrics.inset, centerY: bounds.midY)
        drawText(value, font: Self.valueFont, color: .labelColor, x: bounds.width - MenuMetrics.inset, centerY: bounds.midY, rightAligned: true)
    }

    private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
}

/// An app and what it uses: icon, name, a bar compared with the biggest one, and the number.
final class AppPowerRow: MenuRowView {
    private var use: EnergyMonitor.Use?
    private var share: CGFloat = 0
    /// Shown while there's no app to list.
    private var placeholder = ""

    /// Keeps app icons and the bar in their real colors.
    override var allowsVibrancy: Bool { false }

    init() {
        super.init(height: MenuMetrics.rowHeight)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// - Parameter biggest: what the first app in the list uses, which gets a full bar.
    func show(_ use: EnergyMonitor.Use?, biggest: Double, placeholder: String = "") {
        let share = use.map { biggest > 0 ? CGFloat(min(1, $0.amount / biggest)) : 0 } ?? 0
        guard use != self.use || share != self.share || placeholder != self.placeholder else { return }
        self.use = use
        self.share = share
        self.placeholder = placeholder
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let use else {
            drawText(placeholder, font: MenuMetrics.infoFont, color: .tertiaryLabelColor, x: MenuMetrics.inset, centerY: bounds.midY)
            return
        }
        let size = MenuMetrics.appIconSize
        if let icon = use.face.icon ?? Self.symbol(use.owner == AppEnergy.system ? "gearshape.fill" : "terminal.fill"), icon.size.width > 0, icon.size.height > 0 {
            // Symbols aren't square like app icons are.
            let scale = min(size / icon.size.width, size / icon.size.height)
            let drawn = NSSize(width: icon.size.width * scale, height: icon.size.height * scale)
            icon.draw(in: NSRect(x: MenuMetrics.inset + (size - drawn.width) / 2, y: (bounds.height - drawn.height) / 2,
                                 width: drawn.width, height: drawn.height),
                      from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }

        let right = bounds.width - MenuMetrics.inset
        let bar = NSRect(x: right - Self.numberWidth - Self.barWidth, y: bounds.midY - 2, width: Self.barWidth, height: 4)
        let nameX = MenuMetrics.inset + size + 7
        drawName(use.face.name, in: NSRect(x: nameX, y: 0, width: bar.minX - 10 - nameX, height: bounds.height))

        MenuMetrics.overlay(dark: 0.12, light: 0.08).setFill()
        NSBezierPath(roundedRect: bar, xRadius: 2, yRadius: 2).fill()
        NSColor.systemBlue.setFill()
        let filled = NSRect(x: bar.minX, y: bar.minY, width: max(bar.height, bar.width * share), height: bar.height)
        NSBezierPath(roundedRect: filled, xRadius: 2, yRadius: 2).fill()

        let number = use.unit == .watts ? PowerWords.smallWatts(use.amount) : "\(Int((use.amount * 100).rounded()))%"
        drawText(number, font: Self.numberFont, color: .secondaryLabelColor, x: right, centerY: bounds.midY, rightAligned: true)
    }

    /// Long names end in "…" instead of running into the bar.
    private func drawName(_ name: String, in space: NSRect) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let font = MenuMetrics.itemFont
        let text = NSAttributedString(string: name, attributes: [.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: style])
        let height = ceil(font.ascender - font.descender)
        let baseline = space.midY + font.capHeight / 2
        text.draw(with: NSRect(x: space.minX, y: baseline - font.ascender, width: space.width, height: height),
                  options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    private static func symbol(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.secondaryLabelColor])))
    }

    private static let barWidth: CGFloat = 60
    private static let numberWidth: CGFloat = 60
    private static let numberFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
}
