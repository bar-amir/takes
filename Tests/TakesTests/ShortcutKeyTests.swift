import Carbon
import XCTest
@testable import Takes

/// ⌘A, ⌘C and ⌘V follow the keyboard layout (Bar, 2026-12-20: on French AZERTY, replacing all the text in
/// TextEdit quit it, because ⌘ plus the US A position is ⌘Q there).
final class ShortcutKeyTests: XCTestCase {
    /// A layout as a map from key position to what it types with ⌘ down.
    private func layout(_ keys: [Int: String]) -> (CGKeyCode) -> String? { { keys[Int($0)] } }

    private let us: [Int: String] = [kVK_ANSI_A: "a", kVK_ANSI_Q: "q", kVK_ANSI_C: "c", kVK_ANSI_V: "v", kVK_ANSI_J: "j", kVK_ANSI_K: "k"]
    // French AZERTY swaps A and Q (and W and Z); C and V stay put.
    private let azerty: [Int: String] = [kVK_ANSI_A: "q", kVK_ANSI_Q: "a", kVK_ANSI_C: "c", kVK_ANSI_V: "v"]
    // Dvorak: the US C and V positions type J and K; C and V sit on the US I and Period positions.
    private let dvorak: [Int: String] = [kVK_ANSI_A: "a", kVK_ANSI_C: "j", kVK_ANSI_V: "k", kVK_ANSI_I: "c", kVK_ANSI_Period: "v"]
    private let hebrew: [Int: String] = [kVK_ANSI_A: "ש", kVK_ANSI_C: "ב", kVK_ANSI_V: "ה"]

    private func sent(_ key: Int, _ layouts: [[Int: String]]) -> Int {
        Int(ShortcutKey.keyCode(for: CGKeyCode(key), layouts: layouts.map(layout)))
    }

    func testUSLayoutKeepsTheUSKeys() {
        XCTAssertEqual(sent(kVK_ANSI_A, [us]), kVK_ANSI_A)
        XCTAssertEqual(sent(kVK_ANSI_C, [us]), kVK_ANSI_C)
        XCTAssertEqual(sent(kVK_ANSI_V, [us]), kVK_ANSI_V)
    }

    func testAZERTYSelectAllIsNotCommandQ() {
        XCTAssertEqual(sent(kVK_ANSI_A, [azerty]), kVK_ANSI_Q)
        XCTAssertEqual(sent(kVK_ANSI_C, [azerty]), kVK_ANSI_C)
        XCTAssertEqual(sent(kVK_ANSI_V, [azerty]), kVK_ANSI_V)
    }

    func testDvorakCopyAndPasteMove() {
        XCTAssertEqual(sent(kVK_ANSI_C, [dvorak]), kVK_ANSI_I)
        XCTAssertEqual(sent(kVK_ANSI_V, [dvorak]), kVK_ANSI_Period)
    }

    func testNonLatinLayoutFallsBackToTheASCIILayout() {
        XCTAssertEqual(sent(kVK_ANSI_A, [hebrew, us]), kVK_ANSI_A)
        XCTAssertEqual(sent(kVK_ANSI_V, [hebrew, azerty]), kVK_ANSI_V)
        XCTAssertEqual(sent(kVK_ANSI_A, [hebrew, azerty]), kVK_ANSI_Q)
    }

    func testUnknownLayoutAndOtherKeysStayAsTheyAre() {
        XCTAssertEqual(sent(kVK_ANSI_A, []), kVK_ANSI_A)
        XCTAssertEqual(sent(kVK_ANSI_A, [hebrew]), kVK_ANSI_A)
        XCTAssertEqual(sent(kVK_RightArrow, [azerty]), kVK_RightArrow)
    }
}
