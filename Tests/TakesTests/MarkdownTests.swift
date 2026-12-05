import AppKit
import XCTest

@testable import Takes

/// A draft read with its formatting goes to the model as Markdown, and a take written in Markdown is pasted back
/// formatted: as Slack's own format in Slack, as HTML elsewhere, and as plain text where nothing else fits.
final class MarkdownTests: XCTestCase {
    private typealias Style = RichText.Style
    private typealias Line = Markdown.Line
    private typealias Span = Markdown.Span

    private func span(_ text: String, _ style: Style = Style()) -> Span { Span(text: text, style: style) }

    // The message from the report: two lines, a blank line, three bullets that start in bold (one with code), and a question.
    private let message: [Line] = [
        Line(.paragraph, [Span(text: "jc works on my machine", style: Style())]),
        Line(.paragraph, [Span(text: "just asked claude to check the last results", style: Style())]),
        Line(.paragraph, []),
        Line(.bullet(level: 0), [Span(text: "PHLab06 is the one to check.", style: Style(bold: true)), Span(text: " It's the only lab left.", style: Style())]),
        Line(.bullet(level: 0), [Span(text: "Two crawls failed.", style: Style(bold: true)), Span(text: " Both succeeded later.", style: Style())]),
        Line(.bullet(level: 0), [
            Span(text: "PHLab12's machine is named", style: Style(bold: true)), Span(text: " ", style: Style()),
            Span(text: "PHLab14-PS5LBEL", style: Style(code: true)), Span(text: ". The mapping says so.", style: Style()),
        ]),
        Line(.paragraph, []),
        Line(.paragraph, [Span(text: "are these things ok?", style: Style())]),
    ]

    private let written = """
        jc works on my machine
        just asked claude to check the last results

        - **PHLab06 is the one to check.** It's the only lab left.
        - **Two crawls failed.** Both succeeded later.
        - **PHLab12's machine is named** `PHLab14-PS5LBEL`. The mapping says so.

        are these things ok?
        """

    // MARK: Writing and reading

    func testAFormattedMessageIsWrittenAsMarkdown() {
        XCTAssertEqual(Markdown.write(message), written)
    }

    func testMarkdownReadsBackAsTheSameLines() {
        XCTAssertEqual(Markdown.parse(written), message)
    }

    func testMarkersHugTheWords() {
        XCTAssertEqual(Markdown.write([Line(.paragraph, [span("Say "), span("hi ", Style(bold: true)), span("now")])]), "Say **hi** now")
    }

    func testOrderedItemsAreNumberedAndNested() {
        let lines = [
            Line(.ordered(level: 0), [span("one")]), Line(.bullet(level: 1), [span("detail")]), Line(.ordered(level: 0), [span("two")]),
        ]
        XCTAssertEqual(Markdown.write(lines), "1. one\n  - detail\n2. two")
        XCTAssertEqual(Markdown.parse("1. one\n  - detail\n2. two"), lines)
    }

    func testLinksQuotesAndCodeBlocks() {
        let lines = [
            Line(.quote, [span("see "), span("the doc", Style(link: "https://example.com/doc"))]),
            Line(.code, [span("let x = 1")]), Line(.code, [span("  return x")]),
            Line(.paragraph, [span("done")]),
        ]
        let text = "> see [the doc](https://example.com/doc)\n```\nlet x = 1\n  return x\n```\ndone"
        XCTAssertEqual(Markdown.write(lines), text)
        XCTAssertEqual(Markdown.parse(text), lines)
    }

    func testWhatAModelMayWriteInstead() {
        XCTAssertEqual(Markdown.parse("* *one* and __two__")[0], Line(.bullet(level: 0), [span("one", Style(italic: true)), span(" and "), span("two", Style(bold: true))]))
    }

    func testTextThatOnlyLooksLikeMarkdownStaysText() {
        XCTAssertEqual(Markdown.parse("2 * 3 * 4 and snake_case_name, a_b")[0].spans, [span("2 * 3 * 4 and snake_case_name, a_b")])
        XCTAssertEqual(Markdown.parse("half **open")[0].spans, [span("half **open")])
        XCTAssertEqual(Markdown.parse("-5 degrees")[0].block, .paragraph)
    }

