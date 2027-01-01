import Foundation

/// One character position. Text is stored as a scalar, or as an index into the emulator's table of
/// longer clusters, so a full scrollback stays a flat block of memory.
struct TerminalCell: Equatable, Sendable {
    static let clusterBit: UInt32 = 0x8000_0000

    var code: UInt32 = 0
    var style = TerminalStyle()
    /// 1 for normal text, 2 for a wide character, 0 for the second half of one.
    var width: UInt8 = 1

    var isBlank: Bool { code == 0 || code == 32 }

    /// The last column of a line when a wide character didn't fit there and went on to the next one. No text of its own.
    static let gap = TerminalCell(code: 0x7FFF_FFFF, width: 0)
}

struct TerminalStyle: Equatable, Sendable {
    struct Flags: OptionSet, Sendable {
        let rawValue: UInt16
        static let bold = Flags(rawValue: 1)
        static let faint = Flags(rawValue: 2)
        static let italic = Flags(rawValue: 4)
        static let underline = Flags(rawValue: 8)
        static let inverse = Flags(rawValue: 16)
        static let hidden = Flags(rawValue: 32)
        static let strike = Flags(rawValue: 64)
    }

    var foreground = TerminalColor.standard
    var background = TerminalColor.standard
    var flags: Flags = []
}

/// The default colour, one of the 256 palette entries, or 24-bit RGB, in four bytes.
struct TerminalColor: Equatable, Hashable, Sendable {
    var raw: UInt32
    static let standard = TerminalColor(raw: 0)
    static func palette(_ index: Int) -> TerminalColor { TerminalColor(raw: 0x0100_0000 | UInt32(index & 0xFF)) }
    static func rgb(_ r: Int, _ g: Int, _ b: Int) -> TerminalColor {
        TerminalColor(raw: 0x0200_0000 | UInt32(r & 0xFF) << 16 | UInt32(g & 0xFF) << 8 | UInt32(b & 0xFF))
    }

    var paletteIndex: Int? { raw >> 24 == 1 ? Int(raw & 0xFF) : nil }
    /// The RGB of a 24-bit colour, or of the fixed part (16 and up) of the 256-colour palette.
    var fixedRGB: (r: Int, g: Int, b: Int)? {
        if raw >> 24 == 2 { return (Int(raw >> 16 & 0xFF), Int(raw >> 8 & 0xFF), Int(raw & 0xFF)) }
        guard let index = paletteIndex, index >= 16 else { return nil }
        if index >= 232 {
            let level = 8 + (index - 232) * 10
            return (level, level, level)
        }
        let steps = [0, 95, 135, 175, 215, 255]
        let cube = index - 16
        return (steps[cube / 36], steps[cube / 6 % 6], steps[cube % 6])
    }
}

struct TerminalLine: Equatable, Sendable {
    /// Cells that were never written are left out at the end.
    var cells: [TerminalCell] = []
    /// The text ran past the right edge and goes on in the next line.
    var wraps = false

    subscript(column: Int) -> TerminalCell {
        column < cells.count ? cells[column] : TerminalCell()
    }

    mutating func set(_ cell: TerminalCell, at column: Int) {
        if column >= cells.count { cells.append(contentsOf: repeatElement(TerminalCell(), count: column - cells.count + 1)) }
        cells[column] = cell
    }

    mutating func fill(_ range: Range<Int>, with cell: TerminalCell) {
        guard !range.isEmpty else { return }
        if cell == TerminalCell(), range.upperBound >= cells.count {
            if range.lowerBound < cells.count { cells.removeSubrange(range.lowerBound...) }
            return
        }
        if range.upperBound > cells.count {
            cells.append(contentsOf: repeatElement(TerminalCell(), count: range.upperBound - cells.count))
        }
        for column in range { cells[column] = cell }
    }

    /// How many cells hold something worth keeping when the width changes.
    var contentLength: Int {
        var length = cells.count
        while length > 0, cells[length - 1] == TerminalCell() { length -= 1 }
        return length
    }
}

enum TerminalWidth {
    /// Columns a scalar takes: 0 joins the previous one.
    static func of(_ scalar: Unicode.Scalar) -> Int {
        let value = scalar.value
        if value < 0x300 { return 1 }
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .enclosingMark, .format: return 0
        default: break
        }
        if value == 0x200B || (0xFE00...0xFE0F).contains(value) || (0x1F3FB...0x1F3FF).contains(value) { return 0 }
        if scalar.properties.isEmojiPresentation { return 2 }
        switch value {
        case 0x1100...0x115F, 0x2E80...0x303E, 0x3041...0x33FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xA000...0xA4CF,
             0xA960...0xA97F, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE10...0xFE19, 0xFE30...0xFE6F, 0xFF00...0xFF60,
             0xFFE0...0xFFE6, 0x17000...0x18CFF, 0x1B000...0x1B2FF, 0x1F300...0x1F64F, 0x1F900...0x1F9FF,
             0x1FA70...0x1FAFF, 0x20000...0x3FFFD: return 2
        default: return 1
        }
    }
}
