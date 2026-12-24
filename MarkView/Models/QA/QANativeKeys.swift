import Foundation

// End-to-End QA (feature end-to-end-qa, DEC-012, REQ-003): the keys the native player may press, as the assistant writes them.
// Foundation only; checked by tools/tests/qa-native-tests.sh.

// MARK: - Keys

struct QANativeKey: Equatable {
    /// Bit masks of the Quartz event flags (`CGEventFlags`), so the posting layer can pass `rawValue` on.
    struct Modifiers: OptionSet, Equatable {
        let rawValue: UInt64
        static let shift = Modifiers(rawValue: 0x0002_0000)
        static let control = Modifiers(rawValue: 0x0004_0000)
        static let option = Modifiers(rawValue: 0x0008_0000)
        static let command = Modifiers(rawValue: 0x0010_0000)
    }

    /// The virtual key code (`kVK_…`) of a key of the US layout.
    var code: UInt16
    var modifiers: Modifiers
}

enum QANativeKeys {
    /// `cmd+shift+n`, `Enter`, `Escape`, `Tab`, `Down`, `a`: modifiers and one key, joined by `+`, case ignored.
    ///
    /// Modifiers: `cmd` `command`, `shift`, `alt` `option` `opt`, `ctrl` `control`. Keys: a letter, a digit, one of ``- = [ ] \ ; ' , . / ` ``
    /// (or `minus`, `plus` (shift and the key of `=`)), `enter` `return`, `escape` `esc`, `tab`, `space`, `delete` `backspace`,
    /// `forwarddelete`, `up` `down` `left` `right` (also `arrowup`…), `home` `end` `pageup` `pagedown`, `f1`…`f12`. Case does not make a
    /// letter a capital: ask for `shift` itself. The codes are those of the US layout; a shortcut reaches the application by key code, so
    /// the application sees the same letter whatever layout is active only for command shortcuts.
    static func parse(_ text: String) -> QANativeKey? {
        var spec = text.trimmingCharacters(in: .whitespaces).lowercased()
        if spec.isEmpty { return nil }
        if spec == "+" { spec = "plus" } else if spec.hasSuffix("++") { spec = String(spec.dropLast(2)) + "+plus" }
        let parts = spec.split(separator: "+", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let keyName = parts.last, !keyName.isEmpty else { return nil }
        var modifiers: QANativeKey.Modifiers = []
        for part in parts.dropLast() {
            guard let modifier = modifierNames[part] else { return nil }
            modifiers.insert(modifier)
        }
        if keyName == "plus" { modifiers.insert(.shift) }
        guard let code = keyCodes[keyName] else { return nil }
        return QANativeKey(code: code, modifiers: modifiers)
    }

    static let modifierNames: [String: QANativeKey.Modifiers] = [
        "cmd": .command, "command": .command, "shift": .shift, "alt": .option, "option": .option, "opt": .option, "ctrl": .control, "control": .control,
    ]

    static let keyCodes: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16,
        "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "plus": 24, "9": 25, "7": 26, "-": 27, "minus": 27, "8": 28,
        "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44,
        "n": 45, "m": 46, ".": 47, "`": 50,
        "enter": 36, "return": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51, "escape": 53, "esc": 53, "forwarddelete": 117,
        "left": 123, "arrowleft": 123, "right": 124, "arrowright": 124, "down": 125, "arrowdown": 125, "up": 126, "arrowup": 126,
        "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111,
    ]
}
