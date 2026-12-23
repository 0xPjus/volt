import Darwin
import Foundation

/// Takes a `ProcessReading` of every process this user may look at. macOS keeps the counters of
/// other users' processes to itself, like the one that draws the screen.
///
/// Use one instance from one background queue.
final class ProcessScanner: @unchecked Sendable {
    /// A process can turn into another program, and then only `program` changes.
    private struct Identity: Hashable {
        var id: pid_t
        var start: UInt64
        var program: UInt64
    }

    /// Which app a program belongs to never changes, so each is only looked up once.
    private var owners: [Identity: String] = [:]
    private var pathBuffer = [CChar](repeating: 0, count: 4096)
    private let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    func read() -> ProcessReading {
        var reading = ProcessReading(uptime: ProcessInfo.processInfo.systemUptime, clock: mach_absolute_time(), processes: [:])
        var seen: [Identity: String] = [:]
        for id in Self.allProcesses() {
            guard let usage = Self.usage(of: id) else { continue }
            let program = withUnsafeBytes(of: usage.ri_uuid) { $0.loadUnaligned(as: UInt64.self) }
            let identity = Identity(id: id, start: usage.ri_proc_start_abstime, program: program)
            guard let owner = owners[identity] ?? owner(of: id) else { continue }
            seen[identity] = owner
            let ticks = usage.ri_user_time + usage.ri_system_time
            let nanoseconds = ticks * UInt64(timebase.numer) / UInt64(max(timebase.denom, 1))
            reading.processes[id] = ProcessReading.Process(start: identity.start, time: nanoseconds, energy: usage.ri_energy_nj, owner: owner)
        }
        owners = seen
        return reading
    }

    private static func allProcesses() -> [pid_t] {
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        var ids = [pid_t](repeating: 0, count: capacity)
        let count = Int(proc_listallpids(&ids, Int32(capacity * MemoryLayout<pid_t>.size)))
        return ids.prefix(max(0, count)).filter { $0 > 0 }
    }

    private static func usage(of id: pid_t) -> rusage_info_v6? {
        var usage = rusage_info_v6()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(id, RUSAGE_INFO_V6, $0) }
        }
        return result == 0 ? usage : nil
    }

    private func owner(of id: pid_t) -> String? {
        guard let path = path(of: id) else { return nil }
        var responsible: String?
        if let worksFor = Self.responsibleProcess?(id), worksFor > 0, worksFor != id {
            responsible = self.path(of: worksFor)
        }
        return AppEnergy.owner(path: path, responsible: responsible)
    }

    private func path(of id: pid_t) -> String? {
        let size = UInt32(pathBuffer.count)
        guard proc_pidpath(id, &pathBuffer, size) > 0 else { return nil }
        return String(cString: pathBuffer)
    }

    /// The function Activity Monitor groups processes with. It isn't in Apple's documentation, so
    /// it's looked up by name, and without it only the grouping gets a little coarser.
    private static let responsibleProcess: (@convention(c) (pid_t) -> pid_t)? = {
        let everywhere = UnsafeMutableRawPointer(bitPattern: -2)
        guard let function = dlsym(everywhere, "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(function, to: (@convention(c) (pid_t) -> pid_t).self)
    }()
}
