import Foundation

/// Runs `work` on the main thread.
///
/// `DispatchQueue.main` waits while one of its own jobs is busy, and an open menu or alert can be
/// exactly that. This goes through the run loop instead, which keeps going, so numbers still
/// change while a menu is open.
func onMain(_ work: @escaping @MainActor () -> Void) {
    let loop = CFRunLoopGetMain()
    CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) {
        MainActor.assumeIsolated { work() }
    }
    CFRunLoopWakeUp(loop)
}

/// Runs `work` on the main thread after `seconds`, once no menu is open anymore. For anything that
/// stays open for a while, like an alert.
@MainActor
func onMain(after seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) {
    let timer = Timer(timeInterval: seconds, repeats: false) { _ in
        MainActor.assumeIsolated { work() }
    }
    RunLoop.main.add(timer, forMode: .default)
}
