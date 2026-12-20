import AppKit
import Carbon

/// Pastes text into the field the draft came from, then optionally puts the user's clipboard back.
enum Paster {
    enum Outcome: Equatable {
        /// ⌘V was sent to the text box.
        case pasted
        /// The box's app couldn't be brought back to the front. Nothing was typed; the take is on the clipboard.
        case couldNotReturn
        /// The app is in front, but the text box the draft was read from couldn't be confirmed: it is gone, another
        /// one has focus, or its text changed. Nothing was typed.
        case fieldChanged
        /// Called off before any key was sent (Esc during an instant run, or the panel opened again). Nothing
        /// was typed, and the clipboard is back as it was.
        case cancelled
    }

    /// Everything `paste` touches outside Takes, so tests can run it on a clipboard of their own, with no app to type into.
    struct Environment {
        var pasteboard = NSPasteboard.general
        var refocus: (FocusSnapshot?) -> Bool = { FocusReader.refocus($0) }
        var isFrontmost: (pid_t?) -> Bool = { Paster.targetIsFrontmost($0) }
        var heldModifiers: () -> CGEventFlags = { CGEventSource.flagsState(.combinedSessionState) }
        var confirm: (FocusSnapshot?, Bool) -> Bool = { FocusReader.confirmed($0, replaceAll: $1) }
        var press: (CGKeyCode) -> Void = { Paster.press($0) }
        var clipboardWillChange: () -> Void = { ClipboardWatch.aboutToWrite() }
        var clipboardChanged: (ClipboardFreshness.OwnWrite) -> Void = { ClipboardWatch.ownWrite($0) }
        /// Notes which check let a paste through, or why it wasn't sent (the focus log: the app and the reason, never text).
        var note: (FocusSnapshot?, String) -> Void = { FocusLog.paste($0, $1) }
        /// What the last `confirm` found, for that note.
        var verdict: () -> String = { FocusReader.lastVerdict }
        /// How long the app may take to come to the front.
        var frontTimeout: TimeInterval = 1.5
        /// Time for the app to settle keyboard focus into the field.
        var settle: TimeInterval = 0.08
        /// How long the field may take to report focus again.
        var confirmTimeout: TimeInterval = 0.4
        /// Time for the app to read the clipboard before it is restored.
        var restoreDelay: TimeInterval = 0.6
        /// Whether the text box keeps mentions, links and styles that a plain paste would lose (Slack's message box,
        /// a mail or docs app, a web page in a browser).
        var keepsFormatting: (FocusSnapshot?) -> Bool = { KeptFormatting.applies(to: $0) }
        /// How long the app's own copy of what is being replaced may take to land. Generous on purpose: the app
        /// handles ⌘C before the ⌘V behind it, so a copy that lands after Takes stopped waiting would replace the
        /// take, and the app would paste the user's own text back. The wait ends as soon as the copy lands.
        var copyWait: TimeInterval = 1
        /// How much longer a copy that missed `copyWait` is watched for, so the take can be put back over it.
        var lateWait: TimeInterval = 1
    }

    /// `done(.pasted)` once ⌘V was sent to the text box. Any other outcome means nothing was typed anywhere.
    /// The take is then left on the clipboard for the user to paste, except on `.fieldChanged` with
    /// `keepTakeIfFieldChanged` off and on `.cancelled`: those put the user's clipboard back, for a caller that
    /// says nothing was pasted. `cancelled` is asked again right before the keys: a paste called off while it
    /// waits (for a held key to be let go, for the app, for the text box) sends nothing.
    static func paste(
        _ text: String, into target: FocusSnapshot?, replaceAll: Bool, restoreClipboard: Bool,
        keepTakeIfFieldChanged: Bool = true, cancelled: @escaping () -> Bool = { false },
        environment env: Environment = Environment(), done: @escaping (Outcome) -> Void = { _ in }
    ) {
        let pasteboard = env.pasteboard
        // A restore still owed from the last paste goes first, so what is saved here is the user's clipboard
        // and never the last take.
        settleOwedRestore()
        let saved = snapshot(pasteboard)
        // A take written from a formatted draft is Markdown (`FocusSnapshot.formatted`): its plain text has no
        // markers, and the app's own format carries its styles and lines, even before anything is copied.
        // A box that takes Markdown as text (GitHub) gets the take as written.
        let plain = target?.writesMarkdown == true && target?.pastesMarkdownText != true ? Markdown.plain(text) : text
        let own = target?.writesMarkdown == true ? KeptFormatting.formatted(text, copied: nil, target: target) : nil

        /// Puts the take on the clipboard, with `formatted` next to it: the same take in the app's own format.
        func write(formatted: KeptFormatting.Formatted?) {
            pasteboard.clearContents()
            pasteboard.setString(plain, forType: .string)
            switch formatted {
            case .slack(let data): pasteboard.setData(data, forType: ChromiumCustomData.type)
            case .html(let html): pasteboard.setString(html, forType: .html)
            case nil: break
            }
            // The take is only on the clipboard for a moment: ask clipboard-history apps not to keep it (nspasteboard.org).
            if restoreClipboard {
                for marker in ["org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType"] {
                    pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType(marker))
                }
            }
        }
        env.clipboardWillChange()
        write(formatted: own)
        // The clipboard as Takes left it. The old one goes back only while this is still what's there: anything
        // copied since then is the user's.
        var ours = pasteboard.changeCount
        env.clipboardChanged(.take)
        func putBack() {
            guard restore(saved, to: pasteboard, ifCount: ours) else { return }
            env.clipboardChanged(.putBack)
        }
        func callOff() {
            env.note(target, "paste not sent\tcancelled")
            putBack()
            done(.cancelled)
        }
        /// Copies what the paste is about to replace, with the app's own ⌘C, and puts the take back on the
        /// clipboard with the mentions, links and styles it still has marked as they were. True when it kept any,
        /// nil when the copy didn't land in time: the app still has that ⌘C to handle, and a ⌘V sent behind it
        /// would paste what it copies, the user's own text, so no ⌘V may go out.
        /// The wait blocks, like the copy that reads a text box, so nothing else looks at the clipboard meanwhile.
        func keepFormatting() -> Bool? {
            // Something copied since the take went on the clipboard is the user's, and is what ⌘V pastes.
            guard pasteboard.changeCount == ours else { return false }
            env.press(CGKeyCode(kVK_ANSI_C))
            let deadline = Date().addingTimeInterval(env.copyWait)
            while pasteboard.changeCount == ours && Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
            guard pasteboard.changeCount != ours else { return nil }
            // A copy lands one type at a time, the plain text first: give the app's own format a moment to follow.
            let written = Date().addingTimeInterval(0.05)
            let types = KeptFormatting.copiedTypes(for: target)
            while pasteboard.availableType(from: types) == nil && Date() < written { Thread.sleep(forTimeInterval: 0.005) }
            let formatted = KeptFormatting.formatted(text, copied: pasteboard, target: target)
            write(formatted: formatted)
            ours = pasteboard.changeCount
            env.clipboardChanged(.takeAgain)
            return formatted != nil
        }

