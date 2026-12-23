import Foundation

/// What every process had used up at one moment.
struct ProcessReading {
    struct Process {
        /// When it started, to tell it from a later process with the same number.
        var start: UInt64
        /// Processor time in nanoseconds and energy in nanojoules, both since it started.
        var time: UInt64
        var energy: UInt64
        /// The app it belongs to.
        var owner: String
    }

    /// Seconds since the Mac started.
    var uptime: TimeInterval
    /// The same moment on the clock that `Process.start` uses.
    var clock: UInt64
    var processes: [Int32: Process]
}

/// Adds up what each app used between two readings.
enum AppEnergy {
    /// The owner of everything that belongs to macOS itself.
    static let system = "macOS"

    /// Watts per app. Only counts the processor, that's all macOS keeps track of per process. Empty
    /// on Intel Macs, which don't measure it.
    static func watts(from old: ProcessReading, to new: ProcessReading) -> [String: Double] {
        rate(from: old, to: new) { $0.energy }
    }

    /// How busy each app keeps the processor, where 1 is one core all the time.
    static func load(from old: ProcessReading, to new: ProcessReading) -> [String: Double] {
        rate(from: old, to: new) { $0.time }
    }

    private static func rate(from old: ProcessReading, to new: ProcessReading,
                             _ counter: (ProcessReading.Process) -> UInt64) -> [String: Double] {
        let seconds = new.uptime - old.uptime
        guard seconds > 0 else { return [:] }
        var used: [String: UInt64] = [:]
        for (id, process) in new.processes {
            let end = counter(process)
            var start: UInt64 = 0
            if let before = old.processes[id], before.start == process.start {
                start = counter(before)
            } else if process.start < old.clock {
                // It was already running but couldn't be read back then.
                continue
            }
            if end > start { used[process.owner, default: 0] += end - start }
        }
        return used.mapValues { Double($0) / 1_000_000_000 / seconds }
    }

    // MARK: - Which app a process belongs to

    /// Helpers count for the app they sit inside of. Processes that macOS runs for an app, like the
    /// ones that show Safari's web pages, count for that app too.
    /// - Parameters:
    ///   - path: the process's own file.
    ///   - responsible: the file of the process it works for, if macOS says.
    static func owner(path: String, responsible: String?) -> String {
        if let app = app(in: path), !isPartOfMacOS(app) { return app }
        if let responsible, let app = app(in: responsible), !isPartOfMacOS(app) { return app }
        return isPartOfMacOS(path) ? system : path
    }

    /// The outermost app a file is in: ".../Chrome.app/…/Chrome Helper.app/…" is Chrome's.
    static func app(in path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return path.hasSuffix(".app") ? path : nil }
        return String(path[..<range.lowerBound]) + ".app"
    }

    /// True for the parts of macOS nobody opens themselves. Apple's normal apps, like Safari,
    /// Finder and Music, don't count as such.
    static func isPartOfMacOS(_ path: String) -> Bool {
        let apps = ["/System/Applications/", "/System/Library/CoreServices/Applications/", "/System/Library/CoreServices/Finder.app"]
        if apps.contains(where: { path.contains($0) }) { return false }
        if path.hasPrefix("/usr/local/") { return false }
        return ["/System/", "/usr/", "/bin/", "/sbin/", "/Library/Apple/"].contains { path.hasPrefix($0) }
    }
}
