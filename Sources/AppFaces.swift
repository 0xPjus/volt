import AppKit

/// How an app is shown: its name and its icon.
struct AppFace: Equatable {
    var name: String
    /// nil for macOS itself and for command line tools, which don't have one.
    var icon: NSImage?
}

/// Looks up each app's name and icon once. That can take a moment when an app is on a slow disk, so
/// it belongs on a background queue. Use one instance from one queue.
final class AppFaces: @unchecked Sendable {
    private var known: [String: AppFace] = [:]

    /// - Parameter owner: an app's path, a command line tool's path, or macOS as a whole.
    func face(of owner: String) -> AppFace {
        if let face = known[owner] { return face }
        let face: AppFace
        if owner == AppEnergy.system {
            // Not all of macOS: the parts that run for everyone can't be read.
            face = AppFace(name: "macOS helpers")
        } else if owner.hasSuffix(".app") {
            var name = FileManager.default.displayName(atPath: owner)
            // With "Show all filename extensions" on, the name comes with its ending.
            if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
            face = AppFace(name: name, icon: NSWorkspace.shared.icon(forFile: owner))
        } else {
            face = AppFace(name: (owner as NSString).lastPathComponent)
        }
        known[owner] = face
        return face
    }
}
