import AppKit
import XCTest

@testable import Takes

/// Paste lab: a dev-only helper, not committed. Run with `PASTELAB=1 swift test --filter PasteLabTests`.
/// It watches the clipboard for text commands that start with "PASTELAB:" and answers on the clipboard:
///   PASTELAB:ping              → "PASTELAB:pong"
///   PASTELAB:put <variant>     → puts the sample take on the clipboard in one form (see `put`)
///   PASTELAB:arm <label>       → records the next copy (types, HTML/RTF/Slack data, what Takes reads from it)
///   PASTELAB:quit              → stops
/// The same commands, without "PASTELAB:", also come from the file ~/personal/pastelab/cmd (one per write). Those
/// answer in ~/personal/pastelab/answer instead, and leave the user's clipboard as it was: `put` puts it back after
/// `holdSeconds`, and an armed copy puts it back right after it is recorded.
/// Records go to ~/personal/pastelab/log.md. Only armed copies are recorded.
final class PasteLabTests: XCTestCase {
    static let take = """
        Quick update on the **launch**:
        - Draft is in [the doc](https://example.com/doc)
        - Review is *Thursday*
        1. Fix the `login` bug
        2. Ship it
        Thanks!
        """

    /// Every case an app might hold, written by hand (not by Takes), to learn what each app accepts on paste and
    /// what its own copy of it looks like.
    static let fullHTML = """
        <meta charset="utf-8"><h1>Heading one</h1><h2>Heading two</h2><h3>Heading three</h3>\
        <p>Plain, <b>bold</b>, <i>italic</i>, <u>underline</u>, <s>strike</s>, <code>inline code</code>, \
        <b><i>bold italic</i></b>, <a href="https://example.com/doc">a link</a>, <a href="https://example.com/b"><b>a bold link</b></a>.</p>\
        <ul><li>Bullet one</li><li>Bullet two<ul><li>Nested bullet</li></ul></li></ul>\
        <ol><li>Number one</li><li>Number two<ol><li>Nested number</li></ol></li></ol>\
        <ul><li><input type="checkbox" checked> Done task</li><li><input type="checkbox"> Open task</li></ul>\
        <blockquote>A quoted line</blockquote>\
        <pre><code>let code = "block"\nprint(code)</code></pre>\
        <p>Emoji 🎉 and a line<br>with a soft break.</p><hr><p>After the rule.</p>
        """

    static let fullMarkdown = """
        # Heading one
        ## Heading two
        Plain, **bold**, *italic*, ~~strike~~, `inline code`, ***bold italic***, [a link](https://example.com/doc).
        - Bullet one
        - Bullet two
          - Nested bullet
        1. Number one
        2. Number two
        - [x] Done task
        - [ ] Open task
        > A quoted line
        ```
        let code = "block"
        ```
        Emoji 🎉
        """

    let pasteboard = NSPasteboard.general
    var ours = -1
    var armed: String?
    /// The user's clipboard, to put back after a command from the file.
    var saved: [NSPasteboardItem]?
    var restoreAt: Date?
    var fromFile = false
    let holdSeconds: TimeInterval = 8
    let commandURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("personal/pastelab/cmd")
    let answerURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("personal/pastelab/answer")
    let logURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("personal/pastelab/log.md")

