import AppKit
import Darwin

/// Approximates macOS's "Using Significant Energy" list: apps that, with their helper
/// processes, kept a CPU core at least 25% busy on average over the last two minutes.
/// (Apple's own list comes from a private power log, so this is a close stand-in.)
@MainActor
final class EnergyMonitor: NSObject {
    private struct Sample {
        let uptime: TimeInterval
        /// App bundle path -> total CPU time of its processes, in nanoseconds.
        let cpu: [String: UInt64]
    }

    static let threshold = 0.25
    private static let window: TimeInterval = 120
    private var samples: [Sample] = []
    private var timer: Timer?
    private let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    func start() {
        takeSample()
        let timer = Timer(timeInterval: 20, target: self, selector: #selector(tick(_:)), userInfo: nil, repeats: true)
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc private func tick(_ timer: Timer) {
        takeSample()
    }

    /// Running apps over the threshold, busiest first, at most five.
    func significantApps() -> [NSRunningApplication] {
        takeSample()
        guard let first = samples.first, let last = samples.last, last.uptime - first.uptime >= 30 else { return [] }
        let seconds = last.uptime - first.uptime
        var usage: [(String, Double)] = []
        for (path, end) in last.cpu {
            let start = first.cpu[path] ?? end
            guard end > start else { continue }
            let share = Double(end - start) / 1_000_000_000 / seconds
            if share >= Self.threshold { usage.append((path, share)) }
        }
        let ownPath = Bundle.main.bundleURL.standardizedFileURL.path
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        return usage.sorted { $0.1 > $1.1 }.compactMap { entry in
            guard entry.0 != ownPath else { return nil }
            return apps.first { $0.bundleURL?.standardizedFileURL.path == entry.0 }
        }.prefix(5).map { $0 }
    }

    private func takeSample() {
        let now = ProcessInfo.processInfo.systemUptime
        if let last = samples.last, now - last.uptime < 5 { return }
        var cpu: [String: UInt64] = [:]
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        var pids = [pid_t](repeating: 0, count: capacity)
        let count = Int(proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.size)))
        var pathBuffer = [CChar](repeating: 0, count: 4096)
        for pid in pids.prefix(max(0, count)) where pid > 0 {
            guard proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count)) > 0 else { continue }
            let path = String(cString: pathBuffer)
            guard let range = path.range(of: ".app/") else { continue }
            let appPath = String(path[..<range.lowerBound]) + ".app"
            var usage = rusage_info_v2()
            let result = withUnsafeMutablePointer(to: &usage) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
            }
            guard result == 0 else { continue }
            let ticks = usage.ri_user_time + usage.ri_system_time
            let nanoseconds = ticks * UInt64(timebase.numer) / UInt64(max(timebase.denom, 1))
            cpu[appPath, default: 0] += nanoseconds
        }
        samples.append(Sample(uptime: now, cpu: cpu))
        let window = Self.window
        samples.removeAll { now - $0.uptime > window }
    }
}
