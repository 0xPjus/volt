import AppKit

/// The same view in a window of its own, to keep an eye on the power while doing something else.
/// Volt stays a menu bar app with it: no Dock icon.
@MainActor
final class PowerWindow: NSObject, NSWindowDelegate {
    private let meter: PowerMeter
    private var window: NSWindow?
    private var view: PowerView?
    private let onTopKey = "powerWindowOnTop"

    /// Called when the window goes into the Dock.
    var onHidden: (@MainActor () -> Void)?

    private var isOnTop: Bool {
        get { UserDefaults.standard.bool(forKey: onTopKey) }
        set { UserDefaults.standard.set(newValue, forKey: onTopKey) }
    }

    init(meter: PowerMeter) {
        self.meter = meter
        super.init()
    }

    func open() {
        let window = self.window ?? makeWindow()
        if !window.isVisible { view?.showNothing() }
        applyOnTop()
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        // A menu bar app doesn't always get to come forward, but its window can.
        window.orderFrontRegardless()
        watch()
        updateDots()
    }

    private func makeWindow() -> NSWindow {
        var actions = PowerView.Actions()
        actions.toggleOnTop = { [weak self] in
            guard let self else { return }
            self.isOnTop.toggle()
            self.applyOnTop()
        }
        actions.openSettings = { PowerControls.openBatterySettings() }
        let view = PowerView(place: .window, actions: actions)
        let size = view.frame.size
        let window = ShortcutWindow(contentRect: view.frame, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Power Flow"
        window.contentView = view
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.delegate = self
        // Only the place is remembered, the size always comes from the view.
        if !window.setFrameUsingName("PowerFlow") { window.center() }
        window.setContentSize(size)
        window.setFrameAutosaveName("PowerFlow")
        self.view = view
        self.window = window
        return window
    }

    /// On top means above other apps' windows too, also in full screen, like next to a game.
    private func applyOnTop() {
        window?.level = isOnTop ? .floating : .normal
        window?.collectionBehavior = isOnTop ? [.canJoinAllSpaces, .fullScreenAuxiliary] : [.moveToActiveSpace]
        view?.showOnTop(isOnTop)
    }

    // MARK: - Only working while someone looks

    private func watch() {
        meter.watch(.window) { [weak self] snapshot in self?.view?.show(snapshot) }
    }

    /// The window can stay open for hours, and a moving picture keeps the screen busy. So the dots
    /// only move while you're using the window, and stand still while it just sits there.
    private func updateDots() {
        view?.movesDots = (window?.isKeyWindow ?? false) && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let window else { return }
        if window.occlusionState.contains(.visible) { watch() } else { meter.unwatch(.window) }
    }

    func windowDidMiniaturize(_ notification: Notification) {
        meter.unwatch(.window)
        onHidden?()
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        watch()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        updateDots()
    }

    func windowDidResignKey(_ notification: Notification) {
        updateDots()
    }

    func windowWillClose(_ notification: Notification) {
        meter.unwatch(.window)
    }
}

/// Volt has no menus of its own, so the window answers the usual shortcuts itself. Command-Q closes
/// it too: quitting would take the battery out of the menu bar, and that's not what it's meant for
/// here.
private final class ShortcutWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            switch event.charactersIgnoringModifiers {
            case "w", "q":
                performClose(nil)
                return true
            case "m":
                performMiniaturize(nil)
                return true
            default:
                break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}
