import AppKit

/// Knows which apps use the most power.
///
/// It approximates macOS's "Using Significant Energy" list: apps that, with their helper
/// processes, kept a CPU core at least 25% busy on average over the last two minutes. (Apple's own
/// list comes from a private power log, so this is a close stand-in.) While the power panel is
/// open it also says how many watts each app uses right now.
@MainActor
final class EnergyMonitor: NSObject {
    /// An app and what it uses.
    struct Use: Equatable {
        enum Unit { case watts, load }
        var owner: String
        var amount: Double
        var unit: Unit
        var face: AppFace
    }

    static let threshold = 0.25
    private static let window: TimeInterval = 120
    /// One reading every 20 seconds, for the last two minutes.
    private var history: [ProcessReading] = []
    /// One reading every two seconds, for the last few seconds, while the power panel is open.
    private var recent: [ProcessReading] = []
    private var timer: Timer?
    private var isReading = false
    private let queue = DispatchQueue(label: "Volt.energy", qos: .utility)
    private let scanner = ProcessScanner()
    private let faces = AppFaces()

    func start() {
        read { [weak self] reading in self?.remember(reading) }
        let timer = Timer(timeInterval: 20, target: self, selector: #selector(tick(_:)), userInfo: nil, repeats: true)
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc private func tick(_ timer: Timer) {
        read { [weak self] reading in self?.remember(reading) }
    }

    /// Reads on the background queue and comes back on the main thread. Does nothing while another
    /// reading is still on its way.
    private func read(_ done: @escaping @MainActor (ProcessReading) -> Void) {
        guard !isReading else { return }
        isReading = true
        let scanner = self.scanner
        queue.async { [weak self] in
            let reading = scanner.read()
            onMain {
                self?.isReading = false
                done(reading)
            }
        }
    }

    private func remember(_ reading: ProcessReading) {
        history.append(reading)
        history.removeAll { reading.uptime - $0.uptime > Self.window }
    }

    // MARK: - Using significant energy

    /// Running apps over the threshold, busiest first, at most five.
    func significantApps() -> [NSRunningApplication] {
        guard let first = history.first, let last = history.last, last.uptime - first.uptime >= 30 else { return [] }
        let ownPath = Bundle.main.bundleURL.standardizedFileURL.path
        let busy = AppEnergy.load(from: first, to: last).filter { $0.value >= Self.threshold && $0.key != ownPath }
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        return busy.sorted { $0.value > $1.value }.compactMap { entry in
            apps.first { $0.bundleURL?.standardizedFileURL.path == entry.key }
        }.prefix(5).map { $0 }
    }

    // MARK: - Watts per app

    /// Measures the apps that use the most power now, biggest first. The first time, it compares
    /// with the last background reading, so there's something to show right away.
    func measure(count: Int, _ done: @escaping @MainActor ([Use]) -> Void) {
        read { [weak self] reading in
            guard let self else { return }
            // Readings from an earlier look at the panel say nothing about now.
            self.recent.removeAll { reading.uptime - $0.uptime > 9 }
            let start = self.recent.first ?? self.history.last
            self.recent.append(reading)
            guard let start, reading.uptime - start.uptime >= 1 else { return }
            // Names and icons come from the disk, so that's also for the background.
            let faces = self.faces
            self.queue.async {
                let biggest = Self.biggest(count, from: start, to: reading, faces)
                onMain { done(biggest) }
            }
        }
    }

    nonisolated private static func biggest(_ count: Int, from start: ProcessReading, to end: ProcessReading, _ faces: AppFaces) -> [Use] {
        var unit = Use.Unit.watts
        var amounts = AppEnergy.watts(from: start, to: end)
        if amounts.isEmpty {
            // Intel Macs don't measure energy per process. How busy the processor is comes close.
            unit = .load
            amounts = AppEnergy.load(from: start, to: end)
        }
        return amounts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(count).map {
            Use(owner: $0.key, amount: $0.value, unit: unit, face: faces.face(of: $0.key))
        }
    }
}
