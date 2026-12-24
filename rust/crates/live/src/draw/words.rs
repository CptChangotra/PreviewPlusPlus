//! Puts elements around the words of a line.

use highlight::{escape, escaped};
use std::{cmp::Reverse, ops::Range};

/// Something about a stretch of a line.
#[derive(Clone, Debug)]
pub struct Item {
    pub range: Range<usize>,
    pub look: Look,
}

#[derive(Clone, Debug)]
pub enum Look {
    Class(&'static str),
    /// A sign that is not seen right now.
    Hidden,
    /// This is seen instead. The cursor goes `at` so many units on a click.
    Instead {
        html: String,
        at: usize,
    },
}

impl Item {
    pub const fn class(class: &'static str) -> Self {
        Self { range: 0..0, look: Look::Class(class) }
    }

    pub const fn hidden() -> Self {
        Self { range: 0..0, look: Look::Hidden }
    }

    pub const fn instead(html: String, at: usize) -> Self {
        Self { range: 0..0, look: Look::Instead { html, at } }
    }
}

/// How the browser counts letters.
pub fn units(text: &str) -> usize {
    text.encode_utf16().count()
}

/// An empty line needs something to be as high as the others.
pub fn end_of(line: &str) -> &'static str {
    if line.is_empty() { "<br>" } else { "" }
}

/// `is_edited` keeps what is hidden, so that positions can be found.
pub fn to_html(line: &str, mut items: Vec<Item>, is_edited: bool) -> String {
    // The next one is at the end. Longer ones are around shorter ones.
    items.sort_by_key(|item| (item.range.start, Reverse(item.range.end)));
    items.reverse();
    let mut writer = Writer { line, items, is_edited, html: String::with_capacity(line.len() * 2) };
    writer.write(0..line.len());
    // The cursor needs a place in a line of which nothing is seen.
    if is_edited && !line.is_empty() && writer.is_all_hidden() {
        writer.html.push_str("<br>");
    }
    writer.html
}

struct Writer<'a> {
    line: &'a str,
    items: Vec<Item>,
    is_edited: bool,
    html: String,
}

impl Writer<'_> {
    fn write(&mut self, range: Range<usize>) {
        let mut position = range.start;
        while let Some(Item { range: found, look }) = self.items.pop_if(|item| item.range.start < range.end) {
            if found.end <= position {
                continue;
            }
            let inner = found.start.max(position)..found.end.min(range.end);
            if found.end > range.end {
                // It goes on behind what it is in, so it is closed and opened again.
                self.keep(Item { range: range.end..found.end, look: look.clone() });
            }
            escape(&self.line[position..inner.start], &mut self.html);
            position = inner.end;
            match look {
                Look::Class(class) => {
                    let quiet = if matches!(class, "code" | "source") { " spellcheck=\"false\"" } else { "" };
                    self.html.push_str(&format!("<span class=\"{class}\"{quiet}>"));
                    self.write(inner);
                    self.html.push_str("</span>");
                }
                Look::Hidden if self.is_edited => {
                    self.html.push_str(&format!("<span class=\"hidden-sign\">{}</span>", escaped(&self.line[inner])));
                }
                Look::Hidden => {}
                Look::Instead { html, at } => {
                    let length = units(&self.line[inner.clone()]);
                    let at = units(&self.line[..inner.start]) + at;
                    self.html.push_str(&format!(
                        "<span class=\"instead\" contenteditable=\"false\" data-length=\"{length}\" data-at=\"{at}\">{html}</span>"
                    ));
                }
            }
        }
        escape(&self.line[position..range.end], &mut self.html);
    }

    /// Puts an item back in its place.
    fn keep(&mut self, item: Item) {
        let key = |item: &Item| (item.range.start, Reverse(item.range.end));
        let place = self.items.partition_point(|other| key(other) > key(&item));
        self.items.insert(place, item);
    }

    fn is_all_hidden(&self) -> bool {
        let hidden =
            self.html.strip_prefix("<span class=\"hidden-sign\">").and_then(|rest| rest.strip_suffix("</span>"));
        hidden.is_some_and(|sign| !sign.contains('<'))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn item(range: Range<usize>, class: &'static str) -> Item {
        Item { range, look: Look::Class(class) }
    }

    #[test]
    fn elements_lie_within_each_other() {
        let html = to_html("abcd", vec![item(1..2, "in"), item(0..3, "out")], true);
        assert_eq!(html, "<span class=\"out\">a<span class=\"in\">b</span>c</span>d");
    }

    #[test]
    fn overlapping_elements_are_split() {
        let html = to_html("abcd", vec![item(0..2, "x"), item(1..4, "y")], true);
        assert_eq!(html, "<span class=\"x\">a<span class=\"y\">b</span></span><span class=\"y\">cd</span>");
    }

    #[test]
    fn hidden_signs_stay_only_where_text_is_edited() {
        let hidden = || vec![Item { range: 0..2, ..Item::hidden() }];
        assert_eq!(to_html("**a", hidden(), true), "<span class=\"hidden-sign\">**</span>a");
        assert_eq!(to_html("**a", hidden(), false), "a");
        assert!(to_html("**", hidden(), true).ends_with("<br>"), "a place for the cursor");
    }

    #[test]
    fn replacements_know_their_length_in_units() {
        let formula = Item { range: 3..6, ..Item::instead("F".to_owned(), 1) };
        assert_eq!(
            to_html("ü $x$"[..].trim_end(), vec![formula], true),
            "ü <span class=\"instead\" contenteditable=\"false\" data-length=\"3\" data-at=\"3\">F</span>"
        );
    }
}
