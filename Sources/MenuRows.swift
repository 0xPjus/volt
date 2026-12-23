import AppKit

/// Metrics of the macOS 26/27 battery menu, measured from the real one.
enum MenuMetrics {
    static let width: CGFloat = 308
    /// Where text starts on the left and ends on the right (its ink then sits ~15.5 pt from
    /// the left edge and 15 pt from the right, like the native menu).
    static let inset: CGFloat = 14.5
    /// Left and right inset of the separators.
    static let separatorInset: CGFloat = 14
    /// Left and right inset of the hover highlight.
    static let highlightInset: CGFloat = 7
    static let headerHeight: CGFloat = 32
    static let infoLineHeight: CGFloat = 18
    static let rowHeight: CGFloat = 22
    static let toggleRowHeight: CGFloat = 32
    static let separatorHeight: CGFloat = 11
    static let toggleDiameter: CGFloat = 26
    static let toggleCenterX: CGFloat = 27
    static let toggleTextX: CGFloat = 48
    static let appIconSize: CGFloat = 16
    /// Space above the menu's first row.
    static let topPadding: CGFloat = 5

    static let titleFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
    static let itemFont = NSFont.systemFont(ofSize: 13)
    static let noteFont = NSFont.systemFont(ofSize: 11)
    /// Digits that all have the same width, so changing numbers don't wobble.
    static let numberFont = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
    static let infoFont = NSFont.systemFont(ofSize: 12)
    static let sectionFont = NSFont.systemFont(ofSize: 12, weight: .semibold)

    /// White in dark mode, black in light mode, at `alpha`.
    static func overlay(_ alpha: CGFloat) -> NSColor {
        overlay(dark: alpha, light: alpha)
    }

    /// White at `dark` in dark mode, black at `light` in light mode.
    static func overlay(dark: CGFloat, light: CGFloat) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(white: 1, alpha: dark)
                : NSColor(white: 0, alpha: light)
        }
    }
}

/// Base for the menu's rows: a flipped view as wide as the menu.
class MenuRowView: NSView {
    override var isFlipped: Bool { true }
    override var allowsVibrancy: Bool { true }

    /// Not in the menu for now. Changing this also works while the menu is open.
    var isLeftOut = false {
        didSet { enclosingMenuItem?.isHidden = isLeftOut }
    }

    init(height: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: MenuMetrics.width, height: height))
        autoresizingMask = [.width]
    }

    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    /// Draws one line of text with its capital letters centered on `centerY`.
    func drawText(_ text: String, font: NSFont, color: NSColor, x: CGFloat, centerY: CGFloat, rightAligned: Bool = false) {
        let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        let width = attributed.size().width
        let baseline = centerY + font.capHeight / 2
        let point = NSPoint(x: rightAligned ? x - width : x, y: baseline - font.ascender)
        attributed.draw(at: point)
    }
}

/// "Battery            85%"
final class HeaderRow: MenuRowView {
    private let title: String
    var value = "" {
        didSet { if value != oldValue { needsDisplay = true } }
    }

    init(_ title: String) {
        self.title = title
        super.init(height: MenuMetrics.headerHeight)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        let centerY: CGFloat = 16
        drawText(title, font: MenuMetrics.titleFont, color: .labelColor, x: MenuMetrics.inset, centerY: centerY)
        drawText(value, font: MenuMetrics.itemFont, color: .secondaryLabelColor,
                 x: bounds.width - MenuMetrics.inset, centerY: centerY, rightAligned: true)
    }
}

/// A gray line of information, like "Power Source: Power Adapter".
final class InfoRow: MenuRowView {
    var text: String {
        didSet { if text != oldValue { needsDisplay = true } }
    }
    var textX = MenuMetrics.inset

    init(_ text: String, height: CGFloat = MenuMetrics.infoLineHeight) {
        self.text = text
        super.init(height: height)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        drawText(text, font: MenuMetrics.infoFont, color: .secondaryLabelColor, x: textX, centerY: bounds.midY)
    }
}

/// A section title, like "Energy Mode", and optionally a note on the right.
final class SectionHeaderRow: MenuRowView {
    var text: String {
        didSet { if text != oldValue { needsDisplay = true } }
    }
    var note = "" {
        didSet { if note != oldValue { needsDisplay = true } }
    }

    init(_ text: String) {
        self.text = text
        super.init(height: MenuMetrics.rowHeight)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        drawText(text, font: MenuMetrics.sectionFont, color: .secondaryLabelColor, x: MenuMetrics.inset, centerY: bounds.midY)
        if !note.isEmpty {
            drawText(note, font: MenuMetrics.noteFont, color: .tertiaryLabelColor, x: bounds.width - MenuMetrics.inset, centerY: bounds.midY, rightAligned: true)
        }
    }
}

