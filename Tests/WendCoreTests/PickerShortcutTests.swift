import Testing
@testable import WendCore

@Suite struct PickerShortcutTests {
    /// `characters` with ⌘ held, `charactersIgnoringModifiers`, key code.
    @Test(arguments: [
        ("c", "c", 8, .copy), ("r", "r", 15, .rule),
        // Ukrainian and Russian: ⌘ gives the Latin letter, the unmodified key the Cyrillic one.
        ("c", "с", 8, .copy), ("r", "к", 15, .rule),
        ("с", "с", 8, .copy), ("к", "к", 15, .rule),
        ("", "с", 8, .copy),
        // Dvorak: C is on the I key, R on the O key; the C and R keys type J and P.
        ("c", "c", 34, .copy), ("r", "r", 31, .rule),
        ("j", "j", 8, nil), ("p", "p", 15, nil),
        // Colemak: R is on the S key; the R key types P.
        ("r", "r", 1, .rule), ("p", "p", 15, nil),
        // Dvorak - QWERTY ⌘: the letter with ⌘ held wins.
        ("c", "j", 8, .copy),
        // Caps Lock or Shift, Control, Option.
        ("C", "C", 8, .copy), ("\u{3}", "c", 8, .copy), ("ç", "c", 8, .copy), ("®", "r", 15, .rule),
        // A Latin letter or a sign that is not C or R is not taken for one.
        ("ı", "ı", 15, nil), (",", ",", 8, nil), ("q", "й", 12, nil), ("й", "й", 12, nil),
    ] as [(String, String, UInt16, PickerShortcut?)])
    func commandKey(characters: String, ignoring: String, keyCode: UInt16, expected: PickerShortcut?) {
        #expect(PickerShortcut(characters: characters, ignoringModifiers: ignoring, keyCode: keyCode) == expected)
    }

    @Test func missingCharactersUseTheKey() {
        #expect(PickerShortcut(characters: nil, ignoringModifiers: nil, keyCode: 8) == .copy)
        #expect(PickerShortcut(characters: nil, ignoringModifiers: nil, keyCode: 0) == nil)
    }
}
