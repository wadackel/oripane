import AppKit
import OripaneCore

/// Answers `copy_to_phone`: presses ⌘C on the Mac, waits for the copy to land, and reads the text
/// the clipboard then holds. Reads on a queue of its own: a large clipboard must not hold up
/// video and control on the host's.
final class ClipboardReader {
    private let pasteboard: NSPasteboard
    private let queue = DispatchQueue(label: "oripane.clipboard")

    /// Without a name, the Mac's clipboard (`Clipboard.pasteboardName`).
    init(name: String?) {
        pasteboard = name.map { NSPasteboard(name: NSPasteboard.Name($0)) } ?? .general
    }

    /// `copy` presses ⌘C, after the change count is taken; `done` gets the answer on this reader's queue.
    func read(copy: @escaping () -> Void, done: @escaping (ClipboardReply) -> Void) {
        queue.async { [self] in
            let before = pasteboard.changeCount
            copy()
            poll(before: before, elapsedMs: 0, done: done)
        }
    }

    private func poll(before: Int, elapsedMs: Int, done: @escaping (ClipboardReply) -> Void) {
        switch ClipboardWait.next(changed: pasteboard.changeCount != before, elapsedMs: elapsedMs) {
        case let .poll(ms):
            queue.asyncAfter(deadline: .now() + .milliseconds(ms)) { [self] in poll(before: before, elapsedMs: elapsedMs + ms, done: done) }
        case let .read(ms):
            queue.asyncAfter(deadline: .now() + .milliseconds(ms)) { [self] in readStable(attempt: 1, done: done) }
        }
    }

    /// Types and text are separate reads, and a copy lands type by type without moving the change
    /// count: read in the middle of a password manager's copy, the text is there before its
    /// concealed mark. So the answer waits until the types have stayed the same a while longer,
    /// and anything that moved meanwhile is read again.
    private func readStable(attempt: Int, done: @escaping (ClipboardReply) -> Void) {
        let count = pasteboard.changeCount
        let types = pasteboard.types?.map(\.rawValue) ?? []
        let reply = Clipboard.reply(types: types) { pasteboard.string(forType: .string) }
        queue.asyncAfter(deadline: .now() + .milliseconds(ClipboardWait.settleMs)) { [self] in
            if pasteboard.changeCount == count, pasteboard.types?.map(\.rawValue) ?? [] == types { return done(reply) }
            guard attempt < 5 else { return done(.refused(.busy)) }
            readStable(attempt: attempt + 1, done: done)
        }
    }
}
