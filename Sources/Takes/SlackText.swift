import AppKit

/// Slack's message box holds more than characters: a mention is a person, a link has an address, a word can be
/// bold. Takes reads and pastes plain text, so a take pasted as it is turns all of that back into characters.
///
/// Slack keeps the difference on the clipboard, in a format of its own next to the plain text. So a paste into
/// Slack first copies what it is about to replace (`Paster`), finds each mention, link and styled phrase that the
/// take still has word for word, and puts the take on the clipboard in that format with those marked again.
/// Nothing here is logged or kept.
enum SlackText {
    static let bundleID = "com.tinyspeck.slackmacgap"
    /// Slack's own clipboard format: the message as a list of inserts, each with its attributes (a Quill delta).
    static let format = "slack/texty"

    static func applies(to target: FocusSnapshot?) -> Bool { target?.app?.bundleIdentifier == bundleID }

    /// A stretch of the message that is more than its characters, on one line: "@Evan" with who that is,
    /// "the doc" with its address, "today" in bold.
    struct Run {
        let text: String
        /// As Slack wrote them, and given back untouched.
        let attributes: [String: Any]

        /// A mention says who it is by itself, so it is the same person wherever the take names them.
        var isMention: Bool { attributes["slackmention"] != nil }
    }

    /// What goes on the clipboard next to the take's plain text, given the clipboard as Slack's own ⌘C left it.
    /// Nil when Slack copied nothing in its format, or the take kept none of it: then the take is pasted plain.
    static func clipboardData(for take: String, copied pasteboard: NSPasteboard) -> Data? {
        guard let data = pasteboard.data(forType: ChromiumCustomData.type),
            let copied = ChromiumCustomData.decode(data)[format],
            let delta = delta(for: take, keeping: runs(in: copied))
        else { return nil }
        return ChromiumCustomData.encode([format: delta])
    }

    /// The marked stretches of a copied message. Whole-line styles (lists, quotes, code blocks) sit on the line
    /// breaks and are left out: a rewrite doesn't keep the draft's lines.
    static func runs(in delta: String) -> [Run] {
        guard let object = try? JSONSerialization.jsonObject(with: Data(delta.utf8)) as? [String: Any],
            let ops = object["ops"] as? [[String: Any]]
        else { return [] }
        var runs: [Run] = []
        for op in ops {
            guard let insert = op["insert"] as? String, let attributes = op["attributes"] as? [String: Any] else { continue }
            let kept = attributes.filter { !($0.value is NSNull) }
            guard !kept.isEmpty else { continue }
            for line in insert.split(whereSeparator: \.isNewline) {
                let text = line.trimmingCharacters(in: .whitespaces)
                if !text.isEmpty { runs.append(Run(text: text, attributes: kept)) }
            }
        }
        return runs
    }

