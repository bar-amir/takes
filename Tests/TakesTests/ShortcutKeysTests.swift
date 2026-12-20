import Carbon
import XCTest
@testable import Takes

/// ⌘A ⌘C ⌘V go to the key that types the letter, so a French layout doesn't get ⌘Q (Bar, 2026-12-20: replacing
/// all of the text quit TextEdit on AZERTY).
final class ShortcutKeysTests: XCTestCase {
    /// What each US key types with ⌘ held, on a layout that swaps some of them.
    private func layout(_ swaps: [Int: String]) -> (CGKeyCode) -> String? {
        let us: [Int: String] = [kVK_ANSI_A: "a", kVK_ANSI_C: "c", kVK_ANSI_V: "v", kVK_ANSI_Q: "q", kVK_ANSI_J: "j",
                                 kVK_ANSI_K: "k", kVK_ANSI_I: "i", kVK_ANSI_Period: ".", kVK_ANSI_Semicolon: ";"]
        let keys = us.merging(swaps) { $1 }
        return { keys[Int($0)] }
    }

    func testUSLayoutKeepsTheUSKeys() {
        let us = layout([:])
        for key in [kVK_ANSI_A, kVK_ANSI_C, kVK_ANSI_V] {
            XCTAssertEqual(ShortcutKeys.code(for: CGKeyCode(key), typed: us), CGKeyCode(key))
        }
    }

    func testAZERTYSendsSelectAllFromTheKeyThatTypesA() {
        // On AZERTY the US A key types Q, and the US Q key types A.
        let azerty = layout([kVK_ANSI_A: "q", kVK_ANSI_Q: "a"])
        XCTAssertEqual(ShortcutKeys.code(for: CGKeyCode(kVK_ANSI_A), typed: azerty), CGKeyCode(kVK_ANSI_Q))
        XCTAssertEqual(ShortcutKeys.code(for: CGKeyCode(kVK_ANSI_C), typed: azerty), CGKeyCode(kVK_ANSI_C))
        XCTAssertEqual(ShortcutKeys.code(for: CGKeyCode(kVK_ANSI_V), typed: azerty), CGKeyCode(kVK_ANSI_V))
    }

    func testDvorakSendsCopyAndPasteFromItsOwnKeys() {
        // Dvorak: C and V sit on the US I and Period keys; the US C and V keys type J and K.
        let dvorak = layout([kVK_ANSI_C: "j", kVK_ANSI_V: "k", kVK_ANSI_I: "c", kVK_ANSI_Period: "v"])
        XCTAssertEqual(ShortcutKeys.code(for: CGKeyCode(kVK_ANSI_C), typed: dvorak), CGKeyCode(kVK_ANSI_I))
        XCTAssertEqual(ShortcutKeys.code(for: CGKeyCode(kVK_ANSI_V), typed: dvorak), CGKeyCode(kVK_ANSI_Period))
    }

    func testCapitalLettersCount() {
        let azerty = layout([kVK_ANSI_A: "Q", kVK_ANSI_Q: "A"])
        XCTAssertEqual(ShortcutKeys.code(for: CGKeyCode(kVK_ANSI_A), typed: azerty), CGKeyCode(kVK_ANSI_Q))
    }

    func testLayoutWithoutTheLetterGivesNil() {
        // A Hebrew layout that types no Latin letters with ⌘: the caller tries the ASCII-capable layout next.
        let hebrew: (CGKeyCode) -> String? = { _ in "ש" }
        XCTAssertNil(ShortcutKeys.code(for: CGKeyCode(kVK_ANSI_A), typed: hebrew))
    }

    func testOtherKeysAreLeftAlone() {
        let azerty = layout([kVK_ANSI_A: "q", kVK_ANSI_Q: "a"])
        XCTAssertEqual(ShortcutKeys.code(for: CGKeyCode(kVK_RightArrow), typed: azerty), CGKeyCode(kVK_RightArrow))
        XCTAssertEqual(ShortcutKeys.code(for: CGKeyCode(kVK_ANSI_Q)), CGKeyCode(kVK_ANSI_Q))
    }

    func testLiveLayoutGivesAKey() {
        // Whatever layout this Mac has, reading it gives a real key code.
        for key in [kVK_ANSI_A, kVK_ANSI_C, kVK_ANSI_V] {
            let code = ShortcutKeys.code(for: CGKeyCode(key))
            XCTAssertLessThan(code, 128)
        }
    }
}
