//! Where lines end.

use super::runs::Cluster;
use std::ops::Range;

/// Always at least one line. A word that is wider than the column breaks wherever it has to.
pub fn lines(text: &str, clusters: &[Cluster], width: f64) -> Vec<Range<usize>> {
    /// Sums of many small numbers are never exact.
    const TOLERANCE: f64 = 0.01;
    let mut lines = Vec::new();
    let (mut start, mut used) = (0, 0.0);
    // The last place where this line could end, and how much of it comes after that.
    let mut chance: Option<(usize, f64)> = None;
    for (index, cluster) in clusters.iter().enumerate() {
        let is_space = text[cluster.range.clone()].trim().is_empty();
        if !is_space && used + cluster.width > width + TOLERANCE && cluster.range.start > start {
            let (end, rest) = chance.unwrap_or((cluster.range.start, 0.0));
            lines.push(start..end);
            (start, used, chance) = (end, rest, None);
            // What was left of a long word may be too wide even for a line of its own.
            if used + cluster.width > width + TOLERANCE && cluster.range.start > start {
                lines.push(start..cluster.range.start);
                (start, used) = (cluster.range.start, 0.0);
            }
        }
        used += cluster.width;
        let next = clusters.get(index + 1).map(|next| &text[next.range.clone()]);
        match chance {
            _ if next.is_some_and(|next| can_break(&text[cluster.range.clone()], next)) => {
                chance = Some((cluster.range.end, 0.0));
            }
            Some((end, rest)) => chance = Some((end, rest + cluster.width)),
            None => {}
        }
    }
    lines.push(start..text.len());
    lines
}

fn can_break(before: &str, after: &str) -> bool {
    let (Some(before), Some(after)) = (before.chars().next_back(), after.chars().next()) else { return false };
    if after.is_whitespace() {
        return false;
    }
    let is_no_break_space = matches!(before, '\u{A0}' | '\u{202F}');
    (before.is_whitespace() && !is_no_break_space)
        || (matches!(before, '-' | '–' | '—' | '\u{AD}' | '\u{200B}') && after.is_alphabetic())
        || (is_ideograph(before) && is_ideograph(after))
}

/// Chinese and Japanese put no spaces between words.
fn is_ideograph(char: char) -> bool {
    matches!(char as u32, 0x3040..=0x30FF | 0x3400..=0x9FFF | 0xF900..=0xFAFF | 0x20000..=0x3FFFF)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Every letter is one wide.
    fn broken(text: &str, width: f64) -> Vec<&str> {
        let clusters: Vec<_> = text
            .char_indices()
            .map(|(start, char)| Cluster { range: start..start + char.len_utf8(), width: 1.0 })
            .collect();
        lines(text, &clusters, width).into_iter().map(|range| &text[range]).collect()
    }

    #[test]
    fn lines_end_between_words() {
        assert_eq!(broken("one two three", 7.0), ["one two ", "three"]);
        assert_eq!(broken("well-known fact", 6.0), ["well-", "known ", "fact"]);
        assert_eq!(broken("漢字漢字", 3.0), ["漢字漢", "字"]);
        assert_eq!(broken("", 3.0), [""]);
    }

    #[test]
    fn long_words_break_anywhere() {
        assert_eq!(broken("a bcdefgh", 3.0), ["a ", "bcd", "efg", "h"]);
        assert_eq!(broken("abc", 0.1), ["a", "b", "c"]);
        // Spaces never begin a line.
        assert_eq!(broken("abc   d", 3.0), ["abc   ", "d"]);
    }
}
