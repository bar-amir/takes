import Carbon
import CoreGraphics

/// ⌘A ⌘C ⌘V by letter, not by key position. Apps match a shortcut by the letter the key types, so the US key for A
/// sends ⌘Q on a French AZERTY layout (and quits the app), and C and V send ⌘J ⌘K on Dvorak. Takes asks for the
/// key that types the letter with ⌘ held on the current layout, and on the ASCII-capable one (U.S. for a Hebrew
/// user) when the current layout types no Latin letters. If neither types it, the US key is sent as before.
enum ShortcutKeys {
    /// The US keys Takes sends with ⌘, and the letter each is meant to be.
    static let letters: [Int: String] = [kVK_ANSI_A: "a", kVK_ANSI_C: "c", kVK_ANSI_V: "v"]

    /// The key to send for `key` on a layout where `typed` gives what each key types with ⌘ held, or nil when the
    /// layout has no key for that letter. Keys that aren't A, C or V come back as they are.
    static func code(for key: CGKeyCode, typed: (CGKeyCode) -> String?) -> CGKeyCode? {
        guard let letter = letters[Int(key)] else { return key }
        if typed(key)?.lowercased() == letter { return key }
        return (0..<128).map(CGKeyCode.init).first { typed($0)?.lowercased() == letter }
    }

    /// The key to send for `key` on the layout in use now.
    static func code(for key: CGKeyCode) -> CGKeyCode {
        guard letters[Int(key)] != nil else { return key }
        let layouts = [TISCopyCurrentKeyboardLayoutInputSource(), TISCopyCurrentASCIICapableKeyboardLayoutInputSource()]
        for source in layouts {
            guard let typed = typedWithCommand(source?.takeRetainedValue()) else { continue }
            if let code = code(for: key, typed: typed) { return code }
        }
        return key
    }

    /// What each key types with ⌘ held on `source`, or nil when the layout has no key map to read.
    private static func typedWithCommand(_ source: TISInputSource?) -> ((CGKeyCode) -> String?)? {
        guard let source, let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        let keyboardType = UInt32(LMGetKbdType())
        let command = UInt32((cmdKey >> 8) & 0xFF)
        return { key in
            data.withUnsafeBytes { bytes -> String? in
                guard let layout = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
                var deadKeys: UInt32 = 0
                var chars = [UniChar](repeating: 0, count: 4)
                var length = 0
                let status = UCKeyTranslate(layout, key, UInt16(kUCKeyActionDown), command, keyboardType,
                                            OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, chars.count, &length, &chars)
                guard status == noErr, length > 0 else { return nil }
                return String(utf16CodeUnits: chars, count: length)
            }
        }
    }
}