    func testPlainTextForAnAppWithoutFormatting() {
        XCTAssertEqual(
            Markdown.plain("Hi\n- **one** item\n- `two`\n1. first\n2. second"),
            "Hi\n• one item\n• two\n1. first\n2. second")
    }

    func testThePanelShowsTheStylesNotTheMarkers() {
        let shown = Markdown.attributed("- **Bold** and `code`")
        XCTAssertEqual(String(shown.characters), "•  Bold and code")
        let bold = shown.runs.first { String(shown[$0.range].characters) == "Bold" }
        XCTAssertEqual(bold?.inlinePresentationIntent, .stronglyEmphasized)
    }

    // MARK: Slack

    private func slackCopy(_ ops: [[String: Any]]) -> String {
        String(data: try! JSONSerialization.data(withJSONObject: ["ops": ops]), encoding: .utf8)!
    }

    func testSlacksCopyReadsAsLines() throws {
        let delta = slackCopy([
            ["insert": "check these\n"],
            ["insert": "PHLab06", "attributes": ["bold": true]], ["insert": " is late"], ["insert": "\n", "attributes": ["list": "bullet"]],
            ["insert": "@Moshe Levi", "attributes": ["slackmention": ["id": "U1"]]], ["insert": " see "],
            ["insert": "x-1", "attributes": ["code": true]], ["insert": "\n", "attributes": ["list": "bullet"]],
        ])
        let lines = try XCTUnwrap(SlackText.lines(in: delta))
        XCTAssertEqual(Markdown.write(lines), "check these\n- **PHLab06** is late\n- @Moshe Levi see `x-1`")
    }

    func testASlackEmojiReadsAsItsCode() throws {
        // As Slack copies a draft with a bold word and an emoji.
        let delta = slackCopy([["insert": "Ship it "], ["insert": "today", "attributes": ["bold": true]], ["insert": " "],
                               ["insert": ["slackemoji": ["text": ":tada:"]]]])
        XCTAssertEqual(Markdown.write(try XCTUnwrap(SlackText.lines(in: delta))), "Ship it **today** :tada:")
        XCTAssertNil(SlackText.lines(in: slackCopy([["insert": "hi "], ["insert": ["slackfile": ["id": "F1"]]]])), "a file isn't text")
    }

    func testATakeInMarkdownGoesToSlackWithItsListsStylesAndMentions() throws {
        let runs = SlackText.runs(in: slackCopy([["insert": "@Moshe Levi", "attributes": ["slackmention": ["id": "U1", "label": "@Moshe Levi"]]]]))
        let take = Markdown.parse("Two things, @Moshe:\n- **PHLab06** is late\n- Check `x-1`")
        let delta = try XCTUnwrap(SlackText.delta(for: take, keeping: runs))
        let ops = try XCTUnwrap((try JSONSerialization.jsonObject(with: Data(delta.utf8)) as? [String: Any])?["ops"] as? [[String: Any]])
        let inserts = ops.compactMap { $0["insert"] as? String }
        XCTAssertEqual(inserts.joined(), "Two things, @Moshe Levi:\nPHLab06 is late\nCheck x-1\n")
        let mention = try XCTUnwrap(ops.first { $0["insert"] as? String == "@Moshe Levi" })
        XCTAssertNotNil((mention["attributes"] as? [String: Any])?["slackmention"])
        let bold = try XCTUnwrap(ops.first { $0["insert"] as? String == "PHLab06" })
        XCTAssertEqual((bold["attributes"] as? [String: Any])?["bold"] as? Bool, true)
        let code = try XCTUnwrap(ops.first { $0["insert"] as? String == "x-1" })
        XCTAssertEqual((code["attributes"] as? [String: Any])?["code"] as? Bool, true)
        let items = ops.filter { ($0["attributes"] as? [String: Any])?["list"] as? String == "bullet" }
        XCTAssertEqual(items.count, 2, "each bullet's line break carries the list")
    }

    // MARK: HTML and RTF

