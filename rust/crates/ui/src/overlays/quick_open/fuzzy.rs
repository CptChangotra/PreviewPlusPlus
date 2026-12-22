//! Finds names from a few of their letters.

const START_OF_WORD: i32 = 4;
const NEXT_LETTER: i32 = 5;
/// Skipping more letters than this costs no more.
const MAX_GAP: usize = 3;

/// How well `query` matches `text`: its letters must appear in order. Higher is better.
pub fn score(query: &str, text: &str) -> Option<i32> {
    let text: Vec<char> = text.to_lowercase().chars().collect();
    let mut wanted = query.to_lowercase().chars().filter(|c| !c.is_whitespace()).collect::<Vec<_>>().into_iter();
    let Some(first) = wanted.next() else { return Some(0) };
    // For every position, the best score of a match that ends exactly there.
    let mut ending_at = matches(&text, first, |position| Some(-(position.min(MAX_GAP) as i32)));
    for letter in wanted {
        let previous = ending_at;
        // The best of those too far back for the distance to matter.
        let mut distant = None;
        ending_at = matches(&text, letter, |position| {
            if position > MAX_GAP {
                distant = distant.max(previous[position - MAX_GAP - 1]);
            }
            let near = (1..=MAX_GAP.min(position)).filter_map(|distance| {
                let bonus = if distance == 1 { NEXT_LETTER } else { 1 - distance as i32 };
                Some(previous[position - distance]? + bonus)
            });
            near.max().max(distant.map(|score| score - MAX_GAP as i32))
        });
    }
    ending_at.into_iter().flatten().max()
}

/// `before` rates everything up to a position and is asked for each in turn.
fn matches(text: &[char], letter: char, mut before: impl FnMut(usize) -> Option<i32>) -> Vec<Option<i32>> {
    let rate = |(position, char): (usize, &char)| {
        let before = before(position);
        let starts_word = position == 0 || !text[position - 1].is_alphanumeric();
        before.filter(|_| *char == letter).map(|score| score + if starts_word { START_OF_WORD } else { 0 })
    };
    text.iter().enumerate().map(rate).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn letters_must_appear_in_order() {
        assert!(score("lin3", "Linear Algebra 3.pdf").is_some());
        assert!(score("3lin", "Linear Algebra 3.pdf").is_none());
        assert_eq!(score("", "anything"), Some(0));
        assert_eq!(score("x", ""), None);
    }

    #[test]
    fn whole_words_beat_scattered_letters() {
        assert!(score("notes", "Notes.md") > score("notes", "Not on the list, please.md"));
        assert!(score("la", "Linear Algebra") > score("la", "Slam"));
    }
}
