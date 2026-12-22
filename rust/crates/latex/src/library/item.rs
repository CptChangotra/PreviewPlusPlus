//! One line of the library.
//!
//! ```text
//! \frac{▢}{▢}  fraction; divide; over; \dfrac => \tfrac{a}{b}
//! ```
//!
//! First comes the LaTeX, with a `▢` for everything that is to be filled in, or `@pmatrix` for
//! a table. After two spaces follow its name and other words to find it by, among them commands
//! that do the same. The LaTeX after `=>` is for the picture, if it should not be the item itself.

use crate::{
    generate::table,
    knowledge::{Command, Part, Type},
};
use std::borrow::Cow;

/// Something that is to be filled in.
pub const SLOT: char = '▢';
/// What is shown there. The page gives it its colour.
pub const BOX: &str = "\\class{empty-box}{\\square}";

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Item {
    text: Cow<'static, str>,
    name: Cow<'static, str>,
    words: Vec<&'static str>,
    /// What it can be found by, its name first, in small letters.
    lower_words: Vec<String>,
    icon: Option<&'static str>,
}

/// What an item inserts.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Template<'a> {
    Formula(&'a str),
    /// The name of an environment. How large it gets is still to be chosen.
    Table(&'a str),
}

impl Item {
    pub(super) fn read(line: &'static str) -> Self {
        let (text, rest) = line.split_once("  ").unwrap_or((line, ""));
        let (words, icon) = match rest.split_once("=> ") {
            Some((words, icon)) => (words, Some(icon)),
            None => (rest, None),
        };
        let mut words = words.split(';').map(str::trim).filter(|word| !word.is_empty());
        let name = words.next().unwrap_or_default();
        let mut words: Vec<&str> = words.collect();
        if text.starts_with('@') {
            // Those who know LaTeX look for tables this way.
            words.push("\\begin");
        }
        let phrases = std::iter::once(&name).chain(&words).filter(|word| !word.starts_with('\\'));
        let lower_words = phrases.map(|word| word.to_lowercase()).collect();
        Self { text: text.into(), name: name.into(), words, lower_words, icon }
    }

    /// For a command that has no line of its own.
    pub(super) fn from_command(command: &'static Command) -> Self {
        let slot = |part: &Part| if part.kind == Type::Bracket { "(".to_owned() } else { format!("{{{SLOT}}}") };
        let slots: String = command.required().map(slot).collect();
        let name = format!("\\{}", command.name);
        // Space and line breaks cannot be seen.
        let is_invisible = command.required().any(|part| part.kind == Type::Length)
            || matches!(command.name, "limits" | "nolimits" | "newline");
        Self {
            text: format!("{name}{slots}").into(),
            name: name.into(),
            words: Vec::new(),
            lower_words: Vec::new(),
            icon: is_invisible.then_some(""),
        }
    }

    pub fn kind(&self) -> Template<'_> {
        match self.text.strip_prefix('@') {
            Some(environment) => Template::Table(environment),
            None => Template::Formula(&self.text),
        }
    }

    /// The LaTeX with its slots. Tables get a common size.
    pub fn template(&self) -> Cow<'_, str> {
        match self.kind() {
            Template::Formula(text) => text.into(),
            Template::Table(environment) => table(environment, 2, 2).into(),
        }
    }

    pub(super) fn text(&self) -> &str {
        &self.text
    }

    pub fn name(&self) -> &str {
        &self.name
    }

    /// The name as a title.
    pub fn label(&self) -> String {
        let mut chars = self.name.chars();
        let (first, second) = (chars.next(), chars.next());
        // "e to the power of" and "pH value" are about that very letter.
        match (first, second) {
            (Some(first), Some(second)) if second.is_lowercase() => {
                first.to_uppercase().chain(self.name.chars().skip(1)).collect()
            }
            _ => self.name.to_string(),
        }
    }

    pub(super) fn lower_words(&self) -> &[String] {
        &self.lower_words
    }

    /// Commands that do the same.
    pub(super) fn other_names(&self) -> impl Iterator<Item = &'static str> {
        self.words.iter().filter_map(|word| word.strip_prefix('\\'))
    }

    pub fn has_word(&self, word: &str) -> bool {
        self.lower_words.iter().any(|known| known.eq_ignore_ascii_case(word))
    }

    /// The first command, without its backslash.
    pub fn command(&self) -> Option<&str> {
        let rest = match self.kind() {
            Template::Formula(text) => text.strip_prefix('\\')?,
            Template::Table(environment) => environment,
        };
        let length = rest.find(|c: char| !c.is_ascii_alphabetic()).unwrap_or(rest.len());
        Some(&rest[..length]).filter(|name| !name.is_empty())
    }

    /// Without its slots.
    pub fn source(&self) -> String {
        self.template().replace([SLOT, '{', '}'], "").split(['_', '^']).next().unwrap_or_default().trim().to_owned()
    }

    /// LaTeX for its picture, with a box for everything that is to be filled in.
    pub fn picture(&self) -> String {
        self.icon.map_or_else(|| self.template(), Cow::from).replace(SLOT, BOX)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_a_line() {
        let item = Item::read("\\frac{▢}{▢}  fraction; divide; \\dfrac  => \\frac{a}{b}");
        assert_eq!((item.name(), item.label().as_str()), ("fraction", "Fraction"));
        assert_eq!(item.lower_words(), ["fraction", "divide"]);
        assert_eq!(item.other_names().collect::<Vec<_>>(), ["dfrac"]);
        assert_eq!((item.command(), &*item.picture()), (Some("frac"), "\\frac{a}{b}"));
        assert_eq!(Item::read("@pmatrix  matrix").kind(), Template::Table("pmatrix"));
        assert_eq!(Item::read("e^{▢}  e to the power of").label(), "e to the power of");
    }
}
