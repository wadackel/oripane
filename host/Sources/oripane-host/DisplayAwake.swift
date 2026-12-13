import Foundation
import IOKit.pwr_mgt

/// Keeps the Mac's display from turning off while held, so the screen lock that follows display
/// sleep never starts. It takes the assertion `caffeinate -d` takes, and the Mac's own sleep and
/// lock settings apply again once it is released (or the process ends, which releases it too).
/// Used from its owner's queue only.
final class DisplayAwake {
    /// Shown by `pmset -g assertions` beside the process.
    private let name: String
    /// Names it in the log, beside the other one the host may hold.
    private let reason: String
    private var assertion: IOPMAssertionID?

    init(name: String, reason: String) {
        self.name = name
        self.reason = reason
    }

    func hold() {
        guard assertion == nil else { return }
        var id = IOPMAssertionID(0)
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            name as CFString,
            &id)
        guard result == kIOReturnSuccess else {
            log("power display_awake_failed reason=\(reason) code=\(result)")
            return
        }
        assertion = id
        log("power display_awake=on reason=\(reason)")
    }

    func release() {
        guard let id = assertion else { return }
        IOPMAssertionRelease(id)
        assertion = nil
        log("power display_awake=off reason=\(reason)")
    }
}
