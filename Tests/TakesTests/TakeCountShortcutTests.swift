import XCTest

@testable import Takes

/// ⌥⌘1–5 on compose sets the number of takes for this run only.
@MainActor
final class TakeCountShortcutTests: XCTestCase {
    private func model() -> PanelModel {
        let model = PanelModel()
        model.refreshModels = { _ in }
        model.reset(focus: FocusSnapshot(app: nil, text: "Can we move the meeting?", source: .field, caretRect: nil), presetID: nil)
        var preset = Preset(name: "Test preset", colorHex: "#2F55E0", instruction: "Make it friendly.")
        preset.takes = 3
        model.previewPreset = preset
        model.resetRunOptions()
        return model
    }

    func testEachNumberSetsTheTakeCount() {
        let model = model()
        for count in 1...5 {
            model.chooseTakeCount(count)
            XCTAssertEqual(model.takeCount, count)
        }
    }

    func testNumbersOutsideTheRangeAreIgnored() {
        let model = model()
        model.chooseTakeCount(0)
        model.chooseTakeCount(6)
        XCTAssertEqual(model.takeCount, 3)
    }

    func testChangedCountShowsAsAnOverrideAndResets() {
        let model = model()
        XCTAssertFalse(model.isOverridden)
        model.chooseTakeCount(5)
        XCTAssertTrue(model.isOverridden)
        XCTAssertEqual(model.runOptionsLabel.first, "5")
        model.resetRunOptions()
        XCTAssertEqual(model.takeCount, 3)
        XCTAssertFalse(model.isOverridden)
    }
}
