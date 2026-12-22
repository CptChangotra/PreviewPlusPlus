//! Fills the slots of a template.

use crate::library::SLOT;
use std::ops::Range;

/// The LaTeX of a template, with `first` in its first slot, and where its other slots are.
#[derive(Debug, PartialEq, Eq)]
pub struct Filled {
    pub text: String,
    /// Where something still has to be written.
    pub open: Vec<Range<usize>>,
}

pub fn fill(template: &str, first: Option<&str>) -> Filled {
    let mut first = first.filter(|text| !text.trim().is_empty());
    let mut text = String::new();
    let mut open = Vec::new();
    let mut rest = template;
    while let Some((before, after)) = rest.split_once(SLOT) {
        text.push_str(before);
        let is_enclosed = is_enclosed(&template[..template.len() - after.len() - SLOT.len_utf8()], after);
        match first.take() {
            Some(content) if is_enclosed || is_atom(content) => text.push_str(content.trim()),
            Some(content) => text.push_str(&format!("\\left( {} \\right)", content.trim())),
            None => {
                // On its own, an empty slot needs braces to be a place at all.
                text.push_str(if is_enclosed { "" } else { "{}" });
                let at = text.len() - usize::from(!is_enclosed);
                open.push(at..at);
            }
        }
        rest = after;
    }
    text.push_str(rest);
    Filled { text, open }
}

/// Whether a slot is all there is between two brackets, or in the cell of a table.
fn is_enclosed(before: &str, after: &str) -> bool {
    let (before, after) = (before.trim_end(), after.trim_start());
    let opens = before.ends_with(['{', '[', '&', '$']) && !before.ends_with("\\{") || before.ends_with("\\\\");
    let closes = after.starts_with(['}', ']', '&', '$'])
        || ["\\\\", "\\end", "\\right"].iter().any(|end| after.starts_with(end)) && !after.starts_with("\\rightarrow");
    // Right after `\left(` or `\begin{pmatrix}`.
    let is_first = |opener: &str| {
        let inside = before.rsplit_once(opener).map(|(_, inside)| inside);
        inside.is_some_and(|inside| !inside.contains(' ') && !inside.contains(SLOT))
    };
    (opens || is_first("\\left") || is_first("\\begin")) && closes
}

/// Whether `text` is a single thing that an exponent can be attached to.
pub fn is_atom(text: &str) -> bool {
    let text = text.trim();
    let is_command = text.strip_prefix('\\').is_some_and(|name| name.chars().all(|c| c.is_ascii_alphabetic()));
    let is_number = text.chars().all(|c| c.is_ascii_digit());
    text.chars().count() == 1 || is_command || is_number
}

#[cfg(test)]
mod tests {
    use super::*;

    fn filled(template: &str, first: Option<&str>) -> (String, Vec<usize>) {
        let Filled { text, open } = fill(template, first);
        (text, open.into_iter().map(|range| range.start).collect())
    }

    #[test]
    fn empty_slots_become_places() {
        assert_eq!(filled("\\frac{▢}{▢}", None), ("\\frac{}{}".into(), vec![6, 8]));
        assert_eq!(filled("▢^{▢}", None), ("{}^{}".into(), vec![1, 4]));
        assert_eq!(filled("\\left( ▢ \\right)", None), ("\\left(  \\right)".into(), vec![7]));
        assert_eq!(filled("\\left( ▢ , ▢ \\right)", None).0, "\\left( {} , {} \\right)");
        assert_eq!(filled("\\begin{matrix} ▢ & ▢ \\end{matrix}", None).0, "\\begin{matrix}  &  \\end{matrix}");
        assert_eq!(filled("\\begin{array}{cc} ▢ & ▢ \\end{array}", None).0, "\\begin{array}{cc}  &  \\end{array}");
    }

    #[test]
    fn what_was_selected_goes_first() {
        assert_eq!(filled("\\frac{▢}{▢}", Some("a+b")), ("\\frac{a+b}{}".into(), vec![11]));
        assert_eq!(filled("▢^{▢}", Some("x")).0, "x^{}");
        assert_eq!(filled("▢^{▢}", Some("a+b")).0, "\\left( a+b \\right)^{}");
    }
}
