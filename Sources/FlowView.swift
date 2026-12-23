import AppKit
import QuartzCore

/// Draws where the power goes. The dots move the way the power does, and faster with more watts.
///
/// The picture itself is only redrawn when the numbers change. The dots are small layers that Core
/// Animation moves on its own, so the panel hardly uses any power to show power.
final class FlowView: MenuRowView {
    private var layout: FlowLayout?
    private var kind = FlowKind.onBattery
    private var percent = 0
    private var streams: [DotStream] = []
    /// False draws the dots standing still, for pictures and with Reduce Motion on.
    var movesDots: Bool {
        didSet {
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { movesDots = false }
            guard movesDots != oldValue else { return }
            needsDisplay = true
            updateDots()
        }
    }

    /// Colors would look washed out with the menu's vibrancy.
    override var allowsVibrancy: Bool { false }

    init(movesDots: Bool) {
        self.movesDots = movesDots && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        super.init(height: FlowLayout.size.height)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ flow: PowerFlow, kind: FlowKind, percent: Int) {
        let latest = FlowLayout(flow: flow, kind: kind)
        guard latest != layout || kind != self.kind || percent != self.percent else { return }
        layout = latest
        self.kind = kind
        self.percent = percent
        needsDisplay = true
        updateDots()
        setAccessibilityLabel(Self.description(of: latest, kind: kind))
    }

    func clear() {
        layout = nil
        needsDisplay = true
        updateDots()
        setAccessibilityLabel(nil)
    }

    private static func description(of layout: FlowLayout, kind: FlowKind) -> String {
        layout.ribbons.map { ribbon in
            let names: [FlowLayout.Part: String] = [.charger: "charger", .battery: "battery", .mac: "Mac"]
            return "\(PowerWords.watts(ribbon.watts)) from the \(names[ribbon.source] ?? "") to the \(names[ribbon.target] ?? "")"
        }.joined(separator: ", ")
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let layout else { return }
        for ribbon in layout.ribbons {
            draw(ribbon)
            if !movesDots && !ribbon.isIdle { drawDots(on: ribbon, size: FlowLayout.dotSize(ribbonWidth: ribbon.width), spacing: FlowLayout.dotSpacing, color: Self.dotColor) }
        }
        for node in layout.nodes { draw(node) }
    }

    private func draw(_ ribbon: FlowLayout.Ribbon) {
        if ribbon.isIdle {
            drawDots(on: ribbon, size: 2.4, spacing: 7, color: .tertiaryLabelColor)
            return
        }
        let bend = (ribbon.start.x + ribbon.end.x) / 2
        let half = ribbon.width / 2
        let path = NSBezierPath()
        path.move(to: NSPoint(x: ribbon.start.x, y: ribbon.start.y - half))
        path.curve(to: NSPoint(x: ribbon.end.x, y: ribbon.end.y - half),
                   controlPoint1: NSPoint(x: bend, y: ribbon.start.y - half), controlPoint2: NSPoint(x: bend, y: ribbon.end.y - half))
        path.line(to: NSPoint(x: ribbon.end.x, y: ribbon.end.y + half))
        path.curve(to: NSPoint(x: ribbon.start.x, y: ribbon.start.y + half),
                   controlPoint1: NSPoint(x: bend, y: ribbon.end.y + half), controlPoint2: NSPoint(x: bend, y: ribbon.start.y + half))
        path.close()
        let start = ribbon.source == .battery && kind == .draining ? NSColor.systemOrange.withAlphaComponent(0.6) : Self.plainRibbon
        let end = ribbon.target == .battery ? NSColor.systemGreen.withAlphaComponent(0.55) : NSColor.systemBlue.withAlphaComponent(0.6)
        // In sRGB by name, so a gray start can't turn the whole gradient gray.
        let colors = [start, end].compactMap { $0.usingColorSpace(.sRGB) }
        guard colors.count == 2 else { return }
        NSGradient(colors: colors, atLocations: [0, 1], colorSpace: .sRGB)?.draw(in: path, angle: 0)
    }

