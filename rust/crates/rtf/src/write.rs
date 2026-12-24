//! From a document to the source.

use crate::{Align, Head, LineHeight, Paragraph, Runs, Shift, Style, style::Color};
use std::sync::Arc;

/// `runs` has to be as long as `text`.
pub fn write(head: &Head, text: &str, runs: &Runs) -> String {
    let mut head = head.clone();
    if head.fonts.is_empty() {
        head.number_of(Style::DEFAULT_FONT);
    }
    let mut writer = Writer { head, body: String::with_capacity(text.len() * 2), now: None, is_glued: false };
    for (range, style) in runs.iter() {
        writer.run(&text[range], style);
    }
    writer.close_link();
    let Writer { head, body, .. } = writer;
    format!("{}{body}}}", start(&head))
}

fn start(head: &Head) -> String {
    let mut start = format!("{{\\rtf1\\ansi\\ansicpg1252\\deff{}\n{{\\fonttbl", head.default_font);
    for font in &head.fonts {
        let mut name = String::new();
        escape(&font.name, &mut name);
        start.push_str(&format!("{{\\f{}\\{}\\fcharset{} {name};}}", font.number, font.class, font.charset));
    }
    start.push_str("}\n{\\colortbl;");
    for color in head.colors.iter().skip(1) {
        if let Some(Color(red, green, blue)) = color {
            start.push_str(&format!("\\red{red}\\green{green}\\blue{blue}"));
        }
        start.push(';');
    }
    start.push_str("}\n");
    for group in &head.kept {
        start.push_str(group);
        start.push('\n');
    }
    if !head.page.is_empty() {
        start.push_str(&head.page);
        start.push('\n');
    }
    // From here on, letters have no others that stand for them.
    start.push_str("\\uc0\n");
    start
}

struct Writer {
    head: Head,
    body: String,
    /// What was written last.
    now: Option<Arc<Style>>,
    /// A command was written last, and a letter behind it would become a part of it.
    is_glued: bool,
}

impl Writer {
    fn command(&mut self, command: &str) {
        self.body.push_str(command);
        self.is_glued = true;
    }

    fn run(&mut self, text: &str, style: &Arc<Style>) {
        let before = self.now.take();
        let is_same = |same: fn(&Style, &Style) -> bool| before.as_ref().is_some_and(|before| same(before, style));
        let is_same_link = before.as_ref().map_or(style.link.is_none(), |before| before.link == style.link);
        if !is_same_link {
            if before.as_ref().is_some_and(|before| before.link.is_some()) {
                self.body.push_str("}}");
                self.is_glued = false;
            }
            if let Some(link) = &style.link {
                let mut address = String::new();
                escape(&link.replace('"', "%22"), &mut address);
                self.body.push_str(&format!("{{\\field{{\\*\\fldinst{{HYPERLINK \"{address}\"}}}}{{\\fldrslt"));
                self.is_glued = true;
            }
        }
        if !is_same(|before, now| before.paragraph == now.paragraph) {
            self.paragraph(&style.paragraph);
        }
        // Whatever was said inside a link has ended with it.
        self.letters(if is_same_link { before.as_deref() } else { None }, style);
        self.now = Some(style.clone());
        for letter in text.chars() {
            self.letter(letter);
        }
    }

    fn close_link(&mut self) {
        if self.now.take().is_some_and(|style| style.link.is_some()) {
            self.body.push_str("}}");
        }
    }

    fn paragraph(&mut self, paragraph: &Paragraph) {
        let align = match paragraph.align {
            Align::Left => "\\ql",
            Align::Center => "\\qc",
            Align::Right => "\\qr",
            Align::Justified => "\\qj",
        };
        self.command(&format!("\\pard{align}"));
        for tab in &paragraph.tabs {
            self.command(&format!("\\tx{tab}"));
        }
        let lengths = [
            ("li", paragraph.left),
            ("ri", paragraph.right),
            ("fi", paragraph.first),
            ("sb", paragraph.before),
            ("sa", paragraph.after),
        ];
        for (name, length) in lengths.into_iter().filter(|(_, length)| *length != 0) {
            self.command(&format!("\\{name}{length}"));
        }
        match paragraph.line {
            LineHeight::Normal => {}
            LineHeight::Times(times) => self.command(&format!("\\sl{times}\\slmult1")),
            LineHeight::AtLeast(height) => self.command(&format!("\\sl{height}\\slmult0")),
            LineHeight::Exactly(height) => self.command(&format!("\\sl-{height}\\slmult0")),
        }
    }

    /// Only what is not said yet.
    fn letters(&mut self, before: Option<&Style>, style: &Style) {
        let is_new = |same: fn(&Style, &Style) -> bool| before.is_none_or(|before| !same(before, style));
        if is_new(|before, now| before.font == now.font) {
            let number = self.head.number_of(&style.font);
            self.command(&format!("\\f{number}"));
        }
        let switch = |name: &str, is_on: bool| format!("\\{name}{}", if is_on { "" } else { "0" });
        if is_new(|before, now| before.bold == now.bold) {
            self.command(&switch("b", style.bold));
        }
        if is_new(|before, now| before.italic == now.italic) {
            self.command(&switch("i", style.italic));
        }
        if is_new(|before, now| before.size == now.size) {
            self.command(&format!("\\fs{}", style.size));
        }
        if is_new(|before, now| before.underline == now.underline) {
            self.command(if style.underline { "\\ul" } else { "\\ulnone" });
        }
        if is_new(|before, now| before.strike == now.strike) {
            self.command(&switch("strike", style.strike));
        }
        if is_new(|before, now| before.shift == now.shift) {
            self.command(match style.shift {
                Shift::None => "\\nosupersub",
                Shift::Superscript => "\\super",
                Shift::Subscript => "\\sub",
            });
        }
        if is_new(|before, now| before.color == now.color) {
            let index = style.color.map_or(0, |color| self.head.index_of(color));
            self.command(&format!("\\cf{index}"));
        }
        if is_new(|before, now| before.background == now.background) {
            let index = style.background.map_or(0, |color| self.head.index_of(color));
            // Macs know the first one, Word the second one.
            self.command(&format!("\\cb{index}\\highlight{index}"));
        }
    }

    fn letter(&mut self, letter: char) {
        let command = match letter {
            '\n' => "\\par\n",
            '\t' => "\\tab",
            '\u{2028}' => "\\line",
            '\u{c}' => "\\page",
            '\u{a0}' => "\\~",
            '\u{2011}' => "\\_",
            '\u{ad}' => "\\-",
            _ => {
                if self.is_glued {
                    self.body.push(' ');
                }
                escape(letter.encode_utf8(&mut [0; 4]), &mut self.body);
                // `\u8211` has its space already.
                self.is_glued = false;
                return;
            }
        };
        self.body.push_str(command);
        self.is_glued = matches!(letter, '\t' | '\u{2028}' | '\u{c}');
    }
}

fn escape(text: &str, source: &mut String) {
    for letter in text.chars() {
        match letter {
            '\\' | '{' | '}' => source.extend(['\\', letter]),
            ' '..='~' => source.push(letter),
            _ if letter.is_ascii() => {}
            _ => {
                for unit in letter.encode_utf16(&mut [0; 2]) {
                    source.push_str(&format!("\\u{} ", *unit as i16));
                }
            }
        }
    }
}
