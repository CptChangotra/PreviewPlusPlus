import Foundation

/// Splits a terminal's output into text and control sequences. Sequences can arrive cut at any byte.
struct TerminalParser: Sendable {
    private enum State { case ground, escape, escapeIntermediate, csi, osc, ignoredString }

    private var state = State.ground
    private var utf8: UInt32 = 0
    private var utf8Remaining = 0
    private var utf8Minimum: UInt32 = 0
    private var intermediate: UInt8?
    private var prefix: UInt8?
    private var parameters: [[Int]] = []
    private var hasParameter = false
    private var string: [UInt8] = []
    private var sawEscape = false

    mutating func consume(_ byte: UInt8, into terminal: inout TerminalEmulator) {
        switch state {
        case .osc, .ignoredString: return string(byte, &terminal)
        default: break
        }
        if utf8Remaining > 0 {
            if byte & 0xC0 == 0x80 {
                utf8 = utf8 << 6 | UInt32(byte & 0x3F)
                utf8Remaining -= 1
                if utf8Remaining == 0 {
                    let scalar = utf8 >= utf8Minimum ? Unicode.Scalar(utf8) : nil
                    terminal.print(scalar ?? "\u{FFFD}")
                }
                return
            }
            utf8Remaining = 0
            terminal.print("\u{FFFD}")
        }
        if byte < 0x20 {
            switch byte {
            case 0x1B:
                begin(.escape)
            case 0x18, 0x1A: state = .ground
            default: terminal.control(byte)
            }
            return
        }
        switch state {
        case .ground: text(byte, &terminal)
        case .escape: escape(byte, &terminal)
        case .escapeIntermediate:
            if byte < 0x30 { return }
            state = .ground
            terminal.escape(byte, intermediate: intermediate)
        case .csi: csi(byte, &terminal)
        case .osc, .ignoredString: break
        }
    }

    private mutating func begin(_ next: State) {
        state = next
        intermediate = nil
        prefix = nil
        parameters.removeAll(keepingCapacity: true)
        hasParameter = false
        string.removeAll(keepingCapacity: true)
        sawEscape = false
    }

    private mutating func text(_ byte: UInt8, _ terminal: inout TerminalEmulator) {
        switch byte {
        case 0x20..<0x7F: terminal.print(Unicode.Scalar(byte))
        case 0x7F: break
        case 0xC2...0xDF: (utf8, utf8Remaining, utf8Minimum) = (UInt32(byte & 0x1F), 1, 0x80)
        case 0xE0...0xEF: (utf8, utf8Remaining, utf8Minimum) = (UInt32(byte & 0x0F), 2, 0x800)
        case 0xF0...0xF4: (utf8, utf8Remaining, utf8Minimum) = (UInt32(byte & 0x07), 3, 0x10000)
        default: terminal.print("\u{FFFD}")
        }
    }

    private mutating func escape(_ byte: UInt8, _ terminal: inout TerminalEmulator) {
        switch byte {
        case UInt8(ascii: "["): begin(.csi)
        case UInt8(ascii: "]"): begin(.osc)
        case UInt8(ascii: "P"), UInt8(ascii: "X"), UInt8(ascii: "^"), UInt8(ascii: "_"): begin(.ignoredString)
        case 0x20...0x2F:
            intermediate = byte
            state = .escapeIntermediate
        default:
            state = .ground
            terminal.escape(byte, intermediate: nil)
        }
    }

    private mutating func csi(_ byte: UInt8, _ terminal: inout TerminalEmulator) {
        switch byte {
        case 0x30...0x39:
            if !hasParameter {
                parameters.append([0])
                hasParameter = true
            }
            guard parameters.count <= 64 else { return }
            let last = parameters.count - 1, part = parameters[last].count - 1
            parameters[last][part] = min(parameters[last][part] * 10 + Int(byte - 0x30), 1_000_000)
        case UInt8(ascii: ";"):
            if !hasParameter { parameters.append([0]) }
            hasParameter = false
        case UInt8(ascii: ":"):
            if !hasParameter {
                parameters.append([0])
                hasParameter = true
            }
            guard parameters[parameters.count - 1].count < 16 else { return }
            parameters[parameters.count - 1].append(0)
        case 0x3C...0x3F: prefix = byte
        case 0x20...0x2F: intermediate = byte
        case 0x40...0x7E:
            state = .ground
            terminal.csi(byte, parameters: parameters, prefix: prefix, intermediate: intermediate)
        default: break
        }
    }

    /// Titles and the like end with BEL or ESC \. Kinds this terminal has no use for are read past.
    private mutating func string(_ byte: UInt8, _ terminal: inout TerminalEmulator) {
        if sawEscape {
            finishString(&terminal)
            if byte != UInt8(ascii: "\\") {
                begin(.escape)
                consume(byte, into: &terminal)
            }
            return
        }
        switch byte {
        case 0x1B: sawEscape = true
        case 0x07 where state == .osc: finishString(&terminal)
        case 0x18, 0x1A: begin(.ground)
        default: if string.count < 4096 { string.append(byte) }
        }
    }

    private mutating func finishString(_ terminal: inout TerminalEmulator) {
        let finished = state == .osc ? String(decoding: string, as: UTF8.self) : nil
        begin(.ground)
        if let finished { terminal.osc(finished) }
    }
}
