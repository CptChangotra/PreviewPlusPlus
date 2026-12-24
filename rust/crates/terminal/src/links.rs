/// The file name or address around a column, without the punctuation of the sentence it is in.
pub fn link_at(cells: &[String], column: usize) -> Option<String> {
    let ends = |text: &String| text == " " || text.chars().next().is_none_or(|c| "\"'`()[]<>{}│|,".contains(c));
    if cells.get(column).is_none_or(ends) {
        return None;
    }
    let from = cells[..column].iter().rposition(ends).map_or(0, |end| end + 1);
    let to = cells[column..].iter().position(ends).map_or(cells.len(), |length| column + length);
    let text = cells[from..to].concat();
    let text = text.trim_matches(|c| ".:;!?".contains(c));
    (!text.is_empty()).then(|| text.to_owned())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn links_under_the_pointer() {
        let cells: Vec<String> = "see (src/App.swift:12), https://a.b/c?d=1.".chars().map(String::from).collect();
        assert_eq!(link_at(&cells, 6).as_deref(), Some("src/App.swift:12"));
        assert_eq!(link_at(&cells, 30).as_deref(), Some("https://a.b/c?d=1"));
        assert_eq!(link_at(&cells, 3), None);
        assert_eq!(link_at(&cells, 300), None);
    }
}
