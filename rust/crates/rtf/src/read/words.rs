//! What commands mean for the letters behind them.

use super::{Purpose, Reader};
use crate::{Align, Lock, Paragraph, Shift, Style, head::base_name, style::LineHeight};
use std::sync::Arc;

/// The page as a whole.
const PAGE: [&str; 14] = [
    "paperw",
    "paperh",
    "margl",
    "margr",
    "margt",
    "margb",
    "gutter",
    "landscape",
    "facingp",
    "deftab",
    "vieww",
    "viewh",
    "viewkind",
    "viewscale",
];

/// Written back as they are.
const KEPT: [&str; 10] =
    ["stylesheet", "info", "header", "headerl", "headerr", "headerf", "footer", "footerl", "footerr", "footerf"];

/// Nobody misses them.
const SKIPPED: [&str; 9] = ["xe", "tc", "rxe", "nonshppict", "pict", "object", "listtable", "private", "nextfile"];

impl Reader<'_> {
    pub(super) fn word(&mut self, start: usize, name: &str, number: Option<i32>) {
        let is_on = number != Some(0);
        let value = number.unwrap_or(0);
        if self.destination(start, name) {
            return;
        }
        match self.group().purpose {
            Purpose::Text => {}
            Purpose::Fonts => return self.fonts.word(name, number),
            Purpose::Colors => return self.colors.word(name, number),
            _ => return,
        }
        if self.special_letter(name) || self.of_document(name, number) || self.of_paragraph(name, value) {
            return;
        }
        let colors = |index: i32| usize::try_from(index).ok();
        match name {
            "uc" => self.group().stand_ins = usize::try_from(value).unwrap_or(1),
            "f" => return self.font(value),
            "plain" => {
                let old = self.group();
                old.style = Style { size: 24, paragraph: old.style.paragraph.clone(), ..Style::new() };
                (old.is_bold, old.is_italic) = (false, false);
                let usual = self.head.default_font;
                return self.font(usual);
            }
            "fs" => self.group().style.size = value.clamp(2, 3276) as u16,
            "b" => self.group().is_bold = is_on,
            "i" => self.group().is_italic = is_on,
            "ul" | "uld" | "uldb" | "ulw" | "uldash" | "uldashd" | "uldashdd" | "ulth" | "ulwave" => {
                self.group().style.underline = is_on;
            }
            "ulnone" => self.group().style.underline = false,
            "strike" | "striked" => self.group().style.strike = is_on,
            "super" => self.group().style.shift = if is_on { Shift::Superscript } else { Shift::None },
            "sub" => self.group().style.shift = if is_on { Shift::Subscript } else { Shift::None },
            "nosupersub" => self.group().style.shift = Shift::None,
            "cf" => {
                let color = colors(value).and_then(|index| self.head.colors.get(index).copied().flatten());
                self.group().style.color = color;
            }
            "cb" | "highlight" | "chcbpat" => {
                let color = colors(value).and_then(|index| self.head.colors.get(index).copied().flatten());
                self.group().style.background = color;
            }
            _ => return,
        }
        self.group().shared = None;
    }

    /// Whether the command says what its group is for.
    fn destination(&mut self, start: usize, name: &str) -> bool {
        let group = self.group();
        let is_unknown = std::mem::take(&mut group.is_unknown);
        if group.purpose != Purpose::Text {
            return false;
        }
        let purpose = match name {
            "fonttbl" => Purpose::Fonts,
            "colortbl" => Purpose::Colors,
            "fldinst" => Purpose::Instruction,
            "footnote" => {
                self.lock.get_or_insert(Lock::Layout);
                Purpose::Skipped
            }
            _ if KEPT.contains(&name) => {
                // The group starts with its bracket.
                Purpose::Kept(self.source[..start].rfind('{').unwrap_or(start))
            }
            _ if SKIPPED.contains(&name) || is_unknown => Purpose::Skipped,
            _ => return false,
        };
        self.group().purpose = purpose;
        true
    }

    fn special_letter(&mut self, name: &str) -> bool {
        let letter = match name {
            "par" | "sect" | "row" => "\n",
            "line" => "\u{2028}",
            "page" => "\u{c}",
            "tab" | "cell" | "nestcell" => "\t",
            "emdash" => "—",
            "endash" => "–",
            "emspace" => "\u{2003}",
            "enspace" => "\u{2002}",
            "bullet" => "•",
            "lquote" => "‘",
            "rquote" => "’",
            "ldblquote" => "“",
            "rdblquote" => "”",
            _ => return false,
        };
        self.write(letter);
        true
    }

    fn of_document(&mut self, name: &str, number: Option<i32>) -> bool {
        match (name, number) {
            ("mac", _) => self.table = 10000,
            ("ansicpg", Some(table)) => self.table = table,
            ("deff", Some(number)) => {
                self.head.default_font = number;
            }
            ("readonly" | "readprot", number) if number != Some(0) => {
                self.lock.get_or_insert(Lock::ReadOnly);
            }
            ("trowd" | "intbl", _) => {
                self.lock.get_or_insert(Lock::Layout);
            }
            _ if PAGE.contains(&name) => {
                let number = number.map(|number| number.to_string()).unwrap_or_default();
                self.head.page.push_str(&format!("\\{name}{number}"));
            }
            _ => return false,
        }
        true
    }

    fn of_paragraph(&mut self, name: &str, value: i32) -> bool {
        let paragraph = &self.group().style.paragraph;
        let mut changed = Paragraph::clone(paragraph);
        match name {
            "pard" => changed = Paragraph::default(),
            "ql" => changed.align = Align::Left,
            "qc" => changed.align = Align::Center,
            "qr" => changed.align = Align::Right,
            "qj" => changed.align = Align::Justified,
            "li" => changed.left = value,
            "ri" => changed.right = value,
            "fi" => changed.first = value,
            "sb" => changed.before = value,
            "sa" => changed.after = value,
            "sl" if value < 0 => changed.line = LineHeight::Exactly(-value),
            "sl" => changed.line = if value == 0 { LineHeight::Normal } else { LineHeight::AtLeast(value) },
            "slmult" => {
                if let (1, LineHeight::AtLeast(times)) = (value, changed.line) {
                    changed.line = LineHeight::Times(times);
                }
            }
            "tx" => changed.tabs.push(value),
            _ => return false,
        }
        self.group().style.paragraph = Arc::new(changed);
        self.group().shared = None;
        true
    }

    fn font(&mut self, number: i32) {
        let known = self.head.font(number).map(|font| {
            let (family, bold, italic) = base_name(&font.name);
            (Arc::from(family), (bold, italic), font.charset)
        });
        let group = self.group();
        (group.style.font, group.font_is, group.charset) =
            known.unwrap_or_else(|| (Style::DEFAULT_FONT.into(), (false, false), 1));
        group.shared = None;
    }
}
