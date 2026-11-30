import SwiftUI

/// "A different instruction for each take": one preset that asks for, say, a short take, a warm one and a formal one.
/// The preset's own instruction still applies to every take; each take also follows its own.
extension Preset {
    var hasPerTakeInstructions: Bool {
        get { perTake ?? false }
        // Stored as false rather than nil, so turning it off is remembered.
        set { perTake = newValue }
    }

    /// The instruction for each of `count` takes, in order, trimmed, with "" for a take that has none. Empty when
    /// the option is off or no take has an instruction, so the prompt stays as it was.
    func instructions(forTakes count: Int) -> [String] {
        guard hasPerTakeInstructions, count > 0 else { return [] }
        let list = (0..<count).map { index in
            index < takeInstructions.count ? takeInstructions[index].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        }
        return list.contains { !$0.isEmpty } ? list : []
    }
}

enum PerTakePrompt {
    /// The system prompt lines for per-take instructions; none when there are no instructions.
    static func lines(_ instructions: [String]) -> [String] {
        guard !instructions.isEmpty else { return [] }
        if instructions.count == 1 { return ["", "Also follow this instruction: \(instructions[0])"] }
        var lines = ["", "Each version also has its own instruction. Write the versions in this order:"]
        lines += instructions.enumerated().map { index, text in
            "Version \(index + 1): " + (text.isEmpty ? "no instruction of its own; make it different from the others." : text)
        }
        return lines
    }
}

// MARK: - Preset editor

/// The switch under the preset's instruction, and one field per take while it's on.
struct PerTakeInstructionsSection: View {
    @Binding var preset: Preset

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PresetOptionRow(isOn: $preset.hasPerTakeInstructions.animation(Motion.animation()),
                            title: String(localized: "A different instruction for each take"),
                            detail: String(localized: "Every take follows the instruction above, and each one also follows its own. Leave one empty to let that take go its own way."))
            if preset.hasPerTakeInstructions {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(0..<preset.takes, id: \.self) { index in
                        HStack(spacing: 10) {
                            Text("Take \(index + 1)")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.secondaryText)
                                .frame(width: 52, alignment: .leading)
                            StyledTextField(placeholder: Self.placeholder(index), text: instruction(index), height: 28)
                                .accessibilityLabel(String(localized: "Instruction for take \(index + 1)"))
                        }
                    }
                }
                .padding(.leading, 26)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// A sample instruction per take, so the empty fields show what kind of thing goes in them.
    static func placeholder(_ index: Int) -> String {
        switch index {
        case 0: return String(localized: "e.g. Short and to the point")
        case 1: return String(localized: "e.g. Warm and friendly")
        case 2: return String(localized: "e.g. Formal")
        default: return String(localized: "Optional")
        }
    }

    /// The instruction of one take; typing into a take past the end of the list grows it.
    private func instruction(_ index: Int) -> Binding<String> {
        Binding(
            get: { index < preset.takeInstructions.count ? preset.takeInstructions[index] : "" },
            set: { text in
                while preset.takeInstructions.count <= index { preset.takeInstructions.append("") }
                preset.takeInstructions[index] = text
            })
    }
}
