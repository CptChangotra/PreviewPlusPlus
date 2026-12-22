//! What the user is in the middle of typing, so that the editor can offer to finish it.

use super::offsets::line_start;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Typing {
    /// `[[lin`
    Link { from: usize, query: String },
    /// `/tab` at the start of a line
    Block { from: usize, query: String },
    /// `\al` inside math
    Formula { from: usize, query: String },
}

/// `from` is where the text to be replaced begins.
pub fn typing(text: &str, cursor: usize) -> Option<Typing> {
    let start = line_start(text, cursor);
    let line = &text[start..cursor];
    if let Some(position) = line.rfind("[[") {
        let query = &line[position + 2..];
        if !query.contains([']', '|', '#']) {
            return Some(Typing::Link { from: start + position + 2, query: query.to_owned() });
        }
    }
    let trimmed = line.trim_start();
    if let Some(query) = trimmed.strip_prefix('/')
        && query.chars().all(|c| c.is_alphanumeric() || c == ' ')
        && query.len() < 20
    {
        return Some(Typing::Block { from: cursor - trimmed.len(), query: query.to_owned() });
    }
    if let Some(position) = line.rfind('\\') {
        let query = &line[position + 1..];
        // A lone backslash is still an escape.
        if !query.is_empty() && query.chars().all(|c| c.is_ascii_alphabetic()) && is_math(text, start + position) {
            return Some(Typing::Formula { from: start + position, query: query.to_owned() });
        }
    }
    None
}

/// Whether `position` is between dollar signs, on its line or in a block.
fn is_math(text: &str, position: usize) -> bool {
    let start = line_start(text, position);
    let in_block = text[..start].lines().filter(|line| line.trim() == "$$").count() % 2 == 1;
    let signs = text[start..position].replace("\\$", "").matches('$').count();
    in_block || signs % 2 == 1 || text[start..position].contains("$$") && signs % 4 == 2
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

    #[test]
    fn recognises_formulas_only_in_math() {
        assert_eq!(at_end("$\\al"), Some(Typing::Formula { from: 1, query: "al".into() }));
        assert_eq!(at_end("$$\n\\fra"), Some(Typing::Formula { from: 3, query: "fra".into() }));
        assert_eq!(at_end("$x$ \\al"), None);
        assert_eq!(at_end("$$\nx\n$$\n\\al"), None);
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
