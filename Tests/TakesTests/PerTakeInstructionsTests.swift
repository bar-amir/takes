import XCTest

@testable import Takes

/// A preset can give each take its own instruction on top of the shared one.
final class PerTakeInstructionsTests: XCTestCase {
    private func preset(_ change: (inout Preset) -> Void = { _ in }) -> Preset {
        var preset = Preset(name: "Mixed", colorHex: "#2F55E0", instruction: "Keep it clear.")
        change(&preset)
        return preset
    }

    private let three = ["Short and to the point", "Warm and friendly", "Formal"]

    func testOffByDefaultAndForOlderPresets() throws {
        XCTAssertFalse(preset().hasPerTakeInstructions)
        let json = #"{"name":"Old","instruction":"Rewrite it."}"#
        let old = try JSONDecoder().decode(Preset.self, from: Data(json.utf8))
        XCTAssertFalse(old.hasPerTakeInstructions)
        XCTAssertEqual(old.takeInstructions, [])
    }

    func testRoundTrips() throws {
        let original = preset { $0.hasPerTakeInstructions = true; $0.takeInstructions = three }
        let decoded = try JSONDecoder().decode(Preset.self, from: JSONEncoder().encode(original))
        XCTAssertTrue(decoded.hasPerTakeInstructions)
        XCTAssertEqual(decoded.takeInstructions, three)
    }

    func testInstructionsFitTheTakeCount() {
        let on = preset { $0.hasPerTakeInstructions = true; $0.takeInstructions = three }
        XCTAssertEqual(on.instructions(forTakes: 2), ["Short and to the point", "Warm and friendly"])
        XCTAssertEqual(on.instructions(forTakes: 4), three + [""], "a take past the list has none of its own")
        XCTAssertEqual(on.instructions(forTakes: 0), [])
    }

    func testNothingWhenOffOrEmpty() {
        let off = preset { $0.takeInstructions = three }
        XCTAssertEqual(off.instructions(forTakes: 3), [], "kept while off, but not used")
        let blank = preset { $0.hasPerTakeInstructions = true; $0.takeInstructions = ["  ", ""] }
        XCTAssertEqual(blank.instructions(forTakes: 3), [])
    }

    func testThePromptListsEachTakeInOrder() {
        let on = preset { $0.hasPerTakeInstructions = true; $0.takeInstructions = ["Short", "", " Formal "] }
        let system = PromptBuilder.system(preset: on, takes: 3, rules: [])
        XCTAssertTrue(system.contains("Keep it clear."), "the shared instruction still applies")
        XCTAssertTrue(system.contains("Each version also has its own instruction. Write the versions in this order:"))
        XCTAssertTrue(system.contains("Version 1: Short"))
        XCTAssertTrue(system.contains("Version 2: no instruction of its own"))
        XCTAssertTrue(system.contains("Version 3: Formal"))
        XCTAssertFalse(system.contains("Version 4"))
    }

    func testOneTakeGetsTheFirstInstruction() {
        let on = preset { $0.hasPerTakeInstructions = true; $0.takeInstructions = three }
        let system = PromptBuilder.system(preset: on, takes: 1, rules: [])
        XCTAssertTrue(system.contains("Also follow this instruction: Short and to the point"))
        XCTAssertFalse(system.contains("Version 1:"))
    }

    func testReworkingATakeLeavesThemOut() {
        let on = preset { $0.hasPerTakeInstructions = true; $0.takeInstructions = three }
        let system = PromptBuilder.system(preset: on, takes: 3, rules: [], fresh: false)
        XCTAssertFalse(system.contains("Version 1:"))
        XCTAssertEqual(system, PromptBuilder.system(preset: preset(), takes: 3, rules: [], fresh: false))
        XCTAssertTrue(PromptBuilder.Mode.fresh.isFresh)
        XCTAssertFalse(PromptBuilder.Mode.moreLike(take: "x").isFresh)
        XCTAssertFalse(PromptBuilder.Mode.refine(take: "x", instruction: "y").isFresh)
    }

    func testAPresetWithoutThemWritesTheSamePrompt() {
        XCTAssertEqual(PromptBuilder.system(preset: preset(), takes: 3, rules: []),
                       PromptBuilder.system(preset: preset { $0.takeInstructions = three }, takes: 3, rules: []))
    }

    func testImportKeepsThemWithinLimits() {
        let long = String(repeating: "a", count: PresetImport.maxInstructionLength + 10)
        let imported = preset {
            $0.hasPerTakeInstructions = true
            $0.takeInstructions = [long] + Array(repeating: "x", count: Preset.takesRange.upperBound + 2)
        }
        let result = PresetImport.checked(imported, defaultModel: Models.sonnet, defaultEffort: "low")
        XCTAssertEqual(result.preset.takeInstructions.count, Preset.takesRange.upperBound)
        XCTAssertEqual(result.preset.takeInstructions[0].count, PresetImport.maxInstructionLength)
        XCTAssertTrue(result.preset.hasPerTakeInstructions)
        XCTAssertTrue(result.notes.contains("extra take instructions left out"))
        XCTAssertTrue(result.notes.contains("long take instructions shortened"))
    }

    @MainActor func testEditorPlaceholdersSuggestDifferentTakes() {
        XCTAssertNotEqual(PerTakeInstructionsSection.placeholder(0), PerTakeInstructionsSection.placeholder(1))
        XCTAssertEqual(PerTakeInstructionsSection.placeholder(4), "Optional")
    }
}
