import AppKit

/// A draft's formatting (bold, italic, strikethrough, code, links, lists, quotes, code blocks) written as Markdown,
/// so the model can read it and keep it, and read back from a take, so it can be pasted formatted again.
///
/// Only a small dialect is written: `**bold**`, `_italic_`, `~~struck~~`, `` `code` ``, `[text](address)`, `- ` and
/// `1. ` list items (two spaces in per level), `> ` quotes and ``` fences. Reading also takes what a model may
/// write for the same things (`*italic*`, `__bold__`, `* ` items), and only markers that open and close on one line.
enum Markdown {
    typealias Style = RichText.Style

    struct Span: Equatable {
        var text: String
        var style: Style
    }

    enum Block: Equatable {
        case paragraph
        case bullet(level: Int)
        case ordered(level: Int)
        case quote
        case code
    }

    struct Line: Equatable {
        var block: Block
        var spans: [Span]

        init(_ block: Block = .paragraph, _ spans: [Span] = []) {
            self.block = block
            self.spans = spans
        }

        var text: String { spans.map(\.text).joined() }
    }

    /// Whether any line has a look beyond plain text.
    static func isFormatted(_ lines: [Line]) -> Bool {
        lines.contains { $0.block != .paragraph || $0.spans.contains { !$0.style.isPlain } }
    }

    /// The lines' text alone, one line each: what a plain paste writes, and what the box shows as characters.
    static func plainText(_ lines: [Line]) -> String { lines.map(\.text).joined(separator: "\n") }

    // MARK: Writing

    static func write(_ lines: [Line]) -> String {
        var out: [String] = []
        var inCode = false
        var number: [Int: Int] = [:]
        for line in lines {
            if line.block == .code {
                if !inCode { out.append("```"); inCode = true }
                out.append(line.text)
                continue
            }
            if inCode { out.append("```"); inCode = false }
            let inline = write(merged(line.spans))
            switch line.block {
            case .paragraph:
                number = [:]
                out.append(inline)
            case .bullet(let level):
                number = number.filter { $0.key < level }
                out.append(String(repeating: "  ", count: level) + "- " + inline)
            case .ordered(let level):
                number = number.filter { $0.key <= level }
                let next = (number[level] ?? 0) + 1
                number[level] = next
                out.append(String(repeating: "  ", count: level) + "\(next). " + inline)
            case .quote:
                number = [:]
                out.append("> " + inline)
            case .code:
                break
            }
        }
        if inCode { out.append("```") }
        return out.joined(separator: "\n")
    }

    /// Neighbours with the same look as one span, so "the launch doc" split by a color is one link.
    static func merged(_ spans: [Span]) -> [Span] {
        var merged: [Span] = []
        for span in spans where !span.text.isEmpty {
            if let last = merged.last, last.style == span.style {
                merged[merged.count - 1].text += span.text
            } else {
                merged.append(span)
            }
        }
        return merged
    }

    private static func write(_ spans: [Span]) -> String {
        var out = ""
        for span in spans {
            // Markers hug the words: "**bold** " and never "**bold **".
            let leading = span.text.prefix { $0.isWhitespace }
            let trailing = span.text.dropFirst(leading.count).reversed().prefix { $0.isWhitespace }
            let core = String(span.text.dropFirst(leading.count).dropLast(trailing.count))
            guard !core.isEmpty else { out += span.text; continue }
            var marked = core
            let style = span.style
            if style.code { marked = "`\(marked)`" }
            if style.strikethrough { marked = "~~\(marked)~~" }
            if style.italic { marked = "_\(marked)_" }
            if style.bold { marked = "**\(marked)**" }
            if let link = style.link { marked = "[\(marked)](\(link))" }
            out += String(leading) + marked + String(trailing.reversed())
        }
        return out
    }

    // MARK: Reading

