import XCTest

@testable import Takes

/// Presets are moved up and down in Settings › Presets; the order is saved and ⌘1–9 follow it.
final class PresetOrderTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("takes-order-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func store(_ names: [String]) -> Store {
        let store = Store(folder: folder)
        store.presets = names.map { Preset(name: $0, colorHex: "#2F55E0", instruction: "Rewrite it.") }
        return store
    }

    private func id(_ name: String, in store: Store) -> String { store.presets.first { $0.name == name }!.id }

    func testMoveUpAndDownSwapWithTheNeighbor() {
        let store = store(["A", "B", "C", "D"])
        store.movePreset(id("B", in: store), by: 1)
        XCTAssertEqual(store.presets.map(\.name), ["A", "C", "B", "D"])
        store.movePreset(id("D", in: store), by: -1)
        XCTAssertEqual(store.presets.map(\.name), ["A", "C", "D", "B"])
    }

    func testPastEitherEndOrAnUnknownPresetChangesNothing() {
        let store = store(["A", "B", "C"])
        var changes = 0
        let watch = store.objectWillChange.sink { changes += 1 }
        store.movePreset(id("A", in: store), by: -1)
        store.movePreset(id("C", in: store), by: 1)
        store.movePreset(id("A", in: store), by: 2)
        store.movePreset(id("B", in: store), by: 0)
        store.movePreset("missing", by: 1)
        watch.cancel()
        XCTAssertEqual(store.presets.map(\.name), ["A", "B", "C"])
        XCTAssertEqual(changes, 0)
    }

    func testTheNewOrderIsSavedOnce() {
        let wasReadOnly = Store.readOnly
        Store.readOnly = false
        defer { Store.readOnly = wasReadOnly }
        let store = store(["A", "B", "C"])
        var changes = 0
        let watch = store.objectWillChange.sink { changes += 1 }
        store.movePreset(id("C", in: store), by: -1)
        watch.cancel()
        XCTAssertEqual(changes, 1, "one assignment, so presets.json is written once")
        XCTAssertEqual(Store(folder: folder).presets.map(\.name), ["A", "C", "B"], "the order is there after a relaunch")
    }

    @MainActor
    func testShortcutsFollowTheOrder() {
        let store = Store.shared
        let original = store.presets
        defer { store.presets = original }
        XCTAssertGreaterThanOrEqual(original.count, 2)
        let first = original[0], second = original[1]
        let model = PanelModel()
        XCTAssertEqual(model.shortcutNumber(of: first), 1)

        store.movePreset(second.id, by: -1)
        XCTAssertEqual(model.shortcutNumber(of: second), 1)
        XCTAssertEqual(model.shortcutNumber(of: first), 2)
        model.choose(number: 1)
        XCTAssertEqual(model.presetID, second.id, "⌘1 picks the preset now at the top")
    }
}
