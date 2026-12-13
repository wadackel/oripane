import AppKit
import ApplicationServices
import CoreGraphics
import OripaneCore
import SwiftUI

/// Hides the Mac's screen behind a notice while the Mac stays unlocked for the phone. It locks the
/// Mac when someone at it presses a key or clicks, when the host quits while hidden, and at the next
/// launch after a host that stopped while hidden without locking. Only the phone turns hiding off.
///
/// Under `fake` (`HideScreen.fake`) it logs each lock instead of locking, draws the notice only on
/// this host's own virtual displays, where nobody at the Mac sees it, and lets the owner's own keys
/// and clicks through unchanged. Main thread only.
final class ScreenHider {
    enum State: Equatable { case shown, pending, hidden }

    private(set) var state = State.shown
    let fake: Bool
    /// Called after every request and every change: whether the screen is hidden, and "input" when
    /// hiding just ended in a lock because someone was at the Mac.
    var onChange: ((_ hidden: Bool, _ locked: String?) -> Void)?

    private let record: URL
    private var windows: [NSWindow] = []
    /// Bumped by every new set of windows: an exclusion that finishes after a newer one shows nothing.
    private var generation = 0
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var countPoll: DispatchSourceTimer?
    /// Per locking event type, the HID system's count and the host's posted count at the first
    /// poll after hiding started (or after a failed lock spent the input that tripped it) that found
    /// no new post of that type; input before it is not judged.
    private var countBase: [UInt32: (counted: UInt32, posted: UInt32)] = [:]
    /// The posted count of a type whose base is not taken yet. A post marked but not yet counted
    /// when the base is read would count as someone at the Mac for good, so the base waits for a
    /// poll that finds no new post of that type since the one before.
    private var unsettled: [UInt32: UInt32] = [:]
    /// This hiding has called the lock. Only then may an unlock end it: any program can post the
    /// unlock notification, but it cannot make a lock call happen without input that trips one.
    private var lockCalled = false
    private var unlockWatch: UnlockWatch?
    /// A launch found a crash's record and its lock has not taken yet: that record stays, whatever
    /// hiding does in between.
    private var crashLockPending = false
    private var screens: NSObjectProtocol?
    private var pending: DispatchWorkItem?
    /// Someone at the Mac was seen; what follows until the lock is held back the same way.
    private var tripped = false
    /// A lock is under way: the screen stays hidden, and these hear whether it took.
    private var lockWaiters: [(Bool) -> Void]?

    init(fake: Bool, directory: URL = stateDirectory()) {
        self.fake = fake
        // Apart, so a test host never replaces or removes the record a real host's crash left.
        record = directory.appendingPathComponent(fake ? "hidden-fake.json" : "hidden.json")
        // Unlocked while still hidden after a lock call: the lock took without the session saying
        // so. Whoever unlocked it knew the password, so the notice must not keep them out.
        unlockWatch = UnlockWatch { [weak self] in
            guard let self, self.state == .hidden, self.lockWaiters == nil, self.lockCalled else { return }
            self.show(by: "unlock")
        }
        recover()
    }

    /// Why hiding cannot start, or nil when it can. Without the lock, or without Accessibility to
    /// watch the keyboard and mouse, a hidden Mac would stay unlocked whoever sat down at it.
    /// Any thread: it reads nothing this object changes.
    var unavailable: String? {
        if fake { return nil }
        if MacLock.function == nil { return "lock" }
        if !AXIsProcessTrusted() { return "accessibility" }
        return nil
    }

    /// Hides the screen `delay` seconds from now, or at once.
    func hide(by: String, after delay: Double = 0) {
        guard state == .shown, lockWaiters == nil else {
            log("hide ignored by=\(by) reason=\(state == .pending ? "pending" : "hidden")")
            return notify()
        }
        if let reason = unavailable {
            log("hide refused by=\(by) reason=\(reason)")
            return notify()
        }
        guard delay > 0 else { return start(by: by) }
        state = .pending
        log("hide pending by=\(by) seconds=\(delay)")
        let work = DispatchWorkItem { [weak self] in
            self?.pending = nil
            self?.start(by: by)
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        notify()
    }

    /// Shows the screen again: the phone's toggle, the only way out short of a lock.
    func show(by: String) {
        switch state {
        case .shown:
            log("hide off_ignored by=\(by) reason=shown")
        case .pending:
            pending?.cancel()
            pending = nil
            state = .shown
            log("hide cancelled by=\(by)")
        case .hidden where lockWaiters != nil:
            log("hide off_ignored by=\(by) reason=locking")
        case .hidden:
            stopWatching()
            removeRecord()
            state = .shown
            closeWindows()
            log("hide off by=\(by)")
        }
        notify()
    }

    /// Before the host quits: a hidden screen locks first, because the notice goes with the process
    /// and would leave the unlocked desktop on show.
    func quit(then finish: @escaping () -> Void) {
        pending?.cancel()
        pending = nil
        guard state == .hidden else {
            state = .shown
            return finish()
        }
        lockAndShow(reason: "quit") { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + HideScreen.lockGrace, execute: finish)
        }
    }

