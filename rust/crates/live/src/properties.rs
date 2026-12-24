//! The block between two `---` at the top of a note.
//!
//! Swift: MarkdownFrontMatter in MarkdownChrome.swift

use highlight::escaped;

/// Names and values. `None` for anything but simple lists of them, which stays as it was written.
pub fn read(source: &str) -> Option<Vec<(String, String)>> {
    let mut rows: Vec<(String, String)> = Vec::new();
    for line in source.lines().skip(1).map(str::trim) {
        if line == "---" {
            return Some(rows);
        }
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        if let (Some(item), Some((_, value))) = (line.strip_prefix("- "), rows.last_mut()) {
            if !value.is_empty() {
                value.push_str(", ");
            }
            value.push_str(item);
            continue;
        }
        let (name, value) = line.split_once(':').filter(|(name, _)| !name.is_empty())?;
        let value = value.trim();
        let is_open = |start, end| value.starts_with(start) && !value.ends_with(end);
        if is_open('[', ']') || is_open('{', '}') {
            return None;
        }
        rows.push((name.to_owned(), value.to_owned()));
    }
    None
}

/// The folded table in place of the block.
pub fn html(rows: &[(String, String)]) -> String {
    let row =
        |(name, value): &(String, String)| format!("<tr><th>{}</th><td>{}</td></tr>", escaped(name), escaped(value));
    let rows: String = rows.iter().map(row).collect();
    format!("<details class=\"properties\"><summary>Properties</summary><table>{rows}</table></details>")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn simple_properties_are_read() {
        let source = "---\n# a comment\ntitle: Rings: a story\ntags:\n  - saturn\n  - ice\nlist: [1, 2]\n---";
        let rows = read(source).expect("simple");
        assert_eq!(rows[0], ("title".to_owned(), "Rings: a story".to_owned()));
        assert_eq!(rows[1].1, "saturn, ice");
        assert!(html(&rows).contains("<th>list</th><td>[1, 2]</td>"));
    }

    #[test]
    fn anything_else_stays_as_it_is() {
        for source in ["---\nno colon\n---", "---\na: [1,\n  2]\n---", "---\na: 1", "---\n: 1\n---"] {
            assert_eq!(read(source), None, "{source}");
        }
    }
}
