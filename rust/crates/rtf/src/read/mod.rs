//! From the source to a document.
//!
//! * `tokens` takes the source apart.
//! * `words` knows what the commands mean for the letters behind them.
//! * `tables` reads the lists of fonts and colours.
//! * `letters` finds letters that are only given as numbers.

mod letters;
mod tables;
mod tokens;
mod words;

use crate::{Document, Head, Lock, Runs, Style};
use std::sync::Arc;
use tables::{ColorTable, FontTable};
use tokens::{Token, Tokens};

/// The file is something else, whatever it is called.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct NotRichText;

pub fn read(source: &str) -> Result<Document, NotRichText> {
    if !source.starts_with("{\\rtf") {
        return Err(NotRichText);
    }
    let mut reader = Reader::new(source);
    for (range, token) in Tokens::new(source) {
        reader.take(range, token);
        if reader.groups.is_empty() {
            break;
        }
    }
    reader.flush();
    for font in &mut reader.head.fonts {
        font.name = crate::head::base_name(&font.name).0.to_owned();
    }
    Ok(Document { head: reader.head, text: reader.text, runs: reader.runs, lock: reader.lock })
}

/// What a group is for.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Purpose {
    Text,
    /// Nobody needs it, or nobody knows it.
    Skipped,
    /// It is written back as it is. That is where it starts.
    Kept(usize),
    Fonts,
    Colors,
    /// What a field does, such as leading to a page of the web.
    Instruction,
}

/// What holds until the group ends.
#[derive(Clone, Debug)]
struct Group {
    purpose: Purpose,
    style: Style,
    /// What `style` was last used as.
    shared: Option<Arc<Style>>,
    /// What the font says already, whatever the commands say.
    font_is: (bool, bool),
    is_bold: bool,
    is_italic: bool,
    charset: i32,
    /// So many letters after a `\u` stand for the same letter, for programs that do not know it.
    stand_ins: usize,
    /// In a list of fonts, the one that is being read.
    is_unknown: bool,
}

struct Reader<'a> {
    source: &'a str,
    head: Head,
    text: String,
    runs: Runs,
    lock: Option<Lock>,
    groups: Vec<Group>,
    /// Letters that are not known yet, because some take two numbers.
    bytes: Vec<u8>,
    /// The first half of a letter.
    half: Option<u16>,
    /// So many letters are still to be left out.
    left_out: usize,
    /// The table for fonts that name none.
    table: i32,
    fonts: FontTable,
    colors: ColorTable,
    instruction: String,
}

impl<'a> Reader<'a> {
    fn new(source: &'a str) -> Self {
        let first = Group {
            purpose: Purpose::Text,
            style: Style { size: 24, ..Style::new() },
            shared: None,
            font_is: (false, false),
            is_bold: false,
            is_italic: false,
            charset: 1,
            stand_ins: 1,
            is_unknown: false,
        };
        Self {
            source,
            head: Head::default(),
            text: String::new(),
            runs: Runs::default(),
            lock: None,
            groups: vec![first],
            bytes: Vec::new(),
            half: None,
            left_out: 0,
            table: 1252,
            fonts: FontTable::default(),
            colors: ColorTable::default(),
            instruction: String::new(),
        }
    }

    fn group(&mut self) -> &mut Group {
        self.groups.last_mut().expect("reading ends with the last group")
    }

    fn take(&mut self, range: std::ops::Range<usize>, token: Token) {
        if !matches!(token, Token::Byte(_)) {
            self.flush();
        }
        // Pictures count wherever they are, because saving would lose them.
        if matches!(token, Token::Word("pict" | "object" | "NeXTGraphic", _)) {
            self.lock = Some(Lock::Objects);
        }
        match token {
            Token::Open => {
                self.left_out = 0;
                let mut inner = self.group().clone();
                inner.is_unknown = false;
                if matches!(inner.purpose, Purpose::Kept(_)) {
                    inner.purpose = Purpose::Skipped;
                }
                // The first group is the document itself.
                if range.start > 0 {
                    self.groups.push(inner);
                }
            }
            Token::Close => {
                self.left_out = 0;
                self.close(range.end);
            }
            Token::Word("u", Some(number)) => self.letter(number),
            Token::Word("bin", _) => {}
            _ if self.left_out > 0 && !matches!(token, Token::Text(_)) => self.left_out -= 1,
            Token::Word(name, number) => self.word(range.start, name, number),
            Token::Symbol('*') => self.group().is_unknown = true,
            Token::Symbol(symbol) => self.symbol(symbol),
            Token::Byte(byte) => self.byte(byte),
            Token::Text(text) => {
                let known = text.char_indices().nth(self.left_out).map_or(text.len(), |(index, _)| index);
                self.left_out -= text[..known].chars().count();
                self.write(&text[known..]);
            }
        }
    }

