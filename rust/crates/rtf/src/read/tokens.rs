//! Takes the source apart.

use std::ops::Range;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Token<'a> {
    Open,
    Close,
    /// `\fs24`
    Word(&'a str, Option<i32>),
    /// `\~`
    Symbol(char),
    /// `\'e4`
    Byte(u8),
    Text(&'a str),
}

pub struct Tokens<'a> {
    source: &'a str,
    position: usize,
}

impl<'a> Tokens<'a> {
    pub const fn new(source: &'a str) -> Self {
        Self { source, position: 0 }
    }

    fn rest(&self) -> &'a str {
        &self.source[self.position..]
    }

    /// What follows a backslash.
    fn command(&mut self) -> Token<'a> {
        let rest = self.rest();
        let Some(first) = rest.chars().next() else { return Token::Symbol('\\') };
        if first == '\'' {
            let digits = rest.get(1..3).and_then(|digits| u8::from_str_radix(digits, 16).ok());
            self.position += if digits.is_some() { 3 } else { 1 };
            return digits.map_or(Token::Text(""), Token::Byte);
        }
        if !first.is_ascii_alphabetic() {
            self.position += first.len_utf8();
            return Token::Symbol(first);
        }
        let name = &rest[..count(rest, |letter| letter.is_ascii_alphabetic())];
        let after = &rest[name.len()..];
        let sign = usize::from(after.starts_with('-'));
        let digits = count(&after[sign..], |letter| letter.is_ascii_digit());
        let number = if digits == 0 { "" } else { &after[..sign + digits] };
        self.position += name.len() + number.len();
        // One space ends the command and is no part of the text.
        self.position += usize::from(self.rest().starts_with(' '));
        let number = number.parse().ok();
        if name == "bin" {
            // So many bytes follow that are no source.
            let end = self.position + usize::try_from(number.unwrap_or(0)).unwrap_or(0);
            self.position = self.source.floor_char_boundary(end.min(self.source.len()));
        }
        Token::Word(name, number)
    }
}

fn count(text: &str, belongs: impl Fn(char) -> bool) -> usize {
    text.find(|letter| !belongs(letter)).unwrap_or(text.len())
}

impl<'a> Iterator for Tokens<'a> {
    type Item = (Range<usize>, Token<'a>);

    fn next(&mut self) -> Option<Self::Item> {
        // Line breaks only make the source easier to read.
        self.position += count(self.rest(), |letter| matches!(letter, '\r' | '\n' | '\0'));
        let start = self.position;
        let token = match self.rest().chars().next()? {
            '{' => {
                self.position += 1;
                Token::Open
            }
            '}' => {
                self.position += 1;
                Token::Close
            }
            '\\' => {
                self.position += 1;
                self.command()
            }
            _ => {
                let length = count(self.rest(), |letter| !matches!(letter, '{' | '}' | '\\' | '\r' | '\n' | '\0'));
                self.position += length;
                Token::Text(&self.source[start..self.position])
            }
        };
        Some((start..self.position, token))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn commands_end_where_they_should() {
        let tokens: Vec<_> = Tokens::new("{\\b0 a\\li-20\\'e4\\\\b\r\n \\par}").map(|(_, token)| token).collect();
        let wanted = [
            Token::Open,
            Token::Word("b", Some(0)),
            Token::Text("a"),
            Token::Word("li", Some(-20)),
            Token::Byte(0xe4),
            Token::Symbol('\\'),
            Token::Text("b"),
            Token::Text(" "),
            Token::Word("par", None),
            Token::Close,
        ];
        assert_eq!(tokens, wanted);
    }

    #[test]
    fn raw_bytes_and_broken_ends_are_survived() {
        let tokens: Vec<_> = Tokens::new("\\bin3 {}{x\\").map(|(_, token)| token).collect();
        assert_eq!(tokens, [Token::Word("bin", Some(3)), Token::Text("x"), Token::Symbol('\\')]);
        assert_eq!(Tokens::new("\\'z").next().unwrap().1, Token::Text(""));
        assert_eq!(Tokens::new("\\bin99 ab").count(), 1);
    }
}
