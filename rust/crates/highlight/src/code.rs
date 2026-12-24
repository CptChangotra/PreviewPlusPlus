//! Colours code well enough to read, without a grammar per language.
//!
//! Swift: tokenize in CodeSyntaxHighlighter.swift

use crate::{
    Span, Token,
    language::{self, Comments, Kind, Language},
};

/// Longer code stays as it is.
const MAX_LENGTH: usize = 120_000;

pub fn spans(language: &str, code: &str) -> Vec<Span> {
    if code.len() > MAX_LENGTH {
        return Vec::new();
    }
    let language = language::find(language);
    let mut spans: Vec<Span> = Vec::new();
    let mut position = 0;
    while let Some(next) = code[position..].chars().next() {
        let (length, token) = part(language, code, position, next);
        let range = position..position + length;
        match (token, spans.last_mut()) {
            // `=>` is one sign.
            (Some(token), Some((last, before))) if last.end == position && *before == token => last.end = range.end,
            (Some(token), _) => spans.push((range, token)),
            (None, _) => {}
        }
        position += length;
    }
    spans
}

/// The length of the next part, and what it is. `None` for what stays without a colour.
fn part(language: &Language, code: &str, position: usize, next: char) -> (usize, Option<Token>) {
    let rest = &code[position..];
    if let Some(length) = comment(language.comments, rest) {
        return (length, Some(Token::Comment));
    }
    if let Some(length) = string(rest) {
        let is_name = language.kind == Kind::Json && follows(&rest[length..], ":");
        return (length, Some(if is_name { Token::Property } else { Token::Text }));
    }
    if language.kind == Kind::Markup {
        if let Some(found) = markup(rest) {
            return found;
        }
    } else if matches!(next, '@' | '#') {
        let length = prefix(&rest[1..], is_word);
        if length > 0 && !rest[1..].starts_with(|c: char| c.is_ascii_digit()) {
            return (1 + length, Some(if next == '@' { Token::Property } else { Token::Keyword }));
        }
    }
    if next.is_ascii_digit() {
        return number(rest);
    }
    if is_word(next) {
        let word = &rest[..prefix(rest, is_word)];
        // Names in other scripts have no colour of their own.
        let token = if word.is_ascii() { name(language, &code[..position], word, &rest[word.len()..]) } else { None };
        return (word.len(), token);
    }
    if rest.starts_with("...") || rest.starts_with("..<") {
        return (3, Some(Token::Operator));
    }
    let token = match next {
        '{' | '}' | '[' | ']' | '(' | ')' | ',' | ';' | '.' => Some(Token::Punctuation),
        '=' | '+' | '-' | '*' | '/' | '<' | '>' | '!' | '&' | '|' | '^' | '~' | '%' | '?' | ':' => {
            Some(Token::Operator)
        }
        _ => None,
    };
    (next.len_utf8(), token)
}

fn is_word(char: char) -> bool {
    char.is_alphanumeric() || char == '_'
}

fn prefix(text: &str, matches: impl Fn(char) -> bool) -> usize {
    text.find(|c| !matches(c)).unwrap_or(text.len())
}

/// Whether one of `signs` comes next in the same line.
fn follows(rest: &str, signs: &str) -> bool {
    rest.trim_start_matches([' ', '\t']).chars().next().is_some_and(|next| signs.contains(next))
}

fn comment(comments: Comments, rest: &str) -> Option<usize> {
    let until = |end: &str| rest.find(end).map(|index| index + end.len());
    if comments == Comments::Tags {
        return if rest.starts_with("<!--") { until("-->") } else { None };
    }
    let starts: &[&str] = match comments {
        Comments::Slashes => &["//"],
        Comments::Hash => &["#"],
        Comments::SlashesAndHash => &["//", "#"],
        Comments::Dashes => &["--", "//"],
        Comments::Tags => &[],
    };
    if starts.iter().any(|start| rest.starts_with(start)) {
        return Some(rest.find('\n').unwrap_or(rest.len()));
    }
    rest.strip_prefix("/*")?.find("*/").map(|end| end + 4)
}

/// Up to the closing quote. Without one, a quote is only a quote.
fn string(rest: &str) -> Option<usize> {
    let quote = rest.chars().next().filter(|quote| matches!(quote, '"' | '\'' | '`'))?;
    let triple = quote.to_string().repeat(3);
    if quote != '`'
        && rest.starts_with(&triple)
        && let Some(end) = rest[3..].find(&triple)
    {
        return Some(end + 6);
    }
    let mut escaped = false;
    for (index, char) in rest.char_indices().skip(1) {
        match char {
            _ if escaped => escaped = false,
            '\\' => escaped = true,
            char if char == quote => return Some(index + 1),
            _ => {}
        }
    }
    None
}

/// `<tag` or ` name=`
fn markup(rest: &str) -> Option<(usize, Option<Token>)> {
    if let Some(tag) = rest.strip_prefix('<') {
        let name = tag.strip_prefix('/').unwrap_or(tag);
        let length = prefix(name, |c| c.is_ascii_alphanumeric() || matches!(c, ':' | '-'));
        let is_tag = name.starts_with(|c: char| c.is_ascii_alphabetic());
        return is_tag.then(|| (rest.len() - name.len() + length, Some(Token::Property)));
    }
    let length = prefix(rest, |c| c.is_ascii_alphanumeric() || matches!(c, '_' | '.' | ':' | '-'));
    let is_name = length > 0
        && !rest.starts_with(|c: char| c.is_ascii_digit() || matches!(c, '.' | '-'))
        && rest[length..].trim_start().starts_with('=');
    is_name.then_some((length, Some(Token::Function)))
}