    fn close(&mut self, end: usize) {
        let Some(closed) = self.groups.pop() else { return };
        match closed.purpose {
            Purpose::Kept(start) => self.head.kept.push(self.source[start..end].to_owned()),
            Purpose::Fonts => self.fonts.end(&mut self.head.fonts),
            Purpose::Instruction => {
                let is_over = self.groups.last().is_none_or(|group| group.purpose != Purpose::Instruction);
                if let Some(link) = address(&self.instruction).filter(|_| is_over) {
                    self.group().style.link = Some(link.into());
                    self.group().shared = None;
                }
                if is_over {
                    self.instruction.clear();
                }
            }
            _ => {}
        }
    }

    /// `\u8211`
    fn letter(&mut self, number: i32) {
        self.left_out = self.group().stand_ins;
        // Numbers above 32767 are written as negative ones.
        let unit = number as u16;
        let units = [self.half.take().unwrap_or_default(), unit];
        if (0xd800..0xdc00).contains(&unit) {
            self.half = Some(unit);
            return;
        }
        let font = self.group().style.font.clone();
        // Fonts of pictures have their signs here.
        if unit & 0xff00 == 0xf000
            && let Some(sign) = letters::picture(unit as u8, &font)
        {
            return self.write(sign.encode_utf8(&mut [0; 4]));
        }
        let units = if units[0] == 0 { &units[1..] } else { &units[..] };
        for letter in char::decode_utf16(units.iter().copied()).flatten() {
            self.write(letter.encode_utf8(&mut [0; 4]));
        }
    }

    fn byte(&mut self, byte: u8) {
        let font = self.group().style.font.clone();
        match letters::picture(byte, &font) {
            Some(sign) => {
                self.flush();
                self.write(sign.encode_utf8(&mut [0; 4]));
            }
            None => self.bytes.push(byte),
        }
    }

    fn flush(&mut self) {
        if self.bytes.is_empty() {
            return;
        }
        let bytes = std::mem::take(&mut self.bytes);
        let usual = self.table;
        let table = self.groups.last().map_or(usual, |group| letters::table_of(group.charset, usual));
        self.write(&letters::decode(&bytes, table));
    }

    /// Letters go wherever the group says.
    fn write(&mut self, letters: &str) {
        let Some(group) = self.groups.last_mut().filter(|_| !letters.is_empty()) else { return };
        match group.purpose {
            Purpose::Text => {
                let style = group.shared.get_or_insert_with(|| {
                    let mut style = group.style.clone();
                    style.bold = group.is_bold || group.font_is.0;
                    style.italic = group.is_italic || group.font_is.1;
                    Arc::new(style)
                });
                self.runs.push(letters.len(), style.clone());
                self.text.push_str(letters);
            }
            Purpose::Fonts if !group.is_unknown => self.fonts.name(letters, &mut self.head.fonts),
            Purpose::Colors => self.colors.text(letters, &mut self.head.colors),
            Purpose::Instruction => self.instruction.push_str(letters),
            _ => {}
        }
    }

    fn symbol(&mut self, symbol: char) {
        match symbol {
            '\\' | '{' | '}' => self.write(symbol.encode_utf8(&mut [0; 4])),
            '~' => self.write("\u{a0}"),
            '_' => self.write("\u{2011}"),
            '-' => self.write("\u{ad}"),
            '\n' | '\r' => self.write("\n"),
            '\t' => self.write("\t"),
            _ => {}
        }
    }
}

/// `HYPERLINK "https://example.org"`
fn address(instruction: &str) -> Option<&str> {
    let rest = instruction.trim().strip_prefix("HYPERLINK")?.trim_start();
    let link = match rest.strip_prefix('"') {
        Some(quoted) => quoted.split('"').next()?,
        None => rest.split_whitespace().next()?,
    };
    // `\l` leads to a place in the same file.
    (!link.is_empty() && !link.starts_with('\\')).then_some(link)
}
