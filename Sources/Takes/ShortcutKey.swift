import Carbon
import CoreGraphics

/// Finds the key that types a letter in the user's keyboard layout, for the ⌘A, ⌘C and ⌘V that Takes sends.
///
/// Apps match ⌘ shortcuts by the character a key types, not by where it sits. On French AZERTY the key in the
/// US A position types Q, so sending `kVK_ANSI_A` with ⌘ arrives as ⌘Q and quits the app. Dvorak moves C and
/// V the same way. Layouts like "Dvorak – QWERTY ⌘" switch to QWERTY while ⌘ is held, which this follows too,
/// because it asks the layout what each key types with ⌘ down.
enum ShortcutKey {
    /// The letters Takes sends with ⌘, by their US key position.
    static let letters: [Int: String] = [kVK_ANSI_A: "a", kVK_ANSI_C: "c", kVK_ANSI_V: "v"]

    /// The key to send for `key` (a US key position), given what each key types with ⌘ down in each layout,
    /// tried in order. Keys Takes doesn't send as letters, and letters no layout has, stay as they are.
    static func keyCode(for key: CGKeyCode, layouts: [(CGKeyCode) -> String?]) -> CGKeyCode {
        guard let letter = letters[Int(key)] else { return key }
        for typing in layouts {
            if typing(key) == letter { return key }
            if let found = (0..<128).map(CGKeyCode.init).first(where: { typing($0) == letter }) { return found }
        }
        return key
    }

    /// `keyCode(for:layouts:)` with the current layout, then the current ASCII-capable one (the one apps
    /// use for ⌘ shortcuts while a Hebrew or Russian layout is selected).
    static func current(_ key: CGKeyCode) -> CGKeyCode {
        guard letters[Int(key)] != nil else { return key }
        let sources = [
            TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
            TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
        ].compactMap { $0 }
        return keyCode(for: key, layouts: sources.map { source in { typedWithCommand($0, in: source) } })
    }

    /// What `key` types with ⌘ down in `source`, lowercased, or nil if the layout can't say.
    private static func typedWithCommand(_ key: CGKeyCode, in source: TISInputSource) -> String? {
        guard let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        return data.withUnsafeBytes { buffer -> String? in
            guard let layout = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            var deadKeys: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 4)
            var length = 0
            let status = UCKeyTranslate(
                layout, UInt16(key), UInt16(kUCKeyActionDown), UInt32((cmdKey >> 8) & 0xFF), UInt32(LMGetKbdType()),
                OptionBits(1 << kUCKeyTranslateNoDeadKeysBit), &deadKeys, chars.count, &length, &chars)
            guard status == noErr, length > 0 else { return nil }
            return String(utf16CodeUnits: chars, count: length).lowercased()
        }
    }
}