        /// The app's ⌘C didn't land in time, so nothing is pasted. The copy may still land: it is watched for a
        /// little longer and covered over, with the take, or with the user's clipboard when the caller says nothing
        /// was pasted. Done once that is settled, so the take is on the clipboard by the time the user is told.
        func copyMissed() {
            env.note(target, "paste not sent\tcopy didn't land")
            let before = ours
            func cover() {
                let count = pasteboard.changeCount
                if count != before { ours = count }
                if keepTakeIfFieldChanged {
                    // Only over the late copy, never over something the user copied since: that would be theirs.
                    if count != before { write(formatted: own); ours = pasteboard.changeCount; env.clipboardChanged(.takeAgain) }
                } else {
                    putBack()
                }
                done(.fieldChanged)
            }
            let owed = owe(cover)
            let deadline = Date().addingTimeInterval(env.lateWait)
            func poll() {
                guard isOwed(owed) else { return }
                if pasteboard.changeCount != before || Date() >= deadline { return settleOwedRestore() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.02, execute: poll)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02, execute: poll)
        }

        // Web-based apps can drop the field's focus while the panel had the keyboard, and another app
        // (a macOS shortcut on the same keys, say) can have come forward; put the field back first.
        let boxThere = env.refocus(target)
        let pid = target?.app?.processIdentifier
        waitUntil(timeout: env.frontTimeout, { cancelled() || (env.isFrontmost(pid) && interferingFlags(env.heldModifiers()).isEmpty) }) { _ in
            if cancelled() { return callOff() }
            // Never type ⌘A ⌘V blind into whatever app is in front instead.
            guard env.isFrontmost(pid) else {
                env.note(target, "paste not sent\tapp not in front")
                return done(.couldNotReturn)
            }
            // Let the app settle keyboard focus into the field before it is checked and the keys arrive.
            DispatchQueue.main.asyncAfter(deadline: .now() + env.settle) {
                // Nor into another text box of the same app (another chat), or one whose text changed meanwhile.
                waitUntil(timeout: boxThere ? env.confirmTimeout : 0, { cancelled() || (boxThere && env.confirm(target, replaceAll)) }) { confirmed in
                    // The last moment before the keys. Called off by now, nothing is sent.
                    if cancelled() { return callOff() }
                    guard confirmed else {
                        env.note(target, "paste not sent\t" + (boxThere ? env.verdict() : "text box gone"))
                        if !keepTakeIfFieldChanged { putBack() }
                        return done(.fieldChanged)
                    }
                    // The check can take a moment, and the app must still be in front when the keys go out.
                    guard env.isFrontmost(pid) else {
                        env.note(target, "paste not sent\tapp not in front")
                        return done(.couldNotReturn)
                    }
                    if replaceAll { env.press(CGKeyCode(kVK_ANSI_A)) }
                    // Only text that is being replaced has anything to keep: all of the box, or a selection in it.
                    let replacesText = target.map { !$0.text.isEmpty && (replaceAll || $0.source == .selection) } ?? false
                    var kept = false
                    if replacesText && env.keepsFormatting(target) {
                        guard let copied = keepFormatting() else { return copyMissed() }
                        kept = copied
                    }
                    env.press(CGKeyCode(kVK_ANSI_V))
                    env.note(target, "paste sent\t" + env.verdict() + (kept ? "\tformatting kept" : ""))
                    done(.pasted)
                    guard restoreClipboard else { return }
                    // Give the target app time to read the clipboard before restoring it. Owed until then, so a
                    // read or a paste that starts sooner puts it back first instead of saving the take.
                    let owed = owe(putBack)
                    DispatchQueue.main.asyncAfter(deadline: .now() + env.restoreDelay) {
                        if isOwed(owed) { settleOwedRestore() }
                    }
                }
            }
        }
    }

    // MARK: A restore still owed

    /// The one clipboard restore Takes still has to make: the old clipboard after a paste, once the app has read
    /// the take, or after a ⌘C from the copy fallback that hasn't landed yet. Whoever saves the clipboard next
    /// settles it first, so Takes never saves its own text as the user's clipboard. Main thread only.
    private static var owed: (id: Int, settle: () -> Void)?
    private static var lastOwed = 0

    /// Registers `settle` as owed, after settling what was owed before. The id tells this debt from a later one.
    static func owe(_ settle: @escaping () -> Void) -> Int {
        settleOwedRestore()
        lastOwed += 1
        owed = (lastOwed, settle)
        return lastOwed
    }

    static func isOwed(_ id: Int) -> Bool { owed?.id == id }

    /// Drops a debt that turned out not to be one (no late copy landed).
    static func forget(_ id: Int) {
        if owed?.id == id { owed = nil }
    }

    /// Makes the restore that is owed, now.
    static func settleOwedRestore() {
        guard let debt = owed else { return }
        owed = nil
        debt.settle()
    }

    /// Puts `saved` back on the clipboard, but only while it still holds what Takes left there (`count`): anything
    /// copied since then is the user's, and stays. Returns whether it was put back.
    @discardableResult
    static func restore(_ saved: [NSPasteboardItem], to pasteboard: NSPasteboard, ifCount count: Int) -> Bool {
        guard pasteboard.changeCount == count else { return false }
        pasteboard.clearContents()
        if !saved.isEmpty { pasteboard.writeObjects(saved) }
        return true
    }

    private static func targetIsFrontmost(_ pid: pid_t?) -> Bool {
        guard let pid else { return true }
        return NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    }

    /// Keys still held that would turn ⌘V into another command (⌥⌘V, ⇧⌘V, ⌃⌘V…). ⌘ itself is harmless.
    static func interferingFlags(_ flags: CGEventFlags) -> CGEventFlags {
        flags.intersection([.maskShift, .maskControl, .maskAlternate, .maskSecondaryFn])
    }

    /// The ⌘+key events `press` posts: exactly ⌘, whatever the user is still holding.
    static func commandKeyEvents(_ key: CGKeyCode) -> [CGEvent] {
        // A private source carries no modifier state of its own, so a held ⌃ or ⌥ can't leak in.
        let source = CGEventSource(stateID: .privateState)
        return [true, false].compactMap { down in
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
            event?.flags = .maskCommand
            return event
        }
    }

    /// The events for a key on its own: no ⌘ ⌥ ⌃ ⇧, whatever the user is still holding.
    static func plainKeyEvents(_ key: CGKeyCode) -> [CGEvent] {
        let source = CGEventSource(stateID: .privateState)
        return [true, false].compactMap { down in
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
            if let event { event.flags = event.flags.subtracting([.maskCommand, .maskShift, .maskControl, .maskAlternate]) }
            return event
        }
    }

    /// Sends ⌘+key to the frontmost app. `command: false` sends the key alone (→, to let go of a selection).
    /// `key` is a US key position; with ⌘ it's moved to wherever the user's layout types that letter, so ⌘A
    /// on French AZERTY doesn't arrive as ⌘Q.
    static func press(_ key: CGKeyCode, command: Bool = true) {
        (command ? commandKeyEvents(ShortcutKey.current(key)) : plainKeyEvents(key)).forEach { $0.post(tap: .cghidEventTap) }
    }

    /// Blocks (briefly) until the user has let go of ⇧ ⌃ ⌥, for keys sent while the hotkey may still be held.
    static func waitForModifierRelease(timeout: TimeInterval) {
        let deadline = Date().addingTimeInterval(timeout)
        while !interferingFlags(CGEventSource.flagsState(.combinedSessionState)).isEmpty && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
    }

    /// Polls on the main run loop without blocking it; `then(true)` if `condition` came true in time.
    private static func waitUntil(timeout: TimeInterval, _ condition: @escaping () -> Bool, then: @escaping (Bool) -> Void) {
        let deadline = Date().addingTimeInterval(timeout)
        func poll() {
            if condition() { return then(true) }
            if Date() >= deadline { return then(false) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02, execute: poll)
        }
        poll()
    }

    static func snapshot(_ pasteboard: NSPasteboard) -> [NSPasteboardItem] {
        (pasteboard.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
    }
}