    func testGmailAndGoogleDocsListsReadAsLines() {
        let gmail = #"<div>check these</div><ul><li><b>PHLab06</b> is late</li><li>see <code>x-1</code></li></ul><div><br></div><div>ok?</div>"#
        XCTAssertEqual(Markdown.write(RichText.lines(html: gmail)), "check these\n- **PHLab06** is late\n- see `x-1`\n\nok?")
        let docs = #"<b style="font-weight:normal;"><ol><li dir="ltr"><p dir="ltr"><span style="font-weight:700;">One</span><span> first</span></p></li>"#
            + #"<li dir="ltr"><p dir="ltr"><span>Two</span></p></li></ol></b>"#
        XCTAssertEqual(Markdown.write(RichText.lines(html: docs)), "1. **One** first\n2. Two")
    }

    func testNotionInlineCodeStaysInItsLine() {
        // Notion's copy wraps inline code in a <div> styled inline.
        let notion = #"<meta charset='utf-8'>Run <div class="notion-inline-code-container" style="display:inline">"#
            + #"<span style="font-family:&quot;SFMono-Regular&quot;, Menlo, monospace">make</span></div> first, "#
            + #"<span style="font-weight:600">then</span> ship.<!-- notionvc: x -->"#
        XCTAssertEqual(Markdown.write(RichText.lines(html: notion)), "Run `make` first, **then** ship.")
        let nested = #"<div>a <div style="display: inline-block">b</div> c</div><div>d</div>"#
        XCTAssertEqual(Markdown.write(RichText.lines(html: nested)), "a b c\nd", "an inline box closes without ending its block")
    }

    func testHTMLQuotesAndPreformattedCode() {
        let html = "<blockquote>said so</blockquote><pre>let x = 1\n  return x</pre><div>done</div>"
        XCTAssertEqual(Markdown.write(RichText.lines(html: html)), "> said so\n```\nlet x = 1\n  return x\n```\ndone")
    }

