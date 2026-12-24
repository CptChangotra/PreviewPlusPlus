//! What a document calls its pages, such as "iv" or "A-3".

use lopdf::{Dictionary, Document, Object, decode_text_string};

/// How deep the tree of numbers may nest before it is taken for a loop.
const MAX_DEPTH: usize = 32;

/// How the pages from `first` on are numbered.
struct Range<'a> {
    first: usize,
    entry: &'a Dictionary,
}

/// One label per page, or nothing when the document has none of its own.
pub fn read(document: &Document, count: usize) -> Vec<String> {
    let root =
        document.catalog().and_then(|catalog| catalog.get_deref(b"PageLabels", document)).and_then(Object::as_dict);
    let Ok(root) = root else { return Vec::new() };
    let mut ranges = Vec::new();
    collect(document, root, 0, &mut ranges);
    ranges.sort_by_key(|range| range.first);
    if ranges.is_empty() {
        return Vec::new();
    }
    (0..count)
        .map(|page| match ranges.iter().rfind(|range| range.first <= page) {
            Some(range) => label(document, range, page),
            None => (page + 1).to_string(),
        })
        .collect()
}

fn collect<'a>(document: &'a Document, node: &'a Dictionary, depth: usize, ranges: &mut Vec<Range<'a>>) {
    if depth > MAX_DEPTH {
        return;
    }
    if let Ok(numbers) = node.get_deref(b"Nums", document).and_then(Object::as_array) {
        ranges.extend(numbers.as_chunks::<2>().0.iter().filter_map(|[first, entry]| {
            let first = usize::try_from(first.as_i64().ok()?).ok()?;
            let entry = document.dereference(entry).ok()?.1.as_dict().ok()?;
            Some(Range { first, entry })
        }));
    }
    if let Ok(children) = node.get_deref(b"Kids", document).and_then(Object::as_array) {
        for child in children.iter().filter_map(|child| document.dereference(child).ok()?.1.as_dict().ok()) {
            collect(document, child, depth + 1, ranges);
        }
    }
}

fn label(document: &Document, range: &Range, page: usize) -> String {
    let entry = |key: &[u8]| range.entry.get_deref(key, document).ok();
    let prefix = entry(b"P").and_then(|prefix| decode_text_string(prefix).ok()).unwrap_or_default();
    let start = entry(b"St").and_then(|start| start.as_i64().ok()).and_then(|start| usize::try_from(start).ok());
    let number = start.unwrap_or(1).max(1).saturating_add(page - range.first);
    let number = match entry(b"S").and_then(|style| style.as_name().ok()) {
        Some(b"D") => number.to_string(),
        Some(b"R") => roman(number),
        Some(b"r") => roman(number).to_lowercase(),
        Some(b"A") => letters(number),
        Some(b"a") => letters(number).to_lowercase(),
        _ => String::new(),
    };
    format!("{prefix}{number}")
}

fn roman(mut number: usize) -> String {
    const SIGNS: [(usize, &str); 13] = [
        (1000, "M"),
        (900, "CM"),
        (500, "D"),
        (400, "CD"),
        (100, "C"),
        (90, "XC"),
        (50, "L"),
        (40, "XL"),
        (10, "X"),
        (9, "IX"),
        (5, "V"),
        (4, "IV"),
        (1, "I"),
    ];
    // Nobody writes such numbers, and damaged files should not produce endless text.
    if number > 9_999 {
        return number.to_string();
    }
    let mut text = String::new();
    for (value, sign) in SIGNS {
        while number >= value {
            text.push_str(sign);
            number -= value;
        }
    }
    text
}

/// A to Z, then AA to ZZ, then AAA to ZZZ.
fn letters(number: usize) -> String {
    let (letter, times) = ((number - 1) % 26, (number - 1) / 26 + 1);
    let letter = char::from(b'A' + letter as u8);
    if times > 40 { number.to_string() } else { letter.to_string().repeat(times) }
}

#[cfg(test)]
mod tests {
    use super::*;
    use lopdf::dictionary;

    #[test]
    fn books_count_their_preface_in_roman_numbers() {
        let mut document = Document::new();
        let numbers = vec![
            0.into(),
            dictionary! { "S" => "r" }.into(),
            2.into(),
            dictionary! { "S" => "D" }.into(),
            4.into(),
            dictionary! { "S" => "A", "P" => Object::string_literal("App-"), "St" => 26 }.into(),
        ];
        let catalog = document.add_object(dictionary! { "PageLabels" => dictionary! { "Nums" => numbers } });
        document.trailer.set("Root", catalog);
        assert_eq!(read(&document, 6), ["i", "ii", "1", "2", "App-Z", "App-AA"]);
    }

    #[test]
    fn most_documents_have_none() {
        let mut document = Document::new();
        let catalog = document.add_object(dictionary! {});
        document.trailer.set("Root", catalog);
        assert!(read(&document, 3).is_empty());
    }

    #[test]
    fn writes_roman_numbers() {
        assert_eq!([4, 9, 14, 1994].map(roman), ["IV", "IX", "XIV", "MCMXCIV"]);
    }
}
