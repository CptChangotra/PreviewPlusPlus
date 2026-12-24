//! Splits a terminal's output into text and control sequences (Swift: TerminalParser.swift).
//! Sequences can arrive cut at any byte.

use crate::Emulator;

/// What a broken character is shown as.
const BROKEN: char = '\u{FFFD}';
/// Longer strings and more numbers than these come from nobody who means well.
const MAX_STRING: usize = 4096;
const MAX_PARAMETERS: usize = 64;
const MAX_PARTS: usize = 16;
const MAX_NUMBER: usize = 1_000_000;

/// The numbers of a sequence, separated by `;`. Each may have parts, separated by `:`.
pub type Parameters = [Vec<usize>];

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
enum State {
    #[default]
    Ground,
    Escape,
    EscapeIntermediate,
    /// `ESC [`
    Csi,
    /// `ESC ]`
    Osc,
    /// Kinds this terminal has no use for are read past.
    IgnoredString,
}

#[derive(Clone, Debug, Default)]
pub struct Parser {
    state: State,
    character: Character,
    intermediate: Option<u8>,
    prefix: Option<u8>,
    parameters: Vec<Vec<usize>>,
    has_parameter: bool,
    string: Vec<u8>,
    saw_escape: bool,
}

/// The bytes of a character that has not arrived completely.
#[derive(Clone, Copy, Debug, Default)]
struct Character {
    code: u32,
    missing: u8,
    /// Smaller codes have shorter forms, so this one is not valid.
    minimum: u32,
}

impl Parser {
    pub fn consume(&mut self, byte: u8, terminal: &mut Emulator) {
        if matches!(self.state, State::Osc | State::IgnoredString) {
            return self.string(byte, terminal);
        }
        if self.character.missing > 0 {
            if byte & 0xC0 == 0x80 {
                self.character.code = self.character.code << 6 | u32::from(byte & 0x3F);
                self.character.missing -= 1;
                if self.character.missing == 0 {
                    let Character { code, minimum, .. } = self.character;
                    terminal.print(char::from_u32(code).filter(|_| code >= minimum).unwrap_or(BROKEN));
                }
                return;
            }
            self.character.missing = 0;
            terminal.print(BROKEN);
        }
        match byte {
            0x1B => self.begin(State::Escape),
            0x18 | 0x1A => self.state = State::Ground,
            0..0x20 => terminal.control(byte),
            _ => match self.state {
                State::Ground => self.text(byte, terminal),
                State::Escape => self.escape(byte, terminal),
                State::EscapeIntermediate if byte >= 0x30 => {
                    self.state = State::Ground;
                    terminal.escape(byte, self.intermediate);
                }
                State::Csi => self.csi(byte, terminal),
                State::EscapeIntermediate | State::Osc | State::IgnoredString => {}
            },
        }
    }

    fn begin(&mut self, next: State) {
        self.state = next;
        self.intermediate = None;
        self.prefix = None;
        self.parameters.clear();
        self.has_parameter = false;
        self.string.clear();
        self.saw_escape = false;
    }

    fn text(&mut self, byte: u8, terminal: &mut Emulator) {
        let (code, missing, minimum) = match byte {
            0x7F => return,
            0x20..0x7F => return terminal.print(char::from(byte)),
            0xC2..=0xDF => (byte & 0x1F, 1, 0x80),
            0xE0..=0xEF => (byte & 0x0F, 2, 0x800),
            0xF0..=0xF4 => (byte & 0x07, 3, 0x1_0000),
            _ => return terminal.print(BROKEN),
        };
        self.character = Character { code: u32::from(code), missing, minimum };
    }

    fn escape(&mut self, byte: u8, terminal: &mut Emulator) {
        match byte {
            b'[' => self.begin(State::Csi),
            b']' => self.begin(State::Osc),
            b'P' | b'X' | b'^' | b'_' => self.begin(State::IgnoredString),
            0x20..=0x2F => {
                self.intermediate = Some(byte);
                self.state = State::EscapeIntermediate;
            }
            _ => {
                self.state = State::Ground;
                terminal.escape(byte, None);
            }
        }
    }

    fn csi(&mut self, byte: u8, terminal: &mut Emulator) {
        match byte {
            b'0'..=b'9' => {
                self.begin_parameter();
                if self.parameters.len() <= MAX_PARAMETERS
                    && let Some(number) = self.parameters.last_mut().and_then(|parts| parts.last_mut())
                {
                    *number = (*number * 10 + usize::from(byte - b'0')).min(MAX_NUMBER);
                }
            }
            b';' => {
                self.begin_parameter();
                self.has_parameter = false;
            }
            b':' => {
                self.begin_parameter();
                if let Some(parts) = self.parameters.last_mut().filter(|parts| parts.len() < MAX_PARTS) {
                    parts.push(0);
                }
            }
            0x3C..=0x3F => self.prefix = Some(byte),
            0x20..=0x2F => self.intermediate = Some(byte),
            0x40..=0x7E => {
                self.state = State::Ground;
                terminal.csi(byte, &self.parameters, self.prefix, self.intermediate);
            }
            _ => {}
        }
    }

    fn begin_parameter(&mut self) {
        if !self.has_parameter {
            // One more than is used, so that the last one stays recognisable as too much.
            if self.parameters.len() <= MAX_PARAMETERS {
                self.parameters.push(vec![0]);
            }
            self.has_parameter = true;
        }
    }

    /// Titles and the like end with BEL or `ESC \`.
    fn string(&mut self, byte: u8, terminal: &mut Emulator) {
        if self.saw_escape {
            self.finish_string(terminal);
            if byte != b'\\' {
                self.begin(State::Escape);
                self.consume(byte, terminal);
            }
            return;
        }
        match byte {
            0x1B => self.saw_escape = true,
            0x07 if self.state == State::Osc => self.finish_string(terminal),
            0x18 | 0x1A => self.begin(State::Ground),
            _ if self.string.len() < MAX_STRING => self.string.push(byte),
            _ => {}
        }
    }

    fn finish_string(&mut self, terminal: &mut Emulator) {
        if self.state == State::Osc {
            terminal.osc(&String::from_utf8_lossy(&self.string));
        }
        self.begin(State::Ground);
    }
}