    func testPasteLab() throws {
        guard ProcessInfo.processInfo.environment["PASTELAB"] == "1" else { throw XCTSkip("PASTELAB not set") }
        try FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        log("\n## Session \(Date())\n")
        var last = pasteboard.changeCount
        let end = Date().addingTimeInterval(12 * 60 * 60)
        while Date() < end {
            Thread.sleep(forTimeInterval: 0.1)
            if let at = restoreAt, Date() >= at {
                putBack()
                last = pasteboard.changeCount
            }
            if let command = try? String(contentsOf: commandURL, encoding: .utf8) {
                try? FileManager.default.removeItem(at: commandURL)
                let line = command.trimmingCharacters(in: .whitespacesAndNewlines)
                if !line.isEmpty {
                    if saved == nil { saved = Paster.snapshot(pasteboard) }
                    fromFile = true
                    let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
                    let argument = parts.count > 1 ? parts[1] : ""
                    switch parts[0] {
                    case "ping": fileAnswer("pong"); putBack()
                    case "put":
                        put(argument)
                        restoreAt = Date().addingTimeInterval(holdSeconds)
                        fileAnswer("put \(argument) until \(restoreAt!)")
                    case "arm": armed = argument; fileAnswer("armed \(argument)")
                    case "restore": putBack(); fileAnswer("restored")
                    case "putpaste":
                        // putpaste <variant> <bundle id>: puts the sample, pastes it with the app's own Paste item,
                        // and puts the user's clipboard back two seconds later.
                        let words = argument.split(separator: " ").map(String.init)
                        guard words.count == 2 else { fileAnswer("error putpaste needs variant and bundle id"); break }
                        put(words[0])
                        Thread.sleep(forTimeInterval: 0.2)
                        let ok = pressMenu(bundleID: words[1], key: "V")
                        restoreAt = Date().addingTimeInterval(2)
                        fileAnswer("putpaste \(argument): \(ok ? "pasted" : "paste item not found") trusted=\(AXIsProcessTrusted())")
                        ours = pasteboard.changeCount
                    case "menu":
                        // menu <bundle id> <key>: presses the app's own menu item for ⌘<key> (V paste, C copy,
                        // A select all), through accessibility, so the app needn't be in front.
                        let words = argument.split(separator: " ").map(String.init)
                        let ok = words.count == 2 && pressMenu(bundleID: words[0], key: words[1])
                        fileAnswer("menu \(argument): \(ok ? "pressed" : "not found") trusted=\(AXIsProcessTrusted())")
                        if words.last?.uppercased() != "C" { last = pasteboard.changeCount; continue }
                    case "quit": putBack(); fileAnswer("bye"); return
                    default: fileAnswer("error unknown command \(line)"); putBack()
                    }
                    last = pasteboard.changeCount
                    if parts[0] == "put" { ours = last }
                }
            }
            let count = pasteboard.changeCount
            guard count != last else { continue }
            last = count
            guard count != ours else { continue }
            let text = pasteboard.string(forType: .string) ?? ""
            if text.hasPrefix("PASTELAB:") {
                let parts = text.dropFirst("PASTELAB:".count).split(separator: " ", maxSplits: 1).map(String.init)
                let command = parts.first ?? ""
                let argument = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                switch command {
                case "ping": answer("PASTELAB:pong")
                case "put": put(argument)
                case "arm": armed = argument; answer("PASTELAB:armed \(argument)")
                case "quit": answer("PASTELAB:bye"); return
                case "pong", "armed", "recorded", "bye", "error": break
                default: answer("PASTELAB:error unknown command \(command)")
                }
                last = pasteboard.changeCount
            } else if let label = armed {
                // Give a copy's later types a moment to land.
                Thread.sleep(forTimeInterval: 0.3)
                armed = nil
                let summary = record(label)
                if fromFile {
                    fileAnswer(summary)
                    putBack(afterCopy: true)
                } else {
                    answer(summary)
                }
                last = pasteboard.changeCount
            }
        }
    }

    /// Puts the user's clipboard back, as saved before the first command from the file.
    /// Only over the lab's own clipboard: anything the user copied since stays (`afterCopy` is the armed copy).
    func putBack(afterCopy: Bool = false) {
        restoreAt = nil
        fromFile = false
        guard let items = saved else { return }
        saved = nil
        guard afterCopy || pasteboard.changeCount == ours else { return }
        pasteboard.clearContents()
        if !items.isEmpty { pasteboard.writeObjects(items) }
        ours = pasteboard.changeCount
    }

