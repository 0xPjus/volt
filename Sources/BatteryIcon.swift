import AppKit

enum BatteryGlyph: String {
    case none, bolt, plug
}

struct BatteryIconStyle {
    var glyph: BatteryGlyph
    /// Charge level, 0...1.
    var level: CGFloat
    /// Color of the charge level. nil: same ink as the rest (a template image).
    var fill: NSColor?
}

/// The menu bar battery, drawn to sit next to macOS's own icons: the same canvas and layout,
/// with the bolt, plug, halo and cap that macOS itself has on disk. They are read from the
/// system while Volt runs; none of them are part of Volt.
enum BatteryIcon {
    // Geometry in points, origin at the bottom left. Body and cap as in BatteryUIKit; the
    // glyph at the size and place Control Center draws it (Apple's 11 x 14 pt asset scaled
    // by 12.5/11), fitted to the real menu bar icon. The canvas is 16 pt tall so the glyph
    // never gets clipped.
    static let size = NSSize(width: 26, height: 16)
    static let body = NSRect(x: 0, y: 2, width: 23, height: 12)
    static let bodyRadius: CGFloat = 4
    static let capRect = NSRect(x: 24, y: 2, width: 2, height: 12)
    static let glyphRect = NSRect(x: 5.5, y: -0.034, width: 12.5, height: 14 * 12.5 / 11)
    /// Opacities relative to the charge level, measured from the menu bar's own icon.
    static let emptyAlpha: CGFloat = 0.475
    static let capAlpha: CGFloat = 1.0
    static let glyphAlpha: CGFloat = 0.95

    // The system's vector artwork. nil on versions of macOS that don't have it; then Volt
    // draws its own (see the fallback below).
    private static let assets = Bundle(path: "/System/Library/PrivateFrameworks/BatteryUIKit.framework")
    private static let capImage = assets?.image(forResource: "battery-cap")
    private static let boltImage = assets?.image(forResource: "battery-bolt")
    private static let boltMask = assets?.image(forResource: "battery-bolt-mask")
    private static let plugImage = assets?.image(forResource: "battery-plug")
    private static let plugMask = assets?.image(forResource: "battery-plug-mask")

    /// Draws Volt's own shapes even when the system's are there, to check them.
    static var prefersOwnShapes = false

    static var usesAppleArtwork: Bool {
        !prefersOwnShapes && capImage != nil && boltImage != nil && boltMask != nil && plugImage != nil && plugMask != nil
    }

    static func makeStyle(for status: PowerStatus) -> BatteryIconStyle {
        let level = status.hasBattery ? CGFloat(status.percent) / 100 : 0
        let glyph: BatteryGlyph
        switch status.state {
        case .charging: glyph = .bolt
        case .pluggedIn: glyph = .plug
        case .onBattery: glyph = .none
        }
        var fill: NSColor?
        if status.lowPowerMode {
            fill = .systemYellow
        } else if status.state == .onBattery && status.percent <= 20 {
            fill = .systemRed
        }
        return BatteryIconStyle(glyph: glyph, level: level, fill: fill)
    }

    static func image(for status: PowerStatus) -> NSImage {
        let iconStyle = makeStyle(for: status)
        let isTemplate = iconStyle.fill == nil
        let image = NSImage(size: size, flipped: false) { _ in
            // A template image only uses alpha: macOS tints it to match the menu bar.
            // A colored one draws the rest in the menu bar's text color instead.
            BatteryIcon.draw(iconStyle, ink: isTemplate ? .black : .labelColor, at: .zero)
            return true
        }
        image.isTemplate = isTemplate
        image.cacheMode = .never
        image.accessibilityDescription = "Battery"
        return image
    }

    /// Draws the icon with its bottom-left corner at `origin`.
    static func draw(_ style: BatteryIconStyle, ink: NSColor, at origin: NSPoint) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.translateBy(x: origin.x, y: origin.y)
        // The halo around the glyph is cut out of the icon. Inside a transparency layer the
        // cut only affects the icon, never what's behind it.
        context.beginTransparencyLayer(auxiliaryInfo: nil)

        let bodyPath = NSBezierPath(roundedRect: body, xRadius: bodyRadius, yRadius: bodyRadius)
        context.saveGState()
        context.setAlpha(emptyAlpha)
        ink.setFill()
        bodyPath.fill()
        context.restoreGState()

        if style.level > 0 {
            NSGraphicsContext.saveGraphicsState()
            bodyPath.addClip()
            (style.fill ?? ink).setFill()
            let width = max(2, (body.width * min(style.level, 1)).rounded())
            NSBezierPath(rect: NSRect(x: body.minX, y: body.minY, width: width, height: body.height)).fill()
            NSGraphicsContext.restoreGraphicsState()
        }

