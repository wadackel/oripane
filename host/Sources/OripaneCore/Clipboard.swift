import Foundation

/// The answer to `copy_to_phone`: the text on the Mac's clipboard, or why it was not sent. The
/// pasteboard itself stays in the executable, so these rules are testable without AppKit.
public enum ClipboardReply: Equatable {
    case text(String)
    case refused(Refusal)

    public enum Refusal: String {
        /// A password manager marked it (`org.nspasteboard.ConcealedType`).
        case concealed
        /// An image, a file, or anything else without plain text.
        case notText = "not_text"
        /// Over `Clipboard.maxBytes`.
        case tooLarge = "too_large"
        case empty
        /// It holds text, but reading it gave none: macOS kept it from the host (its pasteboard
        /// privacy setting), or the app that copied it did not hand it over.
        case denied
        /// It kept changing while the host read it, so what was read may not be what is there.
        case busy
    }

    /// The `clipboard` control message.
    public var message: [String: Any] {
        switch self {
        case let .text(s): ["t": "clipboard", "text": s]
        case let .refused(r): ["t": "clipboard", "refused": r.rawValue]
        }
    }

    /// For the log: never the text, only its length.
    public var logFields: String {
        switch self {
        case let .text(s): "reply=text bytes=\(s.utf8.count)"
        case let .refused(r): "reply=refused reason=\(r.rawValue)"
        }
    }
}

public enum Clipboard {
    /// UTF-8 bytes. JSON may write a byte of text as six (`\u0001`), and the sealed message has to
    /// stay under the phone's 1 MiB control frame; cutting the text instead would paste it short
    /// without anyone noticing.
    public static let maxBytes = 128 * 1024
    public static let concealedType = "org.nspasteboard.ConcealedType"
    /// A file copied in Finder also carries its name as plain text, which is not what was copied.
    static let fileTypes: Set<String> = ["public.file-url", "NSFilenamesPboardType"]
    static let textTypes: Set<String> = ["public.utf8-plain-text", "public.plain-text", "NSStringPboardType"]
    /// `kVK_ANSI_C`, pressed with Command.
    public static let copyKey: UInt16 = 0x08

    /// The pasteboard Copy to phone reads: `ORIPANE_PASTEBOARD`, else one of the test host's own
    /// for the synthetic source, else nil for the Mac's clipboard. A test host shows nothing real
    /// and may pair without asking (`--auto-approve`), so it must not hand out what was copied.
    public static func pasteboardName(environment: [String: String], testSource: Bool) -> String? {
        environment["ORIPANE_PASTEBOARD"] ?? (testSource ? "oripane-test" : nil)
    }

    /// What to send for a pasteboard holding `types`, whose plain text `text` gives. Concealed
    /// text is not even read.
    public static func reply(types: [String], text: () -> String?) -> ClipboardReply {
        if types.contains(concealedType) { return .refused(.concealed) }
        if types.isEmpty { return .refused(.empty) }
        if !fileTypes.isDisjoint(with: types) { return .refused(.notText) }
        guard let text = text() else { return .refused(textTypes.isDisjoint(with: types) ? .notText : .denied) }
        if text.isEmpty { return .refused(.empty) }
        if text.utf8.count > maxBytes { return .refused(.tooLarge) }
        return .text(text)
    }
}

/// How long the host waits for ⌘C to land before it reads the clipboard. Nothing says when an app
/// is done copying, so the host watches the pasteboard's change count. Nothing selected leaves it
/// unchanged, and the host then sends what the clipboard already held, after `limitMs`.
public enum ClipboardWait {
    public static let stepMs = 25
    public static let limitMs = 500
    /// An app clears the pasteboard, which counts as the change, before it writes the text.
    public static let settleMs = 50

    public enum Step: Equatable {
        case poll(afterMs: Int)
        case read(afterMs: Int)
    }

    public static func next(changed: Bool, elapsedMs: Int) -> Step {
        if changed { return .read(afterMs: settleMs) }
        if elapsedMs >= limitMs { return .read(afterMs: 0) }
        return .poll(afterMs: stepMs)
    }
}
