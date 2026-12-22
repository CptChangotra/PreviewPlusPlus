//! What the user is in the middle of typing, so that the editor can offer to finish it.

use super::offsets::line_start;
use latex::{
    formula_at,
    generate::{is_among_words, is_open},
};

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Typing {
    /// `[[lin`
    Link { from: usize, query: String },
    /// `/tab` at the start of a line, where blocks and formulas can go
    Block { from: usize, query: String },
    /// `/frac` or `\frac`, anywhere
    Formula { from: usize, query: String },
    /// `sum` inside a formula, which may be meant as it is
    Word { from: usize, query: String },
}

/// Longer ones are no search any more.
const MAX_QUERY: usize = 24;

/// `from` is where the text to be replaced begins.
pub fn typing(text: &str, cursor: usize) -> Option<Typing> {
    let start = line_start(text, cursor);
    let line = &text[start..cursor];
    let is_math = formula_at(text, cursor).is_some() || is_open(text, cursor);
    if is_math {
        return in_formula(text, start, line);
    }
    if let Some(position) = line.rfind("[[") {
        let query = &line[position + 2..];
        if !query.contains([']', '|', '#']) {
            return Some(Typing::Link { from: start + position + 2, query: query.to_owned() });
        }
    }
    let trimmed = line.trim_start();
    if let Some(query) = trimmed.strip_prefix('/').filter(|query| is_search(query)) {
        return Some(Typing::Block { from: cursor - trimmed.len(), query: query.to_owned() });
    }
    // Among words, one letter is not enough to know that a formula is meant.
    let is_start = |before: &str| before.is_empty() || before.ends_with([' ', '(', '|', '*', '\u{a0}']);
    command(line)
        .filter(|(position, query)| query.len() > 1 && is_start(&line[..*position]))
        .map(|(position, query)| Typing::Formula { from: start + position, query })
}

fn in_formula(text: &str, start: usize, line: &str) -> Option<Typing> {
    let is_word = !is_among_words(text, start + line.len());
    if let Some((position, query)) = command(line) {
        // `a/b` is a fraction and no search.
        let is_divided = line[position..].starts_with('/')
            && line[..position].ends_with(|c: char| c.is_alphanumeric() || matches!(c, '}' | ')' | ']' | '|'));
        if !is_divided {
            return Some(Typing::Formula { from: start + position, query });
        }
    }
    let length = line.len() - line.trim_end_matches(|c: char| c.is_ascii_alphabetic()).len();
    let from = line.len() - length;
    let is_command = line[..from].ends_with('\\');
    (is_word && length > 2 && !is_command).then(|| Typing::Word { from: start + from, query: line[from..].to_owned() })
}

/// The `/words` or `\name` at the end of `line`, and where it starts.
fn command(line: &str) -> Option<(usize, String)> {
    let position = line.rfind(['/', '\\'])?;
    let query = &line[position + 1..];
    let is_name = query.chars().all(|c| c.is_ascii_alphabetic());
    let is_wanted = if line[position..].starts_with('/') { is_search(query) } else { is_name };
    // The backslash tells the search that only commands are wanted.
    let sign = if line[position..].starts_with('/') { "" } else { "\\" };
    // A lone backslash is still an escape.
    (is_wanted && !query.is_empty()).then(|| (position, format!("{sign}{query}")))
}

fn is_search(query: &str) -> bool {
    query.len() < MAX_QUERY && query.chars().all(|c| c.is_alphanumeric() || c == ' ') && !query.starts_with(' ')
}

/// Something `/` can insert. The `|` marks where the cursor goes.
pub struct Block {
    pub name: &'static str,
    pub text: &'static str,
}

pub const BLOCKS: [Block; 15] = [
    Block { name: "Heading 1", text: "# |" },
    Block { name: "Heading 2", text: "## |" },
    Block { name: "Heading 3", text: "### |" },
    Block { name: "Bullet list", text: "- |" },
    Block { name: "Numbered list", text: "1. |" },
    Block { name: "Task list", text: "- [ ] |" },
    Block { name: "Quote", text: "> |" },
    Block { name: "Note box", text: "> [!NOTE]\n> |" },
    Block { name: "Tip box", text: "> [!TIP]\n> |" },
    Block { name: "Warning box", text: "> [!WARNING]\n> |" },
    Block { name: "Code", text: "```|\n\n```" },
    Block { name: "Formula", text: "$$\n|\n$$" },
    Block { name: "Diagram", text: "```mermaid\ngraph LR\n    A[|] --> B\n```" },
    Block { name: "Table", text: "| | |  |\n| --- | --- |\n|  |  |" },
    Block { name: "Divider", text: "---\n|" },
];

impl Block {
    /// The text without the cursor mark, and where the cursor goes.
    pub fn expand(&self) -> (String, usize) {
        // In a table, the mark is the second bar.
        let mark = if self.name == "Table" { 2 } else { self.text.find('|').unwrap_or(self.text.len()) };
        let mut text = self.text.to_owned();
        text.remove(mark);
        (text, mark)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn at_end(text: &str) -> Option<Typing> {
        typing(text, text.len())
    }

    #[test]
    fn recognises_links() {
        assert_eq!(at_end("ü [[Lin"), Some(Typing::Link { from: 5, query: "Lin".into() }));
        assert_eq!(at_end("[[Linear]] and"), None);
    }

    #[test]
    fn recognises_blocks_only_at_the_start_of_a_line() {
        assert_eq!(at_end("x\n  /tab"), Some(Typing::Block { from: 4, query: "tab".into() }));
        assert_eq!(at_end("1/2"), None);
        assert_eq!(at_end("/home/me"), None);
    }

    fn formula(from: usize, query: &str) -> Option<Typing> {
        Some(Typing::Formula { from, query: query.into() })
    }

    #[test]
    fn recognises_commands_in_formulas() {
        assert_eq!(at_end("$\\al"), formula(1, "\\al"));
        assert_eq!(at_end("$$\n\\fra"), formula(3, "\\fra"));
        assert_eq!(at_end("$x + /square ro"), formula(5, "square ro"));
        assert_eq!(typing("$\\al$", 4), formula(1, "\\al"));
        assert_eq!(at_end("$a/b"), None, "a fraction");
    }

    #[test]
    fn recognises_words_in_formulas() {
        assert_eq!(typing("$2 sum$", 6), Some(Typing::Word { from: 3, query: "sum".into() }));
        assert_eq!(typing("$ab$", 3), None);
        assert_eq!(typing("$\\text{sum}$", 10), None, "real words");
    }

    #[test]
    fn recognises_formulas_among_words() {
        assert_eq!(at_end("so /alp"), formula(3, "alp"));
        assert_eq!(at_end("so \\alp"), formula(3, "\\alp"));
        assert_eq!(at_end("so /a"), None);
        assert_eq!(at_end("and/or"), None);
        assert_eq!(at_end("$x$ /home/me"), None);
    }

    #[test]
    fn every_block_says_where_the_cursor_goes() {
        for block in &BLOCKS {
            let (text, cursor) = block.expand();
            assert!(cursor <= text.len() && text.is_char_boundary(cursor), "{}", block.name);
        }
        assert_eq!(BLOCKS[13].expand().0, "|  |  |\n| --- | --- |\n|  |  |");
    }
}