    /// The take in Slack's format, with every run it still has word for word marked as it was. Nil when it has none.
    ///
    /// A run is looked for as whole words, in any case ("@evan" at the start of a sentence comes back "@Evan").
    /// Runs with the same text are given out in the order they were in the draft, and no more of them than the
    /// draft had, except a mention: every place the take names that person is the mention.
    static func delta(for take: String, keeping runs: [Run]) -> String? {
        let (texts, owners) = lookedFor(runs)
        let kept = KeptRuns.place(texts, in: take)
        guard !kept.isEmpty else { return nil }

        var ops: [[String: Any]] = []
        var position = take.startIndex
        for (range, index) in kept {
            let run = runs[owners[index]]
            if position < range.lowerBound { ops.append(["insert": String(take[position..<range.lowerBound])]) }
            // A mention shows the person's name as Slack has it, whatever case the take wrote it in.
            ops.append(["insert": run.isMention ? run.text : String(take[range]), "attributes": run.attributes])
            position = range.upperBound
        }
        if position < take.endIndex { ops.append(["insert": String(take[position...])]) }
        guard let data = try? JSONSerialization.data(withJSONObject: ["ops": ops]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: Whole messages, with their lines

    /// A copied message as lines, with each line's list, quote or code block and each phrase's style, for the
    /// model to read as Markdown. A mention is its name, as the box shows it, and an emoji its code (":tada:"), as
    /// Slack writes it in the plain text. Nil when the message holds anything else that isn't text (a file).
    static func lines(in delta: String) -> [Markdown.Line]? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(delta.utf8)) as? [String: Any],
            let ops = object["ops"] as? [[String: Any]]
        else { return nil }
        var lines: [Markdown.Line] = []
        var current = Markdown.Line()
        for op in ops {
            let emoji = ((op["insert"] as? [String: Any])?["slackemoji"] as? [String: Any])?["text"] as? String
            guard let insert = op["insert"] as? String ?? emoji else { return nil }
            let attributes = (op["attributes"] as? [String: Any] ?? [:]).filter { !($0.value is NSNull) }
            for (index, part) in insert.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                if index > 0 {
                    // The line break carries the look of the line it ends.
                    current.block = block(attributes)
                    lines.append(current)
                    current = Markdown.Line()
                }
                if !part.isEmpty { current.spans.append(Markdown.Span(text: String(part), style: style(attributes))) }
            }
        }
        if !current.spans.isEmpty { lines.append(current) }
        return lines
    }

    private static func style(_ attributes: [String: Any]) -> RichText.Style {
        func on(_ key: String) -> Bool { (attributes[key] as? Bool) == true }
        var style = RichText.Style(bold: on("bold"), italic: on("italic"), strikethrough: on("strike"), code: on("code"))
        if let link = attributes["link"] as? String, !link.isEmpty { style.link = link }
        return style
    }

    private static func block(_ attributes: [String: Any]) -> Markdown.Block {
        let level = attributes["indent"] as? Int ?? 0
        if let list = attributes["list"] as? String {
            return list == "ordered" ? .ordered(level: level) : .bullet(level: level)
        }
        if attributes["code-block"] != nil { return .code }
        if attributes["blockquote"] != nil { return .quote }
        return .paragraph
    }

    /// Slack's attributes for a style, and for a line's look.
    private static func attributes(_ style: RichText.Style) -> [String: Any] {
        var attributes: [String: Any] = [:]
        if style.bold { attributes["bold"] = true }
        if style.italic { attributes["italic"] = true }
        if style.strikethrough { attributes["strike"] = true }
        if style.code { attributes["code"] = true }
        if let link = style.link { attributes["link"] = link }
        return attributes
    }

    private static func attributes(_ block: Markdown.Block) -> [String: Any] {
        switch block {
        case .paragraph: return [:]
        case .bullet(let level): return level > 0 ? ["list": "bullet", "indent": level] : ["list": "bullet"]
        case .ordered(let level): return level > 0 ? ["list": "ordered", "indent": level] : ["list": "ordered"]
        case .quote: return ["blockquote": true]
        case .code: return ["code-block": true]
        }
    }

    /// A take written in Markdown, in Slack's format: its own styles and lines, and every mention, link or styled
    /// phrase of the draft it still has word for word marked as it was. Nil when it has none of these.
    static func delta(for lines: [Markdown.Line], keeping runs: [Run]) -> String? {
        let plain = Markdown.plainText(lines)
        let (texts, owners) = lookedFor(runs)
        let kept = KeptRuns.place(texts, in: plain).map { (range: $0.range, index: owners[$0.index]) }
        guard Markdown.isFormatted(lines) || !kept.isEmpty else { return nil }

        var ops: [[String: Any]] = []
        func add(_ text: String, _ attributes: [String: Any]) {
            ops.append(attributes.isEmpty ? ["insert": text] : ["insert": text, "attributes": attributes])
        }
        let pieced = KeptRuns.overlay(lines, kept: kept, in: plain)
        for (number, line) in lines.enumerated() {
            for piece in pieced[number] {
                var marks = attributes(piece.span.style)
                if let run = piece.run.map({ runs[$0] }) {
                    marks.merge(run.attributes) { $1 }
                    if run.isMention {
                        // The mention is written once, as Slack names the person, over all of its pieces.
                        if piece.first { add(run.text, marks) }
                        continue
                    }
                }
                add(piece.span.text, marks)
            }
            let look = attributes(line.block)
            if number < lines.count - 1 || !look.isEmpty { add("\n", look) }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: ["ops": ops]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// What to look for in the take, and which run each one stands for. A mention of a full name ("@Moshe Levi")
    /// is also looked for by the first name alone ("@Moshe"), the way a rewrite often shortens it, as long as no
    /// other person in the draft has that first name.
    static func lookedFor(_ runs: [Run]) -> (texts: [(text: String, repeats: Bool)], owners: [Int]) {
        var texts = runs.map { (text: $0.text, repeats: $0.isMention) }
        var owners = Array(runs.indices)
        func firstName(_ run: Run) -> String? {
            guard run.isMention else { return nil }
            let words = run.text.split(whereSeparator: \.isWhitespace)
            guard words.count > 1, let first = words.first, first.count > 1 else { return nil }
            return first.lowercased()
        }
        // Each person once, by full name: the same person mentioned twice is still one person.
        var people: [String: Int] = [:]
        for (index, run) in runs.enumerated() where run.isMention && people[run.text.lowercased()] == nil {
            people[run.text.lowercased()] = index
        }
        for index in people.values.sorted() {
            guard let first = firstName(runs[index]),
                people.values.filter({ firstName(runs[$0]) == first }).count == 1,
                people[first] == nil, !texts.contains(where: { $0.text.lowercased() == first })
            else { continue }
            texts.append((text: String(runs[index].text.split(whereSeparator: \.isWhitespace)[0]), repeats: true))
            owners.append(index)
        }
        return (texts, owners)
    }
}

/// Finds where a take still has, word for word, the marked stretches of the draft it replaces: a mention, a link,
/// a bold phrase. Shared by `SlackText` and `RichText`.
enum KeptRuns {
    /// Each place in `take` that keeps one of `runs`, in the order they come in the take, with the run's index.
    ///
    /// A run is looked for as whole words, in any case ("@evan" at the start of a sentence comes back "@Evan").
    /// Runs with the same text are given out in the order they were in the draft, and no more of them than the
    /// draft had, except one that `repeats`: then every place the take has it is that run.
    static func place(_ runs: [(text: String, repeats: Bool)], in take: String) -> [(range: Range<String.Index>, index: Int)] {
        var groups: [String: [Int]] = [:]
        var texts: [String] = []
        for (index, run) in runs.enumerated() {
            let key = run.text.lowercased()
            if groups[key] == nil { texts.append(key) }
            groups[key, default: []].append(index)
        }
        // Longest first, so "the launch doc" is matched before a "doc" inside it.
        let longestFirst = texts.enumerated().sorted { ($1.element.count, $0.offset) < ($0.element.count, $1.offset) }.map(\.element)

        var kept: [(range: Range<String.Index>, index: Int)] = []
        for text in longestFirst {
            guard let group = groups[text], let last = group.last else { continue }
            var next = 0
            for range in occurrences(of: text, in: take) where !kept.contains(where: { $0.range.overlaps(range) }) {
                guard next < group.count || runs[last].repeats else { break }
                kept.append((range, next < group.count ? group[next] : last))
                next += 1
            }
        }
        return kept.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// A piece of a line, cut where a kept run starts or ends, with the run it is in.
    struct Piece {
        var span: Markdown.Span
        var run: Int?
        /// Whether the run starts with this piece.
        var first: Bool
    }

    /// Each line's spans, cut where a kept run (a range of `plain`, the lines joined by line breaks) starts or ends.
    static func overlay(_ lines: [Markdown.Line], kept: [(range: Range<String.Index>, index: Int)], in plain: String) -> [[Piece]] {
        let marks = kept.map {
            (start: plain.distance(from: plain.startIndex, to: $0.range.lowerBound),
             end: plain.distance(from: plain.startIndex, to: $0.range.upperBound), index: $0.index)
        }
        var offset = 0
        var pieced: [[Piece]] = []
        for line in lines {
            var pieces: [Piece] = []
            for span in line.spans {
                let characters = Array(span.text)
                let start = offset
                let end = offset + characters.count
                var cuts: Set<Int> = [start, end]
                for mark in marks {
                    if mark.start > start && mark.start < end { cuts.insert(mark.start) }
                    if mark.end > start && mark.end < end { cuts.insert(mark.end) }
                }
                let sorted = cuts.sorted()
                for (from, to) in zip(sorted, sorted.dropFirst()) {
                    let mark = marks.first { $0.start <= from && to <= $0.end }
                    let text = String(characters[(from - start)..<(to - start)])
                    pieces.append(Piece(span: Markdown.Span(text: text, style: span.style), run: mark?.index, first: mark?.start == from))
                }
                offset = end
            }
            pieced.append(pieces)
            // The line break.
            offset += 1
        }
        return pieced
    }

    /// Where `text` is in `take` as whole words: not inside a longer word, name or address.
    private static func occurrences(of text: String, in take: String) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = []
        var from = take.startIndex
        while from < take.endIndex, let range = take.range(of: text, options: .caseInsensitive, range: from..<take.endIndex),
            !range.isEmpty
        {
            let before = range.lowerBound > take.startIndex ? take[take.index(before: range.lowerBound)] : nil
            let after = range.upperBound < take.endIndex ? take[range.upperBound] : nil
            if joins(before) || joins(after) {
                from = take.index(after: range.lowerBound)
            } else {
                found.append(range)
                from = range.upperBound
            }
        }
        return found
    }

    /// Whether a character next to a match makes it part of a longer word. Scripts written without spaces
    /// between words (Chinese, Japanese, Thai) never do: there a word's neighbours are always letters.
    private static func joins(_ character: Character?) -> Bool {
        guard let character, character.isLetter || character.isNumber || character == "_" else { return false }
        guard let scalar = character.unicodeScalars.first?.value else { return false }
        let unspaced: [ClosedRange<UInt32>] = [0x0E00...0x0EFF, 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x3FFFF]
        return !unspaced.contains { $0.contains(scalar) }
    }
}

/// The one pasteboard type a Chromium app (Slack, Chrome, anything built on Electron) keeps its pages' own
/// clipboard formats in: a map from each format's name to its text.
///
/// The layout is Chromium's "pickle": the payload's size, then how many entries, then for each entry its name and
/// its text. A string is its length in UTF-16 units and then the units, padded to four bytes. Every number is a
/// little-endian 32-bit integer.
enum ChromiumCustomData {
    static let type = NSPasteboard.PasteboardType("org.chromium.web-custom-data")

    /// The formats in `data`, by name. Empty when it isn't laid out as expected.
    static func decode(_ data: Data) -> [String: String] {
        let bytes = [UInt8](data)
        var offset = 0
        func number() -> Int? {
            guard offset + 4 <= bytes.count else { return nil }
            defer { offset += 4 }
            return Int(bytes[offset]) | Int(bytes[offset + 1]) << 8 | Int(bytes[offset + 2]) << 16 | Int(bytes[offset + 3]) << 24
        }
        func string() -> String? {
            guard let units = number(), units >= 0, offset + units * 2 <= bytes.count else { return nil }
            let text = String(decoding: (0..<units).map { UInt16(bytes[offset + $0 * 2]) | UInt16(bytes[offset + $0 * 2 + 1]) << 8 }, as: UTF16.self)
            offset += (units * 2 + 3) / 4 * 4
            return text
        }
        guard let size = number(), size <= bytes.count - 4, let count = number() else { return [:] }
        var entries: [String: String] = [:]
        for _ in 0..<count {
            guard let name = string(), let text = string() else { return [:] }
            entries[name] = text
        }
        return entries
    }

    static func encode(_ entries: [String: String]) -> Data {
        func number(_ value: Int) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
        func string(_ text: String) -> [UInt8] {
            let units = Array(text.utf16)
            var bytes = number(units.count) + units.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)] }
            while bytes.count % 4 != 0 { bytes.append(0) }
            return bytes
        }
        var payload = number(entries.count)
        for (name, text) in entries.sorted(by: { $0.key < $1.key }) { payload += string(name) + string(text) }
        return Data(number(payload.count) + payload)
    }
}
