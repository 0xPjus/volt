import AppKit

/// The power panel: drops down from Volt's icon where the menu was, and closes when you click
/// somewhere else or press Escape.
@MainActor
final class PowerPanel: NSObject {
    private let meter: PowerMeter
    private var panel: DropPanel?
    private var view: PowerView?
    private var monitors: [Any] = []

    /// Gets the panel's top left corner, for the menu to open there.
    var goBack: (@MainActor (NSPoint) -> Void)?
    private var corner = NSPoint.zero
    var openWindow: (@MainActor () -> Void)?

    init(meter: PowerMeter) {
        self.meter = meter
        super.init()
    }

    /// - Parameter corner: where its top left corner goes, on the screen.
    func open(at corner: NSPoint) {
        close(animated: false)
        self.corner = corner

        var actions = PowerView.Actions()
        actions.goBack = { [weak self] in self?.leaveForMenu() }
        actions.openWindow = { [weak self] in
            self?.close(animated: false)
            self?.openWindow?()
        }
        actions.openSettings = { [weak self] in
            self?.close()
            PowerControls.openBatterySettings()
        }
        let view = PowerView(place: .panel, actions: actions)
        let panel = DropPanel(contentView: PanelBackground.around(view), at: Self.origin(for: view.frame.size, at: corner))
        panel.onCancel = { [weak self] in self?.close() }
        self.view = view
        self.panel = panel

        meter.watch(.panel) { [weak view] snapshot in view?.show(snapshot) }
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        // Asks for the keyboard once the menu is gone, so Escape always reaches the panel.
        onMain(after: 0.3) { [weak panel] in
            if let panel, panel.isVisible { panel.makeKey() }
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 1
        }
        watchForClicksOutside()
    }

    /// The menu opens in the same spot, so nothing fades in between.
    private func leaveForMenu() {
        close(animated: false)
        goBack?(corner)
    }

    func close(animated: Bool = true) {
        guard let panel else { return }
        self.panel = nil
        view = nil
        meter.unwatch(.panel)
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors = []
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        guard animated else {
            panel.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated { panel.orderOut(nil) }
        })
    }

    /// The menu was fully on screen there, but the panel is taller.
    private static func origin(for size: NSSize, at corner: NSPoint) -> NSPoint {
        let screen = NSScreen.screens.first { $0.frame.insetBy(dx: -1, dy: -1).contains(corner) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(origin: .zero, size: size)
        let x = max(visible.minX, min(corner.x, visible.maxX - size.width))
        return NSPoint(x: x.rounded(), y: max(visible.minY + 6, (corner.y - size.height).rounded()))
    }

    /// Under Volt's icon, the way a menu opens. Only for when there was no menu before the panel.
    static func corner(under button: NSStatusBarButton) -> NSPoint {
        let screen = button.window?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? .zero
        var icon = NSRect(x: visible.maxX, y: visible.maxY, width: 0, height: 0)
        if let window = button.window {
            icon = window.convertToScreen(button.convert(button.bounds, to: nil))
        }
        return NSPoint(x: min(icon.minX, visible.maxX - MenuMetrics.width - 6), y: min(icon.minY, visible.maxY))
    }

    private func watchForClicksOutside() {
        // Clicks in other apps, which this doesn't see otherwise. It needs no permission.
        let outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            self?.close()
        }
        // Clicks in Volt's own windows, and Escape.
        let inside = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self else { return event }
            return self.isDone(with: event) ? nil : event
        }
        monitors = [outside, inside].compactMap { $0 }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(otherAppCameForward(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(spaceChanged(_:)), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    }

    /// True for keys that end the panel: the left arrow, which goes back like in any menu, Escape,
    /// and shortcuts like Command-Q, which are meant for the app you see and not for Volt.
    private func isDone(with event: NSEvent) -> Bool {
        if event.type == .keyDown {
            let escape: UInt16 = 53, leftArrow: UInt16 = 123
            if event.keyCode == leftArrow {
                leaveForMenu()
                return true
            }
            guard event.keyCode == escape || event.modifierFlags.contains(.command) else { return false }
            close()
            return true
        }
        if event.window !== panel { close() }
        return false
    }

    @objc private func otherAppCameForward(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if app?.processIdentifier != ProcessInfo.processInfo.processIdentifier { close() }
    }

    @objc private func spaceChanged(_ notification: Notification) {
        close()
    }
}

/// A borderless window that takes key presses without making Volt the active app, so whatever you
/// were doing stays in front.
private final class DropPanel: NSPanel {
    var onCancel: (@MainActor () -> Void)?

    init(contentView: NSView, at origin: NSPoint) {
        super.init(contentRect: NSRect(origin: origin, size: contentView.frame.size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.contentView = contentView
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        hidesOnDeactivate = false
        // Volt isn't the active app while its panel is open.
        allowsToolTipsWhenApplicationIsInactive = true
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        title = "Power Flow"
    }

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

/// What the panel is made of, the same as the menu it replaces: glass on macOS 26 and newer, a
/// blurry material before that.
@MainActor
private enum PanelBackground {
    static let radius: CGFloat = 13

    static func around(_ content: NSView) -> NSView {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: content.frame.size))
            glass.cornerRadius = radius
            glass.contentView = content
            // Glass comes with a small shadow of its own, which sticks out at the bottom corners. It's
            // cut off here, or the window's shadow would follow it.
            let shape = NSView(frame: glass.frame)
            shape.wantsLayer = true
            shape.layer?.cornerRadius = radius
            shape.layer?.masksToBounds = true
            shape.addSubview(glass)
            return shape
        }
        #endif
        return MaterialBackground(around: content)
    }
}

/// The menu's material with the menu's round corners.
private final class MaterialBackground: NSVisualEffectView {
    init(around content: NSView) {
        super.init(frame: NSRect(origin: .zero, size: content.frame.size))
        material = .menu
        blendingMode = .behindWindow
        state = .active
        maskImage = Self.mask
        addSubview(content)
        let edge = PanelEdge(frame: bounds)
        edge.autoresizingMask = [.width, .height]
        addSubview(edge)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private static let mask: NSImage = {
        let radius = PanelBackground.radius
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }()
}

/// The thin light line around dark menus, so the panel stands out from dark windows behind it.
private final class PanelEdge: NSView {
    override var allowsVibrancy: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        MenuMetrics.overlay(dark: 0.14, light: 0).setStroke()
        let line = bounds.insetBy(dx: 0.5, dy: 0.5)
        NSBezierPath(roundedRect: line, xRadius: PanelBackground.radius - 0.5, yRadius: PanelBackground.radius - 0.5).stroke()
    }
}