        if usesAppleArtwork, let capImage {
            drawTinted(capImage, in: capRect, color: ink, alpha: capAlpha, context: context)
            if let art = artwork(for: style.glyph) {
                art.mask.draw(in: glyphRect, from: .zero, operation: .destinationOut, fraction: 1, respectFlipped: true, hints: nil)
                drawTinted(art.glyph, in: glyphRect, color: ink, alpha: glyphAlpha, context: context)
            }
        } else {
            drawFallback(style, ink: ink)
        }

        context.endTransparencyLayer()
        context.restoreGState()
    }

    private static func artwork(for glyph: BatteryGlyph) -> (glyph: NSImage, mask: NSImage)? {
        switch glyph {
        case .none:
            return nil
        case .bolt:
            guard let boltImage, let boltMask else { return nil }
            return (boltImage, boltMask)
        case .plug:
            guard let plugImage, let plugMask else { return nil }
            return (plugImage, plugMask)
        }
    }

    /// Draws a template asset in `color` at `alpha`.
    private static func drawTinted(_ image: NSImage, in rect: NSRect, color: NSColor, alpha: CGFloat, context: CGContext) {
        context.saveGState()
        context.setAlpha(alpha)
        context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        color.setFill()
        rect.fill(using: .sourceIn)
        context.endTransparencyLayer()
        context.restoreGState()
    }

    // MARK: - Volt's own shapes, for versions of macOS without that artwork

    private static func drawFallback(_ style: BatteryIconStyle, ink: NSColor) {
        ink.withAlphaComponent(0.55).setFill()
        let nub = NSRect(x: 24, y: 6, width: 1.5, height: 4)
        let nubPath = NSBezierPath()
        nubPath.move(to: NSPoint(x: nub.minX, y: nub.minY))
        nubPath.appendArc(withCenter: NSPoint(x: nub.minX, y: nub.minY + 1.5), radius: 1.5, startAngle: 270, endAngle: 360)
        nubPath.line(to: NSPoint(x: nub.maxX, y: nub.maxY - 1.5))
        nubPath.appendArc(withCenter: NSPoint(x: nub.minX, y: nub.maxY - 1.5), radius: 1.5, startAngle: 0, endAngle: 90)
        nubPath.close()
        nubPath.fill()

        let center = NSPoint(x: body.midX, y: body.midY)
        let glyph: NSBezierPath?
        switch style.glyph {
        case .none: glyph = nil
        case .bolt: glyph = fallbackBolt(center: center)
        case .plug: glyph = fallbackPlug(center: center)
        }
        guard let glyph else { return }
        glyph.lineJoinStyle = .round
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.compositingOperation = .clear
        glyph.lineWidth = 2.7
        glyph.stroke()
        glyph.fill()
        NSGraphicsContext.restoreGraphicsState()
        // The rounded outline and the fill share one layer, so they read as one shape.
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.setAlpha(glyphAlpha)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        ink.setFill()
        ink.setStroke()
        glyph.lineWidth = 0.7
        glyph.stroke()
        glyph.fill()
        context.endTransparencyLayer()
        context.restoreGState()
    }

    private static func fallbackBolt(center: NSPoint) -> NSBezierPath {
        let width: CGFloat = 9
        let height: CGFloat = 14
        let points: [(CGFloat, CGFloat)] = [(0.66, 1), (0.04, 0.44), (0.45, 0.44), (0.34, 0), (0.96, 0.56), (0.55, 0.56)]
        let path = NSBezierPath()
        for (index, point) in points.enumerated() {
            let location = NSPoint(x: center.x - width / 2 + point.0 * width, y: center.y - height / 2 + point.1 * height)
            if index == 0 { path.move(to: location) } else { path.line(to: location) }
        }
        path.close()
        return path
    }

    private static func fallbackPlug(center: NSPoint) -> NSBezierPath {
        let path = NSBezierPath()
        for offset: CGFloat in [-2, 2] {
            path.append(NSBezierPath(roundedRect: NSRect(x: center.x + offset - 0.75, y: center.y + 2.6, width: 1.5, height: 4),
                                     xRadius: 0.5, yRadius: 0.5))
        }
        path.append(NSBezierPath(roundedRect: NSRect(x: center.x - 4, y: center.y - 2.4, width: 8, height: 5.4), xRadius: 1.6, yRadius: 1.6))
        path.append(NSBezierPath(roundedRect: NSRect(x: center.x - 1.1, y: center.y - 6.6, width: 2.2, height: 4.6), xRadius: 1.1, yRadius: 1.1))
        return path
    }
}
