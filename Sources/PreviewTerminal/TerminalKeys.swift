import AppKit

/// What a key sends to the program. Nil for keys that should go through the input method as text.
enum TerminalKeys {
    static func bytes(
        keyCode: UInt16, characters: String?, modifiers: NSEvent.ModifierFlags, modes: TerminalEmulator.Modes
    ) -> [UInt8]? {
        let shift = modifiers.contains(.shift), option = modifiers.contains(.option)
        let control = modifiers.contains(.control), command = modifiers.contains(.command)
        /// xterm's modifier number: 1 plus shift 1, option 2, control 4.
        let modifier = 1 + (shift ? 1 : 0) + (option ? 2 : 0) + (control ? 4 : 0)

        func cursor(_ letter: String) -> [UInt8] {
            if modifier > 1 { return Array("\u{1B}[1;\(modifier)\(letter)".utf8) }
            return Array("\u{1B}\(modes.applicationCursor ? "O" : "[")\(letter)".utf8)
        }
        func tilde(_ number: Int) -> [UInt8] {
            Array((modifier > 1 ? "\u{1B}[\(number);\(modifier)~" : "\u{1B}[\(number)~").utf8)
        }
        func function(_ letter: String) -> [UInt8] {
            Array((modifier > 1 ? "\u{1B}[1;\(modifier)\(letter)" : "\u{1B}O\(letter)").utf8)
        }

        switch keyCode {
        case 36, 76:
            // ⇧↩ and ⌥↩ start a new line in shells and in coding agents, without submitting.
            return shift || option ? [0x1B, 0x0D] : [0x0D]
        case 51:
            if command { return [0x15] }
            return option ? [0x1B, 0x7F] : (control ? [0x08] : [0x7F])
        case 117: return tilde(3)
        case 53: return [0x1B]
        case 48: return shift ? Array("\u{1B}[Z".utf8) : [0x09]
        case 123:
            if command { return [0x01] }
            return option && !shift && !control ? Array("\u{1B}b".utf8) : cursor("D")
        case 124:
            if command { return [0x05] }
            return option && !shift && !control ? Array("\u{1B}f".utf8) : cursor("C")
        case 126: return command ? nil : cursor("A")
        case 125: return command ? nil : cursor("B")
        case 115: return cursor("H")
        case 119: return cursor("F")
        case 116: return tilde(5)
        case 121: return tilde(6)
        case 122: return function("P")
        case 120: return function("Q")
        case 99: return function("R")
        case 118: return function("S")
        case 96: return tilde(15)
        case 97: return tilde(17)
        case 98: return tilde(18)
        case 100: return tilde(19)
        case 101: return tilde(20)
        case 109: return tilde(21)
        case 103: return tilde(23)
        case 111: return tilde(24)
        default: break
        }
        if control, !command, let scalar = characters?.lowercased().unicodeScalars.first {
            let byte: UInt8? = switch scalar {
            case "a"..."z": UInt8(scalar.value - 96)
            case " ", "@", "2": 0
            case "[", "3": 0x1B
            case "\\", "4": 0x1C
            case "]", "5": 0x1D
            case "^", "6": 0x1E
            case "_", "-", "/", "7": 0x1F
            default: nil
            }
            if let byte { return option ? [0x1B, byte] : [byte] }
        }
        return nil
    }

    /// Wraps pasted text so shells do not run it line by line, where the program asked for that.
    static func paste(_ text: String, bracketed: Bool) -> [UInt8] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\r").replacingOccurrences(of: "\n", with: "\r")
        // Escape characters in the text could close the bracket early and run what follows.
        let safe = lines.unicodeScalars.filter { $0 == "\r" || $0 == "\t" || ($0.value >= 0x20 && $0.value != 0x7F) }
        var result = String(String.UnicodeScalarView(safe))
        if bracketed { result = "\u{1B}[200~" + result + "\u{1B}[201~" }
        return Array(result.utf8)
    }

    static func quoted(_ path: String) -> String {
        let plain = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/._-+@%"))
        if !path.isEmpty, path.unicodeScalars.allSatisfy(plain.contains) { return path }
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    enum MouseAction { case press, release, move }

    /// `button` is 0 left, 1 middle, 2 right, 3 none, 64 and 65 the wheel. Positions count from 0.
    static func mouse(
        button: Int, action: MouseAction, column: Int, row: Int, modifiers: NSEvent.ModifierFlags, sgr: Bool
    ) -> [UInt8] {
        var code = button + (action == .move ? 32 : 0)
        if modifiers.contains(.option) { code += 8 }
        if modifiers.contains(.control) { code += 16 }
        if sgr { return Array("\u{1B}[<\(code);\(column + 1);\(row + 1)\(action == .release ? "m" : "M")".utf8) }
        if action == .release { code = code & ~3 | 3 }
        return [0x1B, 0x5B, 0x4D, UInt8(clamping: 32 + code), UInt8(clamping: 33 + column), UInt8(clamping: 33 + row)]
    }
}
