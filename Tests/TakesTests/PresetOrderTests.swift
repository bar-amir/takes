import XCTest

@testable import Takes

/// Presets are dragged to a new place in Settings › Presets; the order is saved and ⌘1–9 follow it.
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

    func testMovingDownTakesTheTargetsPlace() {
        let store = store(["A", "B", "C", "D"])
        store.movePreset(id("A", in: store), to: id("C", in: store))
        XCTAssertEqual(store.presets.map(\.name), ["B", "C", "A", "D"])
    }

    func testMovingUpTakesTheTargetsPlace() {
        let store = store(["A", "B", "C", "D"])
        store.movePreset(id("D", in: store), to: id("B", in: store))
        XCTAssertEqual(store.presets.map(\.name), ["A", "D", "B", "C"])
    }

    func testOntoItselfOrAnUnknownPresetChangesNothing() {
        let store = store(["A", "B", "C"])
        var changes = 0
        let watch = store.objectWillChange.sink { changes += 1 }
        store.movePreset(id("B", in: store), to: id("B", in: store))
        store.movePreset("missing", to: id("A", in: store))
        store.movePreset(id("A", in: store), to: "missing")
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
        store.movePreset(id("C", in: store), to: id("A", in: store))
        watch.cancel()
        XCTAssertEqual(changes, 1, "one assignment, so presets.json is written once")
        XCTAssertEqual(Store(folder: folder).presets.map(\.name), ["C", "A", "B"], "the order is there after a relaunch")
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

        store.movePreset(second.id, to: first.id)
        XCTAssertEqual(model.shortcutNumber(of: second), 1)
        XCTAssertEqual(model.shortcutNumber(of: first), 2)
        model.choose(number: 1)
        XCTAssertEqual(model.presetID, second.id, "⌘1 picks the preset now at the top")
    }
}