    /// Presses the first menu item of the app whose shortcut is ⌘`key`, whatever the menu's language.
    func pressMenu(bundleID: String, key: String) -> Bool {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return false }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        func children(_ element: AXUIElement) -> [AXUIElement] {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success else { return [] }
            return value as? [AXUIElement] ?? []
        }
        func string(_ element: AXUIElement, _ attribute: String) -> String? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
            return value as? String
        }
        func modifiers(_ element: AXUIElement) -> Int {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXMenuItemCmdModifiersAttribute as CFString, &value) == .success else { return -1 }
            return (value as? Int) ?? -1
        }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root, kAXMenuBarAttribute as CFString, &value) == .success, let bar = value else { return false }
        var queue = children(bar as! AXUIElement)
        var seen = 0
        while !queue.isEmpty && seen < 3000 {
            let element = queue.removeFirst()
            seen += 1
            if string(element, kAXMenuItemCmdCharAttribute)?.uppercased() == key.uppercased(), modifiers(element) == 0 {
                return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
            }
            queue += children(element)
        }
        return false
    }

    func fileAnswer(_ text: String) {
        try? Data((text + "\n").utf8).write(to: answerURL)
    }

    func answer(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        ours = pasteboard.changeCount
    }

    func log(_ text: String) {
        let data = Data((text + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: logURL)
        }
    }

    /// The copy now on the clipboard, written to the log. Returns a one-line summary for the clipboard.
    func record(_ label: String) -> String {
        let types = pasteboard.types ?? []
        var out = "### \(label) (\(Date()))\n\nTypes:\n"
        for type in types {
            out += "- \(type.rawValue): \(pasteboard.data(forType: type)?.count ?? 0) bytes\n"
        }
        if let html = pasteboard.string(forType: .html) {
            out += "\nHTML (first 6000):\n```html\n\(html.prefix(6000))\n```\n"
        }
        if let rtf = pasteboard.data(forType: .rtf), let text = NSAttributedString(rtf: rtf, documentAttributes: nil) {
            var fonts: Set<String> = []
            text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, _, _ in
                if let font = value as? NSFont { fonts.insert("\(font.fontName) \(font.pointSize)") }
            }
            out += "\nRTF fonts: \(fonts.sorted().joined(separator: ", "))\n"
            out += "\nRTF as Takes reads it:\n```\n\(Markdown.write(RichText.lines(text)))\n```\n"
        }
        if let data = pasteboard.data(forType: ChromiumCustomData.type) {
            let entries = ChromiumCustomData.decode(data)
            out += "\nChromium custom data keys: \(entries.keys.sorted().joined(separator: ", "))\n"
            if let delta = entries[SlackText.format] { out += "\nSlack delta (first 6000):\n```json\n\(delta.prefix(6000))\n```\n" }
        }
        let lines = FormattedDraft.lines(copied: pasteboard)
        let markdown = lines.map { Markdown.write($0) } ?? "(nothing)"
        out += "\nWhat Takes reads (FormattedDraft): formatted=\(lines.map { Markdown.isFormatted($0) } ?? false)\n```\n\(markdown)\n```\n"
        out += "\nPlain string:\n```\n\(pasteboard.string(forType: .string)?.prefix(2000) ?? "(none)")\n```\n"
        log(out)
        let shortTypes = types.map(\.rawValue).joined(separator: ",")
        return "PASTELAB:recorded \(label)\ntypes=\(shortTypes)\nformatted=\(lines.map { Markdown.isFormatted($0) } ?? false)\n\(markdown)"
    }

    /// Puts the sample take on the clipboard in one form:
    ///   takes-html    what Takes pastes today outside Slack: plain text + HTML
    ///   html-font     the same HTML wrapped in the system font, 13 px
    ///   html-rtf      plain + HTML + RTF made from that HTML
    ///   html-rtf-sys  plain + HTML + RTF in the system font (bold, italic and code kept)
    ///   markdown-text the Markdown itself as plain text, nothing else
    ///   slack         what Takes pastes in Slack: plain text + Slack's format
    ///   all           plain + HTML + RTF (system font) + Slack's format
    func put(_ variant: String) {
        let lines = Markdown.parse(Self.take)
        let plain = Markdown.plain(Self.take)
        guard let html = RichText.html(for: lines, keeping: []) else { return answer("PASTELAB:error no html") }
        let wrapped = html.replacingOccurrences(of: "<meta charset=\"utf-8\">", with: "<meta charset=\"utf-8\"><div style=\"font-family: -apple-system, Helvetica, sans-serif; font-size: 13px\">") + "</div>"
        let slack = SlackText.delta(for: lines, keeping: []).map { ChromiumCustomData.encode([SlackText.format: $0]) }
        let items: [(NSPasteboard.PasteboardType, Data)]
        switch variant {
        case "takes-html": items = [(.string, Data(plain.utf8)), (.html, Data(html.utf8))]
        case "html-font": items = [(.string, Data(plain.utf8)), (.html, Data(wrapped.utf8))]
        case "html-rtf": items = [(.string, Data(plain.utf8)), (.html, Data(html.utf8)), (.rtf, rtf(html, systemFont: false))]
        case "html-rtf-sys": items = [(.string, Data(plain.utf8)), (.html, Data(html.utf8)), (.rtf, rtf(html, systemFont: true))]
        case "markdown-text": items = [(.string, Data(Self.take.utf8))]
        case "slack": items = [(.string, Data(plain.utf8))] + (slack.map { [(ChromiumCustomData.type, $0)] } ?? [])
        case "full-html":
            let full = Self.fullHTML
            items = [(.string, Data(full.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression).utf8)), (.html, Data(full.utf8))]
        case "full-rtf":
            let full = Self.fullHTML
            items = [(.string, Data(full.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression).utf8)), (.html, Data(full.utf8)),
                     (.rtf, rtf(full, systemFont: true))]
        case "full-markdown":
            items = [(.string, Data(Self.fullMarkdown.utf8))]
        case "all":
            items = [(.string, Data(plain.utf8)), (.html, Data(html.utf8)), (.rtf, rtf(html, systemFont: true))]
                + (slack.map { [(ChromiumCustomData.type, $0)] } ?? [])
        default: return answer("PASTELAB:error unknown variant \(variant)")
        }
        pasteboard.clearContents()
        for (type, data) in items { pasteboard.setData(data, forType: type) }
        ours = pasteboard.changeCount
        log("- put \(variant) at \(Date())")
    }

    func rtf(_ html: String, systemFont: Bool) -> Data {
        guard let text = try? NSMutableAttributedString(
            data: Data(html.utf8),
            options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue],
            documentAttributes: nil)
        else { return Data() }
        if systemFont {
            let manager = NSFontManager.shared
            text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in
                guard let font = value as? NSFont else { return }
                let traits = font.fontDescriptor.symbolicTraits
                var replacement = traits.contains(.monoSpace)
                    ? NSFont.monospacedSystemFont(ofSize: 12, weight: .regular) : NSFont.systemFont(ofSize: 13)
                if traits.contains(.bold) { replacement = manager.convert(replacement, toHaveTrait: .boldFontMask) }
                if traits.contains(.italic) { replacement = manager.convert(replacement, toHaveTrait: .italicFontMask) }
                text.addAttribute(.font, value: replacement, range: range)
            }
        }
        return text.rtf(from: NSRange(location: 0, length: text.length), documentAttributes: [:]) ?? Data()
    }
}