    static func parse(_ text: String) -> [Line] {
        var lines: [Line] = []
        var inCode = false
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                inCode.toggle()
                continue
            }
            if inCode {
                lines.append(Line(.code, [Span(text: line, style: Style())]))
                continue
            }
            let (block, rest) = blockPrefix(line)
            lines.append(Line(block, parseInline(rest)))
        }
        return lines
    }

    /// The line's list or quote marker, and the rest of the line.
    private static func blockPrefix(_ line: String) -> (Block, Substring) {
        let indent = line.prefix { $0 == " " || $0 == "\t" }
        let level = min(indent.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) } / 2, 8)
        let rest = line.dropFirst(indent.count)
        for marker in ["- ", "* ", "• ", "+ "] where rest.hasPrefix(marker) {
            return (.bullet(level: level), rest.dropFirst(marker.count))
        }
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        if !digits.isEmpty, digits.count <= 3 {
            let after = rest.dropFirst(digits.count)
            if after.hasPrefix(". ") || after.hasPrefix(") ") { return (.ordered(level: level), after.dropFirst(2)) }
        }
        if indent.isEmpty, rest.hasPrefix(">") {
            let quoted = rest.dropFirst()
            return (.quote, quoted.hasPrefix(" ") ? quoted.dropFirst() : quoted)
        }
        return (.paragraph, Substring(line))
    }

    static func parseInline(_ text: Substring, _ style: Style = Style()) -> [Span] {
        var spans: [Span] = []
        var plain = ""
        func flush() {
            if !plain.isEmpty { spans.append(Span(text: plain, style: style)) }
            plain = ""
        }
        var index = text.startIndex
        while index < text.endIndex {
            let rest = text[index...]
            let character = text[index]
            // A backslash keeps the next character as it is.
            if character == "\\", let next = rest.dropFirst().first, "\\`*_~[]()#>-".contains(next) {
                plain.append(next)
                index = text.index(index, offsetBy: 2)
                continue
            }
            if character == "`", let close = rest.dropFirst().firstIndex(of: "`"), close > text.index(after: index) {
                flush()
                var code = style
                code.code = true
                spans.append(Span(text: String(text[text.index(after: index)..<close]), style: code))
                index = text.index(after: close)
                continue
            }
            if character == "[", let link = linkAt(rest) {
                flush()
                var linked = style
                linked.link = link.address
                spans += parseInline(link.label, linked)
                index = link.end
                continue
            }
            if let found = emphasis(at: rest), let close = closing(found.marker, in: rest, of: text) {
                flush()
                var inner = style
                found.apply(&inner)
                spans += parseInline(text[text.index(index, offsetBy: found.marker.count)..<close], inner)
                index = text.index(close, offsetBy: found.marker.count)
                continue
            }
            plain.append(character)
            index = text.index(after: index)
        }
        flush()
        return merged(spans)
    }

    /// The emphasis marker that opens at the start of `text`, if any, and what it does.
    private static func emphasis(at text: Substring) -> (marker: String, apply: (inout Style) -> Void)? {
        let markers: [(String, (inout Style) -> Void)] = [
            ("**", { $0.bold = true }), ("__", { $0.bold = true }), ("~~", { $0.strikethrough = true }),
            ("*", { $0.italic = true }), ("_", { $0.italic = true }),
        ]
        for (marker, apply) in markers where text.hasPrefix(marker) {
            // An opening marker is followed by a word, not a space: "2 * 3" is arithmetic.
            guard let after = text.dropFirst(marker.count).first, !after.isWhitespace else { return nil }
            return (marker, apply)
        }
        return nil
    }

    /// Where `marker`, opening at the start of `text`, closes on the same line. An underscore only opens and closes
    /// at a word's edge, so snake_case_names stay as they are.
    private static func closing(_ marker: String, in text: Substring, of whole: Substring) -> String.Index? {
        let open = text.startIndex
        if marker.hasPrefix("_"), open > whole.startIndex, isWordCharacter(whole[whole.index(before: open)]) { return nil }
        var search = text.index(open, offsetBy: marker.count)
        while let found = text[search...].range(of: marker) {
            let before = text[text.index(before: found.lowerBound)]
            let after = found.upperBound < text.endIndex ? text[found.upperBound] : nil
            let edge = !marker.hasPrefix("_") || !(after.map(isWordCharacter) ?? false)
            // "**bold**" closes on "**", not on the first "*" of it.
            let single = marker.count == 1 && (after.map { String($0) == marker } ?? false)
            if !before.isWhitespace, edge, !single, found.lowerBound > text.index(open, offsetBy: marker.count) {
                return found.lowerBound
            }
            search = found.upperBound
            if single, search < text.endIndex { search = text.index(after: search) }
        }
        return nil
    }

    private static func isWordCharacter(_ character: Character) -> Bool { character.isLetter || character.isNumber }

    /// `[label](address)` at the start of `text`.
    private static func linkAt(_ text: Substring) -> (label: Substring, address: String, end: String.Index)? {
        guard let middle = text.range(of: "](") else { return nil }
        let label = text[text.index(after: text.startIndex)..<middle.lowerBound]
        guard !label.isEmpty, !label.contains("\n") else { return nil }
        guard let close = text[middle.upperBound...].firstIndex(of: ")") else { return nil }
        let address = text[middle.upperBound..<close].trimmingCharacters(in: .whitespaces)
        guard !address.isEmpty, !address.contains(" ") else { return nil }
        return (label, address, text.index(after: close))
    }

    // MARK: Plain text and display

    /// A take as plain text, for an app that can't hold formatting: markers gone, list items as "•" or "1.".
    static func plain(_ markdown: String) -> String {
        var number: [Int: Int] = [:]
        return parse(markdown).map { line in
            switch line.block {
            case .bullet(let level):
                number = number.filter { $0.key < level }
                return String(repeating: "    ", count: level) + "• " + line.text
            case .ordered(let level):
                number = number.filter { $0.key <= level }
                let next = (number[level] ?? 0) + 1
                number[level] = next
                return String(repeating: "    ", count: level) + "\(next). " + line.text
            case .quote:
                number = [:]
                return "> " + line.text
            case .paragraph, .code:
                number = [:]
                return line.text
            }
        }.joined(separator: "\n")
    }

    /// A take as the panel shows it: styled, with its list markers.
    static func attributed(_ markdown: String) -> AttributedString {
        var out = AttributedString()
        var number: [Int: Int] = [:]
        for (index, line) in parse(markdown).enumerated() {
            if index > 0 { out += AttributedString("\n") }
            switch line.block {
            case .bullet(let level):
                number = number.filter { $0.key < level }
                out += AttributedString(String(repeating: "    ", count: level) + "•  ")
            case .ordered(let level):
                number = number.filter { $0.key <= level }
                let next = (number[level] ?? 0) + 1
                number[level] = next
                out += AttributedString(String(repeating: "    ", count: level) + "\(next).  ")
            case .quote:
                number = [:]
                out += AttributedString("│ ")
            case .paragraph, .code:
                number = [:]
            }
            for span in line.spans {
                var piece = AttributedString(span.text)
                var intent: InlinePresentationIntent = []
                if span.style.bold { intent.insert(.stronglyEmphasized) }
                if span.style.italic { intent.insert(.emphasized) }
                if span.style.code || line.block == .code { intent.insert(.code) }
                if span.style.strikethrough { intent.insert(.strikethrough) }
                if !intent.isEmpty { piece.inlinePresentationIntent = intent }
                if let link = span.style.link, let url = URL(string: link) { piece.link = url }
                out += piece
            }
        }
        return out
    }
}