final class SeparatorRow: MenuRowView {
    init() {
        super.init(height: MenuMetrics.separatorHeight)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        NSRect(x: MenuMetrics.separatorInset, y: 5, width: bounds.width - 2 * MenuMetrics.separatorInset, height: 1).fill()
    }
}

/// A clickable row with a capsule highlight on hover, like "Charge to Full Now".
class ActionRow: MenuRowView {
    let title: String
    var isChecked: Bool?
    var action: (@MainActor () -> Void)?
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    init(_ title: String, height: CGFloat = MenuMetrics.rowHeight, checked: Bool? = nil, action: (@MainActor () -> Void)?) {
        self.title = title
        self.isChecked = checked
        self.action = action
        super.init(height: height)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    var isHighlighted: Bool {
        isHovered || (enclosingMenuItem?.isHighlighted ?? false)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    /// In a window that moves when you drag its background, a click on a row stays a click.
    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseUp(with event: NSEvent) {
        // Outside a menu, letting go somewhere else takes the click back, like with any button.
        if enclosingMenuItem == nil, !bounds.contains(convert(event.locationInWindow, from: nil)) { return }
        let menu = enclosingMenuItem?.menu
        menu?.cancelTracking()
        isHovered = false
        if let action {
            // Let the menu close first, like a native item.
            Task { @MainActor in action() }
        }
    }

    func drawHighlight() {
        guard isHighlighted else { return }
        let rect = NSRect(x: MenuMetrics.highlightInset, y: 0,
                          width: bounds.width - 2 * MenuMetrics.highlightInset, height: bounds.height)
        MenuMetrics.overlay(0.12).setFill()
        NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        drawHighlight()
        drawText(title, font: MenuMetrics.itemFont, color: .labelColor, x: MenuMetrics.inset, centerY: bounds.midY)
        if isChecked == true, let check = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.labelColor]))) {
            let size = check.size
            check.draw(in: NSRect(x: bounds.width - MenuMetrics.inset - size.width, y: (bounds.height - size.height) / 2,
                                  width: size.width, height: size.height))
        }
    }
}

/// "Power Flow     +18.4 W >": opens the power panel, and already says how much the battery gains
/// or loses.
final class PowerFlowRow: ActionRow {
    /// Empty until the first measurement is in, a moment after the menu opens.
    var value = "" {
        didSet { if value != oldValue { needsDisplay = true } }
    }
    /// Called while the menu is still there.
    var onClick: (@MainActor () -> Void)?

    init(action: (@MainActor () -> Void)?) {
        super.init("Power Flow", action: action)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func mouseUp(with event: NSEvent) {
        onClick?()
        super.mouseUp(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        var x = bounds.width - MenuMetrics.inset
        if let arrow = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.secondaryLabelColor]))) {
            let size = arrow.size
            arrow.draw(in: NSRect(x: x - size.width, y: (bounds.height - size.height) / 2, width: size.width, height: size.height))
            x -= size.width + 6
        }
        drawText(value, font: MenuMetrics.numberFont, color: .secondaryLabelColor, x: x, centerY: bounds.midY, rightAligned: true)
    }
}

/// "( battery ) Low Power": a round toggle like the native Energy Mode control.
final class ToggleRow: ActionRow {
    private let symbolName: String
    var isOn: Bool

    init(_ title: String, symbolName: String, isOn: Bool, action: (@MainActor () -> Void)?) {
        self.symbolName = symbolName
        self.isOn = isOn
        super.init(title, height: MenuMetrics.toggleRowHeight, action: action)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        drawHighlight()
        let diameter = MenuMetrics.toggleDiameter
        let center = NSPoint(x: MenuMetrics.toggleCenterX, y: bounds.midY)
        let circle = NSRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
        (isOn ? NSColor.controlAccentColor : MenuMetrics.overlay(0.09)).setFill()
        NSBezierPath(ovalIn: circle).fill()

        let glyphColor: NSColor = isOn ? .white : .secondaryLabelColor
        if let glyph = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(hierarchicalColor: glyphColor))) {
            let size = glyph.size
            glyph.draw(in: NSRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height))
        }
        drawText(title, font: MenuMetrics.itemFont, color: .labelColor, x: MenuMetrics.toggleTextX, centerY: center.y)
    }
}

/// An app in the "Using Significant Energy" list: its icon and name.
final class AppRow: MenuRowView {
    private let name: String
    private let icon: NSImage?

    init(name: String, icon: NSImage?) {
        self.name = name
        self.icon = icon
        super.init(height: MenuMetrics.rowHeight)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        let size = MenuMetrics.appIconSize
        icon?.draw(in: NSRect(x: MenuMetrics.inset, y: (bounds.height - size) / 2, width: size, height: size))
        drawText(name, font: MenuMetrics.itemFont, color: .labelColor,
                 x: MenuMetrics.inset + size + 7, centerY: bounds.midY)
    }
}
