//! The words LaTeX is made of.

use std::ops::Range;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Token<'a> {
    /// `\alpha`, `\,` or `\\`, without the first backslash.
    Command(&'a str),
    Open,
    Close,
    /// `^`
    Raise,
    /// `_`
    Lower,
    /// `&`
    Column,
    Prime,
    Dollar,
    Hash,
    Space,
    /// `%` and the rest of its line.
    Comment,
    Char(char),
}

/// The token that starts at `at`, and where it ends.
pub fn token(source: &str, at: usize) -> Option<(Token<'_>, usize)> {
    let rest = &source[at..];
    let first = rest.chars().next()?;
    let next = at + first.len_utf8();
    Some(match first {
        '\\' => {
            let name = &source[next..];
            let letters = name.len() - name.trim_start_matches(|c: char| c.is_ascii_alphabetic()).len();
            let length = if letters > 0 { letters } else { name.chars().next().map_or(0, char::len_utf8) };
            (Token::Command(&name[..length]), next + length)
        }
        '{' => (Token::Open, next),
        '}' => (Token::Close, next),
        '^' => (Token::Raise, next),
        '_' => (Token::Lower, next),
        '&' => (Token::Column, next),
        '\'' | '’' => (Token::Prime, next),
        '$' => (Token::Dollar, next),
        '#' => (Token::Hash, next),
        '%' => (Token::Comment, rest.find('\n').map_or(source.len(), |end| at + end)),
        c if c.is_whitespace() => (Token::Space, at + rest.len() - rest.trim_start().len()),
        c => (Token::Char(c), next),
    })
}

/// All tokens within `range`, each with its place.
pub fn tokens(source: &str, range: Range<usize>) -> impl Iterator<Item = (Token<'_>, Range<usize>)> {
    let source = &source[..range.end];
    let mut at = range.start;
    std::iter::from_fn(move || {
        let (token, end) = token(source, at)?;
        let start = std::mem::replace(&mut at, end);
        Some((token, start..end))
    })
}

/// The names of all commands in `source`.
pub fn command_names(source: &str) -> impl Iterator<Item = &str> {
    tokens(source, 0..source.len()).filter_map(|(token, _)| match token {
        Token::Command(name) => Some(name),
        _ => None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn splits_a_formula() {
        let found: Vec<Token> = tokens(r"\frac{a}\\ü % b", 0..15).map(|(token, _)| token).collect();
        use Token::*;
        assert_eq!(found, [Command("frac"), Open, Char('a'), Close, Command("\\"), Char('ü'), Space, Comment],);
        assert_eq!(token("\\", 0), Some((Command(""), 1)));
    }
}