fn number(rest: &str) -> (usize, Option<Token>) {
    let word = prefix(rest, is_word);
    let digits = |text: &str| prefix(text, |c| c.is_ascii_digit() || c == '_');
    let is_based = rest.len() > 2
        && matches!(&rest.as_bytes()[..2], [b'0', b'x' | b'X' | b'b' | b'B' | b'o' | b'O'])
        && rest[2..word].chars().all(|c| c.is_ascii_hexdigit() || c == '_');
    if is_based && word > 2 {
        return (word, Some(Token::Number));
    }
    let whole = digits(rest);
    let mut length = whole;
    if rest[length..].starts_with('.') && rest[length + 1..].starts_with(|c: char| c.is_ascii_digit()) {
        length += 1 + digits(&rest[length + 1..]);
    }
    if let Some(power) = rest[length..].strip_prefix(['e', 'E']) {
        let signed = power.strip_prefix(['+', '-']).unwrap_or(power);
        let count = prefix(signed, |c| c.is_ascii_digit());
        if count > 0 {
            length = rest.len() - signed.len() + count;
        }
    }
    // `3px` is no number.
    let ends = |length: usize| !rest[length..].starts_with(is_word);
    match [length, whole].into_iter().find(|length| ends(*length)) {
        Some(length) => (length, Some(Token::Number)),
        None => (word, None),
    }
}

fn name(language: &Language, before: &str, word: &str, rest: &str) -> Option<Token> {
    let is_in = |words: &str| words.split(' ').any(|known| known == word);
    let is_mixed =
        word.starts_with(|c: char| c.is_ascii_uppercase()) && word.contains(|c: char| c.is_ascii_lowercase());
    match language.kind {
        _ if is_in(language.literals) => Some(Token::Number),
        _ if is_in(language.keywords) => Some(Token::Keyword),
        _ if is_in(language.types) => Some(Token::Type),
        Kind::Settings if follows(rest, ":=") => Some(Token::Property),
        _ if follows(rest, "(") => Some(Token::Function),
        _ if before.ends_with('.') => Some(Token::Property),
        _ => is_mixed.then_some(Token::Type),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use Token::*;

    fn colored(language: &str, code: &str) -> Vec<(String, Token)> {
        spans(language, code).into_iter().map(|(range, token)| (code[range].to_owned(), token)).collect()
    }

    fn check(language: &str, code: &str, expected: &[(&str, Token)]) {
        let expected: Vec<_> = expected.iter().map(|(text, token)| ((*text).to_owned(), *token)).collect();
        assert_eq!(colored(language, code), expected, "{code}");
    }

    #[test]
    fn finds_the_usual_parts() {
        check(
            "rust",
            "let x = 42; // größe\n\"a\\\"b\" /* c */",
            &[
                ("let", Keyword),
                ("=", Operator),
                ("42", Number),
                (";", Punctuation),
                ("// größe", Comment),
                ("\"a\\\"b\"", Text),
                ("/* c */", Comment),
            ],
        );
        check(
            "swift",
            "@State a.b = Foo(1)",
            &[
                ("@State", Property),
                (".", Punctuation),
                ("b", Property),
                ("=", Operator),
                ("Foo", Function),
                ("(", Punctuation),
                ("1", Number),
                (")", Punctuation),
            ],
        );
    }

    #[test]
    fn numbers_come_in_many_forms() {
        check(
            "c",
            "0xFF 1_000 1.5e-3 3px 1.x",
            &[
                ("0xFF", Number),
                ("1_000", Number),
                ("1.5e-3", Number),
                ("1", Number),
                (".", Punctuation),
                ("x", Property),
            ],
        );
    }

    #[test]
    fn data_and_markup_have_names() {
        check(
            "json",
            "{\"a\": \"b\", 1: true}",
            &[
                ("{", Punctuation),
                ("\"a\"", Property),
                (":", Operator),
                ("\"b\"", Text),
                (",", Punctuation),
                ("1", Number),
                (":", Operator),
                ("true", Number),
                ("}", Punctuation),
            ],
        );
        check("yaml", "a: b # c", &[("a", Property), (":", Operator), ("# c", Comment)]);
        check(
            "html",
            "<a href=\"x\">",
            &[("<a", Property), ("href", Function), ("=", Operator), ("\"x\"", Text), (">", Operator)],
        );
    }

    #[test]
    fn unclosed_strings_and_other_scripts_are_harmless() {
        check("py", "'open\nif größe", &[("if", Keyword)]);
        check("klingon", "let x", &[("let", Keyword)]);
        for code in ["", "'", "\\", "\"\\", "@", "#1", "0x", "1.", "1e", "<", "</", "<!--", "/*", "é\u{301}="] {
            for language in ["c", "html", "json", "py", ""] {
                spans(language, code);
            }
        }
    }
}
