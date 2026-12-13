/// Hiding the Mac's screen, in the parts that need no AppKit: what counts as someone at the Mac,
/// which displays the notice covers, what a launch does with the record a hidden screen left, and
/// the words the notice shows.
public enum HideScreen {
    /// Chosen from the menu bar, the screen hides this many seconds later, so the click that
    /// closes the menu is not taken for someone at the Mac.
    public static let menuDelay = 3.0
    /// After locking, the notice stays this long, so the lock screen is up before it goes and the
    /// desktop never shows in between.
    public static let lockGrace = 1.0
    /// How long a lock has to show up in the session before it counts as failed. A failed lock
    /// keeps the screen hidden and the keyboard and mouse held back.
    public static let lockConfirmTimeout = 3.0
    /// How often a hidden screen reads the HID system's event counts, for what the event tap
    /// cannot see.
    public static let countPollInterval = 0.2

    public static let noticeTitle = "Oripane is hiding this screen"
    public static let noticeBody = "Pressing a key or clicking locks this Mac."

    /// `CGEventType` raw values: a key going down (a modifier included) and any mouse button going
    /// down. Moving the mouse is left out, so a bump of the desk does not lock the owner out.
    public static let lockingEvents: [UInt32] = [1, 3, 10, 12, 25]

    /// An event the Mac's own keyboard or mouse made. The phone's input is posted by this process,
    /// and macOS stamps every event with the process that posted it: anything else, hardware or
    /// another program, is someone at the Mac.
    public static func isSomeoneAtTheMac(eventType: UInt32, sourcePid: Int64, ownPid: Int64) -> Bool {
        lockingEvents.contains(eventType) && sourcePid != ownPid
    }

    /// More events of one type counted by the HID system than the host posted of that type, both
    /// since a base taken while the phone was posting none of it: someone at the Mac whom the event
    /// tap missed, behind Secure Event Input (a password field, Terminal's Secure Keyboard Entry) or
    /// while macOS had the tap switched off. The counts take the host's own posts too, one per post
    /// of the same type. Both are taken with wrapping subtraction.
    public static func isUncountedInput(countedSince: UInt32, postedSince: UInt32) -> Bool {
        countedSince > postedSince
    }

    public struct Display: Equatable {
        public let id: UInt32
        /// A virtual display this process created; another host's looks the same from outside.
        public let virtual: Bool
        /// In a mirror set: shown on another display too, as a virtual display is in Match.
        public let mirrored: Bool

        public init(id: UInt32, virtual: Bool, mirrored: Bool) {
            self.id = id
            self.virtual = virtual
            self.mirrored = mirrored
        }
    }

    /// The displays the notice covers: every one someone at the Mac can see, which is every
    /// display but a virtual one that nothing mirrors (Extend's). Under `fake` it is exactly the
    /// others, so a test draws the notice where nobody at the Mac sees it, and with no virtual
    /// display draws nothing.
    public static func covered(_ displays: [Display], fake: Bool) -> [UInt32] {
        displays.filter { ($0.virtual && !$0.mirrored) == fake }.map(\.id)
    }

    /// `ORIPANE_FAKE_HIDE=1` logs the lock instead of locking and draws the notice only where
    /// nobody sees it; a host streaming the test pattern fakes it unless the variable is `0`.
    public static func fake(environment: [String: String], testSource: Bool) -> Bool {
        switch environment["ORIPANE_FAKE_HIDE"] {
        case "1": return true
        case "0": return false
        default: return testSource
        }
    }

    /// What a hidden screen leaves in the state directory until it is shown again or locked. A fake
    /// host keeps its own under another name, so it never replaces or removes a real one.
    public struct Record: Codable, Equatable {
        /// `kern.bootsessionuuid`: unlike the boot time, it does not move with the clock.
        public let boot: String
        /// The host that wrote it, by pid and start time, since a pid is reused: while that host
        /// runs, the screen is its to show or lock.
        public let pid: Int32
        public let started: Int64

        public init(boot: String, pid: Int32, started: Int64) {
            self.boot = boot
            self.pid = pid
            self.started = started
        }
    }

    public enum Recovery: Equatable {
        /// No screen was hidden when the host last stopped.
        case none
        /// The host stopped without locking while the screen was hidden, and the Mac has not
        /// restarted since: the desktop has been on show, so lock it.
        case lock
        /// The Mac restarted in between, so the owner has passed the login window since.
        case forget
        /// The record belongs to a host still running on the same state directory: it is that
        /// host's to show or lock.
        case leave
    }

    /// What a launch does with the record of a hidden screen.
    /// `writerRunning`: a process with the record's pid and start time runs now.
    public static func recovery(_ record: Record?, currentBoot: String, writerRunning: Bool) -> Recovery {
        guard let record else { return .none }
        guard record.boot == currentBoot else { return .forget }
        return writerRunning ? .leave : .lock
    }
}
