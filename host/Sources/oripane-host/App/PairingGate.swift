import Foundation
import OripaneCore

/// The app's pairing window. The menu and the Setup window open and close it on the main thread;
/// the control queue asks it whether a new request may start, which is why it holds a lock.
final class PairingGate {
    /// Seconds that keep counting while the Mac sleeps. The host's `monotonicSeconds` does not, so
    /// a window left open over a closed lid would come back with its time still left.
    private static func now() -> Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000 }

    private let lock = NSLock()
    private var window = PairingWindow()
    /// Bumped on every open, so the timer of an earlier window cannot close a later one.
    private var generation = 0
    /// Main thread: after the window opens or closes, for what shows it.
    var onChange: (() -> Void)?

    var isOpen: Bool {
        lock.lock()
        defer { lock.unlock() }
        return window.isOpen(now: Self.now())
    }

    var remaining: Int? {
        lock.lock()
        defer { lock.unlock() }
        return window.remaining(now: Self.now())
    }

    /// Main thread. Opening it again starts the two minutes over.
    func open(by: String) {
        lock.lock()
        window.open(at: Self.now())
        generation += 1
        let opened = generation
        lock.unlock()
        log("pairing window_opened by=\(by) seconds=\(Int(PairingWindow.seconds))")
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + PairingWindow.seconds) { [weak self] in
            guard let self, self.generation == opened else { return }
            self.close(reason: "timeout")
        }
        onChange?()
    }

    /// Main thread. Logs only when it was open, or when the timer finds it just expired.
    func close(reason: String) {
        lock.lock()
        let wasSet = window.closesAt != nil
        window.close()
        generation += 1
        lock.unlock()
        guard wasSet else { return }
        log("pairing window_closed reason=\(reason)")
        onChange?()
    }
}
