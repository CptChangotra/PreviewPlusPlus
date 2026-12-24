//! How the letters of a text look, kept together while the text changes.

use crate::style::Style;
use std::{ops::Range, sync::Arc};

#[derive(Clone, Debug, PartialEq)]
struct Run {
    /// In bytes.
    length: usize,
    style: Arc<Style>,
}

/// Neighbours always look different, and none is empty.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Runs(Vec<Run>);

impl Runs {
    pub fn uniform(style: Arc<Style>, length: usize) -> Self {
        let mut runs = Self::default();
        runs.push(length, style);
        runs
    }

    pub fn push(&mut self, length: usize, style: Arc<Style>) {
        match self.0.last_mut() {
            _ if length == 0 => {}
            Some(last) if last.style == style => last.length += length,
            _ => self.0.push(Run { length, style }),
        }
    }

    pub fn extend(&mut self, other: &Self) {
        other.0.iter().for_each(|run| self.push(run.length, run.style.clone()));
    }

    /// The length of the text.
    pub fn len(&self) -> usize {
        self.0.iter().map(|run| run.length).sum()
    }

    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }

    pub fn iter(&self) -> impl Iterator<Item = (Range<usize>, &Arc<Style>)> {
        self.0.iter().scan(0, |start, run| {
            let range = *start..*start + run.length;
            *start = range.end;
            Some((range, &run.style))
        })
    }

    /// Of the letter that starts here.
    pub fn at(&self, position: usize) -> Option<&Arc<Style>> {
        self.iter().find(|(range, _)| position < range.end).map(|(_, style)| style)
    }

    pub fn slice(&self, range: Range<usize>) -> Self {
        let mut part = Self::default();
        for (run, style) in self.iter() {
            let (start, end) = (run.start.max(range.start), run.end.min(range.end));
            part.push(end.saturating_sub(start), style.clone());
        }
        part
    }

    pub fn replace(&mut self, range: Range<usize>, by: &Self) {
        let mut all = self.slice(0..range.start);
        all.extend(by);
        all.extend(&self.slice(range.end..self.len()));
        *self = all;
    }

    /// The same letters with another look.
    pub fn changed(&self, change: impl Fn(&mut Style)) -> Self {
        let mut runs = Self::default();
        for run in &self.0 {
            let mut style = Style::clone(&run.style);
            change(&mut style);
            runs.push(run.length, if style == *run.style { run.style.clone() } else { Arc::new(style) });
        }
        runs
    }

    /// How letters look that are typed in place of a selection: like the first one that goes, or like
    /// the one before. At the start of a line there is none before.
    pub fn for_typing(&self, text: &str, selection: &Range<usize>) -> Arc<Style> {
        let before = text[..selection.start].chars().next_back().filter(|letter| *letter != '\n');
        let position = match before {
            Some(letter) if selection.is_empty() => selection.start - letter.len_utf8(),
            _ => selection.start,
        };
        let known = self.at(position).or_else(|| self.0.last().map(|run| &run.style));
        let mut style = known.cloned().unwrap_or_default();
        // What is typed behind a link does not belong to it.
        let next = self.at(selection.end).and_then(|next| next.link.clone());
        if style.link.is_some() && (selection.end == text.len() || next != style.link) {
            Arc::make_mut(&mut style).link = None;
        }
        style
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bold() -> Arc<Style> {
        Arc::new(Style { bold: true, ..Style::new() })
    }

    fn plain() -> Arc<Style> {
        Arc::default()
    }

    fn lengths(runs: &Runs) -> Vec<(usize, bool)> {
        runs.0.iter().map(|run| (run.length, run.style.bold)).collect()
    }

    #[test]
    fn runs_grow_together_and_come_apart() {
        let mut runs = Runs::uniform(plain(), 10);
        runs.replace(4..6, &Runs::uniform(bold(), 3));
        assert_eq!(lengths(&runs), [(4, false), (3, true), (4, false)]);
        assert_eq!(lengths(&runs.slice(5..8)), [(2, true), (1, false)]);
        runs.replace(4..7, &Runs::default());
        assert_eq!(lengths(&runs), [(8, false)]);
        assert_eq!(runs.len(), 8);
    }

    #[test]
    fn a_change_only_touches_its_letters() {
        let mut runs = Runs::uniform(plain(), 6);
        let part = runs.slice(2..4).changed(|style| style.bold = true);
        runs.replace(2..4, &part);
        assert_eq!(lengths(&runs), [(2, false), (2, true), (2, false)]);
        assert_eq!(lengths(&runs.changed(|style| style.bold = false)), [(6, false)]);
    }

    #[test]
    fn typing_goes_on_with_the_look_of_the_letter_before() {
        let text = "ab\ncd";
        let mut runs = Runs::uniform(plain(), 5);
        runs.replace(3..5, &Runs::uniform(bold(), 2));
        let is_bold = |range: Range<usize>| runs.for_typing(text, &range).bold;
        assert!(!is_bold(2..2), "at the end of the first line");
        assert!(is_bold(3..3), "at the start of the second one");
        assert!(is_bold(5..5));
        assert!(is_bold(3..4) && !is_bold(1..4), "like the first letter that goes");
        assert!(!Runs::default().for_typing("", &(0..0)).bold);
    }

    #[test]
    fn links_end_where_they_ended() {
        let link = Arc::new(Style { link: Some("https://example.org".into()), ..Style::new() });
        let mut runs = Runs::uniform(link, 4);
        assert!(runs.for_typing("link", &(4..4)).link.is_none());
        assert!(runs.for_typing("link", &(2..2)).link.is_some());
        runs.push(2, plain());
        assert!(runs.for_typing("link  ", &(4..4)).link.is_none());
    }
}