    private func start(by: String) {
        // Checked again: Accessibility can be turned off during the menu's delay.
        if let reason = unavailable { return refuse(by: by, reason: reason) }
        // Without the record a crash would leave the desktop on show at the next launch.
        if crashLockPending { return refuse(by: by, reason: "crash_lock_pending") }
        if writerRunning(readRecord()) { return refuse(by: by, reason: "record_in_use") }
        guard writeRecord() else { return refuse(by: by, reason: "record") }
        guard startWatching() || fake else {
            removeRecord()
            return refuse(by: by, reason: "input_watch")
        }
        lockCalled = false
        startCountPoll()
        state = .hidden
        showWindows()
        screens.map(NotificationCenter.default.removeObserver)
        screens = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard self?.state == .hidden else { return }
            self?.showWindows()
        }
        log("hide on by=\(by) displays=\(windows.count) watch=\(tap != nil) fake=\(fake)")
        notify()
    }

    private func refuse(by: String, reason: String) {
        state = .shown
        log("hide refused by=\(by) reason=\(reason)")
        notify()
    }

    private func notify(locked: String? = nil) {
        onChange?(state == .hidden, locked)
    }

    // MARK: Locking

    /// Locks, and shows the screen again once the lock has taken. Until then, and for good when it
    /// does not take, the notice stays up and the keyboard and mouse stay held back.
    private func lockAndShow(reason: String, then done: @escaping (Bool) -> Void) {
        if lockWaiters != nil {
            lockWaiters?.append(done)
            return
        }
        lockWaiters = [done]
        tripped = true
        lock(reason: reason) { [weak self] locked in
            guard let self else { return }
            if locked {
                self.stopWatching()
                self.removeRecord()
                self.state = .shown
                // Left up until the lock screen covers the desktop; a host about to exit takes them with it.
                let shown = self.generation
                DispatchQueue.main.asyncAfter(deadline: .now() + HideScreen.lockGrace) { [weak self] in
                    guard let self, self.generation == shown, self.state == .shown else { return }
                    self.closeWindows()
                }
            } else {
                // The next key or click tries again; the one that tripped this is spent.
                self.tripped = false
                self.rebaseCounts()
            }
            let waiters = self.lockWaiters ?? []
            self.lockWaiters = nil
            waiters.forEach { $0(locked) }
        }
    }

    /// Calls `done` with whether the session reports the screen locked within
    /// `HideScreen.lockConfirmTimeout`: the lock is private API, and a macOS update could leave the
    /// call in place doing nothing.
    private func lock(reason: String, done: @escaping (Bool) -> Void) {
        if fake {
            log("hide lock reason=\(reason) fake=true")
            return done(true)
        }
        guard let f = MacLock.function else {
            log("hide lock_failed reason=\(reason) error=unavailable")
            return done(false)
        }
        lockCalled = true
        let result = f()
        log("hide lock reason=\(reason) result=\(result)")
        let deadline = ProcessInfo.processInfo.systemUptime + HideScreen.lockConfirmTimeout
        func check() {
            if MacLock.isLocked {
                log("hide locked reason=\(reason)")
                done(true)
            } else if ProcessInfo.processInfo.systemUptime > deadline {
                log("hide lock_failed reason=\(reason) error=not_locked")
                done(false)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: check)
            }
        }
        check()
    }

    fileprivate func someoneAtTheMac(seenBy: String) {
        guard state == .hidden, lockWaiters == nil else { return }
        log("hide input_at_mac seen_by=\(seenBy)")
        lockAndShow(reason: "input") { [weak self] locked in
            self?.notify(locked: locked ? "input" : nil)
        }
    }

    // MARK: The keyboard and mouse at the Mac

    /// An active tap, so the key or click that locks the Mac never reaches the app under the
    /// notice; it needs the Accessibility permission the host injects input with. Under `fake` it
    /// only listens, so the owner's own input is never held back.
    private func startWatching() -> Bool {
        let mask = HideScreen.lockingEvents.reduce(CGEventMask(0)) { $0 | (1 << CGEventMask($1)) }
        guard let port = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: fake ? .listenOnly : .defaultTap,
            eventsOfInterest: mask,
            callback: tapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            log("hide watch_failed fake=\(fake)")
            return false
        }
        let source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        tap = port
        tapSource = source
        tripped = false
        return true
    }

    /// The tap sees no keys behind Secure Event Input and nothing while macOS has it switched off.
    /// The HID system still counts the events by type, so more of a type than the host posted is
    /// someone at the Mac too; those keys reach the app before the lock. Times would not do: the
    /// last input time of a type is overwritten by the phone's next post of it.
    private func startCountPoll() {
        countPoll?.cancel()
        rebaseCounts()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + HideScreen.countPollInterval, repeating: HideScreen.countPollInterval)
        timer.setEventHandler { [weak self] in
            guard let self, self.state == .hidden, !self.tripped else { return }
            for raw in HideScreen.lockingEvents {
                guard let type = CGEventType(rawValue: raw) else { continue }
                guard let base = self.countBase[raw] else {
                    // In the same order as below: a post marked between the two reads shows as a
                    // change in the posted count and waits for the next poll.
                    let counted = CGEventSource.counterForEventType(.hidSystemState, eventType: type)
                    let posted = PostedInput.count(type)
                    if self.unsettled[raw] == posted {
                        self.countBase[raw] = (counted, posted)
                        self.unsettled[raw] = nil
                    } else {
                        self.unsettled[raw] = posted
                    }
                    continue
                }
                // The HID count first: the host marks a post before posting it, so every post
                // the HID system has counted is in the posted count read after it.
                let counted = CGEventSource.counterForEventType(.hidSystemState, eventType: type)
                let posted = PostedInput.count(type)
                if HideScreen.isUncountedInput(countedSince: counted &- base.counted, postedSince: posted &- base.posted) {
                    self.tripped = true
                    return self.someoneAtTheMac(seenBy: "count")
                }
            }
        }
        timer.resume()
        countPoll = timer
    }

    private func rebaseCounts() {
        countBase = [:]
        unsettled = [:]
        for raw in HideScreen.lockingEvents {
            guard let type = CGEventType(rawValue: raw) else { continue }
            unsettled[raw] = PostedInput.count(type)
        }
    }

    private func stopWatching() {
        if let port = tap {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        if let source = tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        tapSource = nil
        countPoll?.cancel()
        countPoll = nil
    }

    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let port = tap { CGEvent.tapEnable(tap: port, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        let pid = event.getIntegerValueField(.eventSourceUnixProcessID)
        guard tap != nil, HideScreen.isSomeoneAtTheMac(eventType: type.rawValue, sourcePid: pid, ownPid: Int64(getpid())) else {
            return Unmanaged.passUnretained(event)
        }
        if !tripped {
            tripped = true
            // Not inside the tap's own callback: locking removes the tap.
            DispatchQueue.main.async { self.someoneAtTheMac(seenBy: "tap") }
        }
        return fake ? Unmanaged.passUnretained(event) : nil
    }

    // MARK: The notice

    /// One window per covered display, made at no opacity and shown only once every capture leaves
    /// it out: in Mirror and Match the stream is of the display it covers.
    private func showWindows() {
        let old = windows
        generation += 1
        let mine = generation
        var made: [NSWindow] = []
        let displays = NSScreen.screens.compactMap { screen -> (NSScreen, HideScreen.Display)? in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return nil }
            return (screen, HideScreen.Display(id: id, virtual: VirtualDisplay.isOwned(id), mirrored: CGDisplayIsInMirrorSet(id) != 0))
        }
        let covered = Set(HideScreen.covered(displays.map(\.1), fake: fake))
        for (screen, d) in displays where covered.contains(d.id) {
            let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.level = .screenSaver
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            // The phone's clicks land on the desktop under it; the Mac's own are caught by the tap.
            w.ignoresMouseEvents = true
            w.hasShadow = false
            w.animationBehavior = .none
            w.backgroundColor = NSColor(red: 0.10, green: 0.106, blue: 0.114, alpha: 1)
            w.contentView = NSHostingView(rootView: NoticeView())
            w.setFrame(screen.frame, display: false)
            w.alphaValue = 0
            w.orderFrontRegardless()
            made.append(w)
        }
        windows = made
        let ids = Set(made.map { CGWindowID($0.windowNumber) })
        var shown = false
        // The windows being replaced stay up, and out of the stream, until the new ones show.
        let reveal = { [weak self] in
            guard !shown else { return }
            shown = true
            old.forEach { $0.close() }
            guard let self, self.generation == mine else { return }
            made.forEach { $0.alphaValue = 1 }
            CaptureExclusion.set(ids) {}
        }
        CaptureExclusion.set(ids.union(old.map { CGWindowID($0.windowNumber) })) { DispatchQueue.main.async(execute: reveal) }
        // A capture that never answers must not leave the screen on show for long: past this, the
        // phone seeing the notice for a moment is the lesser leak.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: reveal)
    }

    private func closeWindows() {
        generation += 1
        screens.map(NotificationCenter.default.removeObserver)
        screens = nil
        windows.forEach { $0.close() }
        windows = []
        CaptureExclusion.set([]) {}
    }

    // MARK: The record a crash leaves behind

    private func writeRecord() -> Bool {
        do {
            let r = HideScreen.Record(boot: bootSession(), pid: getpid(), started: processStart(getpid()) ?? 0)
            try JSONEncoder().encode(r).write(to: record, options: .atomic)
            return true
        } catch {
            log("hide record_failed error=\(error.localizedDescription)")
            return false
        }
    }

    private func removeRecord() {
        guard !crashLockPending else { return }
        try? FileManager.default.removeItem(at: record)
    }

    private func readRecord() -> HideScreen.Record? {
        (try? Data(contentsOf: record)).flatMap { try? JSONDecoder().decode(HideScreen.Record.self, from: $0) }
    }

    /// Another process with the record's pid and start time runs now.
    private func writerRunning(_ r: HideScreen.Record?) -> Bool {
        guard let r, r.pid > 0, r.pid != getpid(), r.boot == bootSession() else { return false }
        return processStart(r.pid) == r.started
    }

    private func recover() {
        guard FileManager.default.fileExists(atPath: record.path) else { return }
        let boot = bootSession()
        // A record that cannot be read is from a hidden screen in this boot all the same.
        let r = readRecord() ?? HideScreen.Record(boot: boot, pid: 0, started: 0)
        let running = writerRunning(r)
        switch HideScreen.recovery(r, currentBoot: boot, writerRunning: running) {
        case .none:
            return
        case .leave:
            log("hide recovered action=leave pid=\(r.pid)")
        case .forget:
            log("hide recovered action=none reason=restarted")
            removeRecord()
        case .lock:
            log("hide recovered action=lock")
            crashLockPending = true
            lock(reason: "crash") { [weak self] locked in
                // A lock that did not take leaves the record, and hiding refused, until the next
                // launch tries again.
                guard let self, locked else { return }
                self.crashLockPending = false
                self.removeRecord()
            }
        }
    }
}

