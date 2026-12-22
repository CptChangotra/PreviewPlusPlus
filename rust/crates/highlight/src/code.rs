//! Colours code well enough to read, without a grammar per language.

use crate::{
    Span, Token,
    language::{self, Language},
};

/// Nothing is coloured in languages it does not know.
pub fn spans(language: &str, code: &str) -> Vec<Span> {
    let Some(language) = language::find(language) else { return Vec::new() };
    let mut spans = Vec::new();
    let mut position = 0;
    while let Some(next) = code[position..].chars().next() {
        let rest = &code[position..];
        let previous = code[..position].chars().next_back();
        let (length, token) = if let Some(length) = comment(language, rest, previous) {
            (length, Some(Token::Comment))
        } else if language.quotes.contains(&next) {
            (string(rest, next), Some(Token::Text))
        } else if next.is_alphabetic() || next == '_' {
            let length = prefix(rest, |c| c.is_alphanumeric() || c == '_');
            let is_keyword = language.keywords.split(' ').any(|keyword| keyword == &rest[..length]);
            (length, is_keyword.then_some(Token::Keyword))
        } else if next.is_ascii_digit() {
            (prefix(rest, |c| c.is_ascii_alphanumeric() || c == '.' || c == '_'), Some(Token::Number))
        } else {
            (next.len_utf8(), None)
        };
        if let Some(token) = token {
            spans.push((position..position + length, token));
        }
        position += length;
    }
    spans
}

fn prefix(text: &str, matches: impl Fn(char) -> bool) -> usize {
    text.find(|c| !matches(c)).unwrap_or(text.len())
}

fn comment(language: &Language, rest: &str, previous: Option<char>) -> Option<usize> {
    if let Some((open, close)) = language.block_comment
        && let Some(body) = rest.strip_prefix(open)
    {
        return Some(body.find(close).map_or(rest.len(), |end| open.len() + end + close.len()));
    }
    // `$#` in a shell or `a%b` elsewhere is not a comment, so one starts a word.
    let starts_word = previous.is_none_or(char::is_whitespace);
    let marker = language.line_comments.iter().find(|marker| rest.starts_with(**marker))?;
    (starts_word || *marker == "//").then(|| rest.find('\n').unwrap_or(rest.len()))
}

/// Up to the closing quote. An unclosed string ends with its line, so one typo cannot colour the whole file.
fn string(rest: &str, quote: char) -> usize {
    let mut escaped = false;
    for (index, char) in rest.char_indices().skip(1) {
        match char {
            _ if escaped => escaped = false,
            '\\' => escaped = true,
            '\n' if quote != '`' => return index,
            char if char == quote => return index + char.len_utf8(),
            _ => {}
        }
    }
    rest.len()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn colored(language: &str, code: &str) -> Vec<(String, Token)> {
        spans(language, code).into_iter().map(|(range, token)| (code[range].to_owned(), token)).collect()
    }

    #[test]
    fn finds_the_usual_parts() {
        assert_eq!(
            colored("rust", "let x = 42; // größe\n\"a\\\"b\" /* c"),
            [
                ("let".into(), Token::Keyword),
                ("42".into(), Token::Number),
                ("// größe".into(), Token::Comment),
                ("\"a\\\"b\"".into(), Token::Text),
                ("/* c".into(), Token::Comment),
            ]
        );
    }

    #[test]
    fn unknown_languages_and_unclosed_strings_are_harmless() {
        assert!(colored("klingon", "let x").is_empty());
        assert_eq!(colored("py", "'open\nif"), [("'open".into(), Token::Text), ("if".into(), Token::Keyword)]);
    }
}
