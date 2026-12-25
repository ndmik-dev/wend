import Foundation

/// The picker's ⌘ shortcuts (SPEC §7.1), decided from what a key event carries.
public enum PickerShortcut: Sendable, Equatable {
    case copy
    case rule

    /// With ⌘ held, `characters` is what the layout means by the key: "c" on a Cyrillic layout and wherever Dvorak or
    /// Colemak put it. `charactersIgnoringModifiers` covers ⌥⌘C ("ç"). The key code decides only when neither is
    /// Latin; on a Latin layout it would name the wrong letter.
    public init?(characters: String?, ignoringModifiers: String?, keyCode: UInt16) {
        let candidates = [characters, ignoringModifiers].compactMap { $0?.lowercased() }
        for text in candidates {
            guard text.count == 1, let letter = text.first, ("a"..."z").contains(letter) else { continue }
            switch letter {
            case "c": self = .copy
            case "r": self = .rule
            default: return nil
            }
            return
        }
        let typed = #"[!-~]|\p{Script=Latin}"#
        guard !candidates.contains(where: { $0.range(of: typed, options: .regularExpression) != nil }) else { return nil }
        switch keyCode {
        case 8: self = .copy
        case 15: self = .rule
        default: return nil
        }
    }
}