private let tapCallback: CGEventTapCallBack = { _, type, event, info in
    guard let info else { return Unmanaged.passUnretained(event) }
    return Unmanaged<ScreenHider>.fromOpaque(info).takeUnretainedValue().handle(type, event)
}

/// The Mac's own Lock Screen, as the Apple menu runs it. Private API, like `CGVirtualDisplay`: the
/// ⌃⌘Q shortcut would do the same only while it stays bound to Lock Screen.
enum MacLock {
    static let function: (@convention(c) () -> Int32)? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
              let symbol = dlsym(handle, "SACLockScreenImmediate") else { return nil }
        return unsafeBitCast(symbol, to: (@convention(c) () -> Int32).self)
    }()

    /// Whether the session says its screen is locked; the key is absent while it is not.
    static var isLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true
    }
}

/// macOS's screen-unlocked notification, delivered even while the menu bar app is inactive, which
/// it nearly always is: the block form of the observer API would hold it until the app activates.
private final class UnlockWatch: NSObject {
    private let action: () -> Void

    init(_ action: @escaping () -> Void) {
        self.action = action
        super.init()
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(unlocked), name: Notification.Name("com.apple.screenIsUnlocked"), object: nil, suspensionBehavior: .deliverImmediately)
    }

    @objc private func unlocked() {
        DispatchQueue.main.async(execute: action)
    }
}

/// When the process `pid` started, in microseconds since 1970, or nil when none runs under it.
private func processStart(_ pid: Int32) -> Int64? {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
    return Int64(info.pbi_start_tvsec) * 1_000_000 + Int64(info.pbi_start_tvusec)
}

/// This boot of the Mac: a record written in another boot is from before a restart.
private func bootSession() -> String {
    var size = 0
    guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 0 else { return "" }
    var buffer = [CChar](repeating: 0, count: size)
    guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return "" }
    return String(cString: buffer)
}

private struct NoticeView: View {
    var body: some View {
        VStack(spacing: 10) {
            Text(HideScreen.noticeTitle)
                .font(.system(size: 24, weight: .semibold))
                .foregroundColor(Color(white: 0.95))
            Text(HideScreen.noticeBody)
                .font(.system(size: 15))
                .foregroundColor(Color(white: 0.62))
        }
        .multilineTextAlignment(.center)
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.10, green: 0.106, blue: 0.114))
    }
}