    func testATakeInMarkdownGoesElsewhereAsHTML() throws {
        let take = Markdown.parse("Hi,\n- **one** item\n- see [the doc](https://x.com)\n\nThanks")
        let html = try XCTUnwrap(RichText.html(for: take, keeping: []))
        XCTAssertEqual(
            html,
            #"<meta charset="utf-8"><div>Hi,</div><ul><li><b>one</b> item</li><li>see <a href="https://x.com">the doc</a></li></ul><div><br></div><div>Thanks</div>"#)
    }

    func testAPlainTakeWithNothingKeptHasNoHTML() {
        XCTAssertNil(RichText.html(for: Markdown.parse("Just words."), keeping: []))
    }

    func testRTFListsReadAsLines() throws {
        let list = NSTextList(markerFormat: .disc, options: 0)
        let style = NSMutableParagraphStyle()
        style.textLists = [list]
        let font = try XCTUnwrap(NSFont(name: "Helvetica", size: 12))
        let heavy = try XCTUnwrap(NSFont(name: "Helvetica-Bold", size: 12))
        let text = NSMutableAttributedString(string: "Notes\n", attributes: [.font: font])
        text.append(NSAttributedString(string: "\t•\t", attributes: [.font: font, .paragraphStyle: style]))
        text.append(NSAttributedString(string: "Late", attributes: [.font: heavy, .paragraphStyle: style]))
        text.append(NSAttributedString(string: " lab", attributes: [.font: font, .paragraphStyle: style]))
        XCTAssertEqual(Markdown.write(RichText.lines(text)), "Notes\n- **Late** lab")
    }

    // MARK: The draft

    func testTheDraftIsSentAsMarkdownOnlyWhenTheCopyMatchesWhatWasRead() {
        let read = "check these\nPHLab06 is late\nsee x-1"
        let lines = RichText.lines(html: #"<div>check these</div><ul><li><b>PHLab06</b> is late</li><li>see <code>x-1</code></li></ul>"#)
        XCTAssertEqual(FormattedDraft.markdown(lines, matching: read), "check these\n- **PHLab06** is late\n- see `x-1`")
        XCTAssertEqual(FormattedDraft.markdown(lines, matching: "check these\n• PHLab06 is late\n• see x-1"), "check these\n- **PHLab06** is late\n- see `x-1`")
        XCTAssertNil(FormattedDraft.markdown(lines, matching: "something else entirely"), "a copy of more than the box")
        XCTAssertNil(FormattedDraft.markdown(RichText.lines(html: "<div>plain</div>"), matching: "plain"), "nothing to keep")
        XCTAssertNil(FormattedDraft.markdown(nil, matching: read))
    }

    func testThePromptAsksForMarkdownOnlyForAFormattedDraft() {
        let preset = PresetGallery.slack
        XCTAssertTrue(PromptBuilder.system(preset: preset, takes: 2, rules: [], formatted: true).contains(PromptBuilder.keepFormatting))
        XCTAssertFalse(PromptBuilder.system(preset: preset, takes: 2, rules: []).contains(PromptBuilder.keepFormatting))
    }

    /// Notion turns a pasted list into its own blocks, but a Notion box reads as one plain block, so takes there may
    /// use Markdown from a plain draft too. Only Notion: other apps get Markdown only when the draft had it.
    func testNotionTakesMayUseMarkdownFromAPlainDraft() {
        XCTAssertTrue(RichText.takesMarkdown(bundleID: "notion.id", site: nil))
        XCTAssertTrue(RichText.takesMarkdown(bundleID: "notion.id", site: "app.notion.com"))
        XCTAssertTrue(RichText.takesMarkdown(bundleID: "com.google.Chrome", site: "www.notion.so"))
        XCTAssertTrue(RichText.takesMarkdown(bundleID: "com.apple.Safari", site: "notion.com"))
        XCTAssertFalse(RichText.takesMarkdown(bundleID: "com.google.Chrome", site: "mail.google.com"))
        XCTAssertFalse(RichText.takesMarkdown(bundleID: "com.google.Chrome", site: "notnotion.so"))
        XCTAssertFalse(RichText.takesMarkdown(bundleID: "com.tinyspeck.slackmacgap", site: "app.notion.com"), "not a browser")
        XCTAssertFalse(RichText.takesMarkdown(bundleID: "com.apple.mail", site: nil))
        XCTAssertFalse(RichText.takesMarkdown(bundleID: nil, site: "notion.so"))
    }

    /// GitHub's boxes hold Markdown as typed text, so a take there is pasted as its Markdown, not as HTML.
    func testGitHubTakesArePastedAsMarkdownText() {
        XCTAssertTrue(RichText.pastesMarkdownText(bundleID: "com.github.GitHubClient", site: nil))
        XCTAssertTrue(RichText.pastesMarkdownText(bundleID: "com.google.Chrome", site: "github.com"))
        XCTAssertTrue(RichText.pastesMarkdownText(bundleID: "com.apple.Safari", site: "gist.github.com"))
        XCTAssertFalse(RichText.pastesMarkdownText(bundleID: "com.google.Chrome", site: "notgithub.com"))
        XCTAssertFalse(RichText.pastesMarkdownText(bundleID: "com.tinyspeck.slackmacgap", site: "github.com"), "not a browser")
        XCTAssertTrue(RichText.takesMarkdown(bundleID: "com.github.GitHubClient", site: nil))
    }

    func testThePromptLetsAPlainNotionDraftUseMarkdown() {
        let preset = PresetGallery.notion
        let plain = PromptBuilder.system(preset: preset, takes: 3, rules: [], markdown: true)
        XCTAssertTrue(plain.contains(PromptBuilder.mayFormat))
        XCTAssertFalse(plain.contains(PromptBuilder.keepFormatting))
        let formatted = PromptBuilder.system(preset: preset, takes: 3, rules: [], formatted: true, markdown: true)
        XCTAssertTrue(formatted.contains(PromptBuilder.keepFormatting), "a formatted draft keeps its own formatting")
        XCTAssertFalse(formatted.contains(PromptBuilder.mayFormat))
        XCTAssertFalse(PromptBuilder.system(preset: preset, takes: 3, rules: []).contains(PromptBuilder.mayFormat))
        XCTAssertFalse(InstantMode.request(preset: preset, draft: "x", rules: []).system.contains(PromptBuilder.mayFormat))
        XCTAssertTrue(InstantMode.request(preset: preset, draft: "x", rules: [], markdown: true).system.contains(PromptBuilder.mayFormat))
    }

    func testABoxHoldingATakeInMarkdownHoldsItsPlainText() {
        var focus = FocusSnapshot(app: nil, text: "draft", source: .field, caretRect: nil)
        focus.formatted = "**draft**"
        XCTAssertEqual(focus.holding("- **New** take").text, "• New take")
        XCTAssertEqual(FocusSnapshot(app: nil, text: "draft", source: .field, caretRect: nil).holding("- **x**").text, "- **x**")
    }
}