    private func drawDots(on ribbon: FlowLayout.Ribbon, size: CGFloat, spacing: CGFloat, color: NSColor) {
        color.setFill()
        for point in FlowLayout.dots(on: ribbon, spacing: spacing) {
            NSBezierPath(ovalIn: NSRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size)).fill()
        }
    }

    private func draw(_ node: FlowLayout.Node) {
        let tile = NSRect(x: node.center.x - FlowLayout.tile / 2, y: node.center.y - FlowLayout.tile / 2,
                          width: FlowLayout.tile, height: FlowLayout.tile)
        let color = tileColor(of: node.part)
        (color ?? Self.plainTile).setFill()
        NSBezierPath(roundedRect: tile, xRadius: FlowLayout.tileRadius, yRadius: FlowLayout.tileRadius).fill()

        let ink: NSColor = color == nil ? .labelColor : .white
        switch node.part {
        case .charger: drawSymbol("powerplug.fill", size: 15, in: tile, color: ink)
        case .mac: drawSymbol("laptopcomputer", size: 15, in: tile, color: ink)
        case .battery: drawBattery(in: tile, color: node.watts > 0 ? ink : .secondaryLabelColor)
        }

        let onLeft = node.side == .left
        let x = onLeft ? tile.minX - FlowLayout.labelGap : tile.maxX + FlowLayout.labelGap
        drawText(PowerWords.watts(node.watts), font: Self.numberFont, color: .labelColor, x: x, centerY: node.center.y - 7, rightAligned: onLeft)
        drawText(Self.name(of: node.part), font: Self.nameFont, color: .secondaryLabelColor, x: x, centerY: node.center.y + 9, rightAligned: onLeft)
    }

    /// nil for a plain gray tile.
    private func tileColor(of part: FlowLayout.Part) -> NSColor? {
        switch (part, kind) {
        case (.mac, _): return .systemBlue
        case (.battery, .charging): return .systemGreen
        case (.battery, .draining): return .systemOrange
        default: return nil
        }
    }

    private func drawSymbol(_ name: String, size: CGFloat, in tile: NSRect, color: NSColor) {
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
                .applying(NSImage.SymbolConfiguration(paletteColors: [color]))) else { return }
        let drawn = symbol.size
        symbol.draw(in: NSRect(x: tile.midX - drawn.width / 2, y: tile.midY - drawn.height / 2, width: drawn.width, height: drawn.height),
                    from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    /// Volt's own menu bar battery, at its real level.
    private func drawBattery(in tile: NSRect, color: NSColor) {
        let style = BatteryIconStyle(glyph: kind == .charging ? .bolt : .none, level: CGFloat(percent) / 100, fill: nil)
        let icon = NSImage(size: BatteryIcon.size, flipped: false) { _ in
            BatteryIcon.draw(style, ink: color, at: .zero)
            return true
        }
        icon.cacheMode = .never
        let scale: CGFloat = 0.9
        let size = NSSize(width: BatteryIcon.size.width * scale, height: BatteryIcon.size.height * scale)
        // The cap sticks out on the right, so the body is centered instead of the whole icon.
        icon.draw(in: NSRect(x: tile.midX - size.width / 2 + 1, y: tile.midY - size.height / 2, width: size.width, height: size.height),
                  from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private static func name(of part: FlowLayout.Part) -> String {
        switch part {
        case .charger: return "Charger"
        case .battery: return "Battery"
        case .mac: return "This Mac"
        }
    }

    private static let numberFont = NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
    private static let nameFont = NSFont.systemFont(ofSize: 11)
    private static let plainTile = MenuMetrics.overlay(dark: 0.13, light: 0.08)
    private static let plainRibbon = MenuMetrics.overlay(dark: 0.22, light: 0.16)
    private static let dotColor = MenuMetrics.overlay(dark: 0.85, light: 0.55)

    // MARK: - Moving dots

    private func updateDots() {
        guard movesDots, window != nil else { return removeDots() }
        wantsLayer = true
        guard let layer else { return }
        let ribbons = layout?.ribbons.filter { !$0.isIdle } ?? []
        // Small changes in width keep the dots going. New routes start over.
        if ribbons.count != streams.count || zip(ribbons, streams).contains(where: { !$1.fits($0) }) {
            removeDots()
            streams = ribbons.map { DotStream(ribbon: $0) }
            for stream in streams { layer.addSublayer(stream) }
        }
        for (ribbon, stream) in zip(ribbons, streams) { stream.flow(watts: ribbon.watts) }
        colorDots()
    }

    private func removeDots() {
        for stream in streams { stream.removeFromSuperlayer() }
        streams = []
    }

    private func colorDots() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let color = Self.dotColor.cgColor
            for stream in self.streams { stream.paint(color) }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateDots()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        colorDots()
    }
}

/// The dots on one ribbon.
private final class DotStream: CALayer {
    private let ribbon: FlowLayout.Ribbon
    private var dots: [CALayer] = []
    /// The speed the animations are made for, in points per second. `speed` scales it.
    private static let basePace = 30.0

    init(ribbon: FlowLayout.Ribbon) {
        self.ribbon = ribbon
        super.init()
        let length = FlowLayout.length(of: ribbon)
        let count = max(1, Int((length / FlowLayout.dotSpacing).rounded()))
        let size = FlowLayout.dotSize(ribbonWidth: ribbon.width)
        let path = CGMutablePath()
        let bend = (ribbon.start.x + ribbon.end.x) / 2
        path.move(to: ribbon.start)
        path.addCurve(to: ribbon.end, control1: CGPoint(x: bend, y: ribbon.start.y), control2: CGPoint(x: bend, y: ribbon.end.y))
        let duration = Double(length) / Self.basePace

        for index in 0..<count {
            let dot = CALayer()
            dot.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            dot.cornerRadius = size / 2
            dot.opacity = 0
            let move = CAKeyframeAnimation(keyPath: "position")
            move.path = path
            move.calculationMode = .paced
            // Dots appear at one tile and disappear at the other without popping.
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 1, 1, 0]
            fade.keyTimes = [0, 0.1, 0.9, 1]
            let group = CAAnimationGroup()
            group.animations = [move, fade]
            group.duration = duration
            group.repeatCount = .infinity
            group.isRemovedOnCompletion = false
            group.timeOffset = duration * Double(index) / Double(count)
            // Half the usual frames is plenty for something this small and slow.
            group.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            dot.add(group, forKey: "flow")
            addSublayer(dot)
            dots.append(dot)
        }
    }

    /// Core Animation makes copies of layers with this.
    override init(layer: Any) {
        ribbon = (layer as? DotStream)?.ribbon ?? FlowLayout.Ribbon(source: .charger, target: .mac, watts: 0, start: .zero, end: .zero, width: 0)
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// True while the dots still run down the middle of `other`, or close enough.
    func fits(_ other: FlowLayout.Ribbon) -> Bool {
        ribbon.source == other.source && ribbon.target == other.target
            && abs(ribbon.start.y - other.start.y) < 1.5 && abs(ribbon.end.y - other.end.y) < 1.5
    }

    /// Changes the pace without making the dots jump.
    func flow(watts: Double) {
        let pace = Float(FlowLayout.dotSpeed(watts: watts) / Self.basePace)
        guard abs(pace - speed) > 0.05 * speed else { return }
        let now = CACurrentMediaTime()
        timeOffset = convertTime(now, from: nil)
        beginTime = now
        speed = pace
    }

    func paint(_ color: CGColor) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for dot in dots { dot.backgroundColor = color }
        CATransaction.commit()
    }
}
