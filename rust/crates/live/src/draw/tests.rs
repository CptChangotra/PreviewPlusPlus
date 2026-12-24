use super::*;

fn page(text: &str, touched: &[Range<usize>], rendered: &[(&str, &str)]) -> Page {
    let rendered = rendered.iter().map(|(source, html)| ((*source).to_owned(), (*html).to_owned())).collect();
    let view = View { touched, marks: &[], rendered: &rendered, with_pictures: true };
    draw(text, &Note::of(text, true), &view)
}

fn html(text: &str, touched: &[Range<usize>]) -> Vec<String> {
    page(text, touched, &[]).rows.into_iter().map(|row| row.html).collect()
}

/// What is left of an element without its tags. Replaced parts are written as `_`.
fn letters(row: &Row) -> String {
    let mut rest = row.html.as_str();
    let mut letters = String::new();
    let mut skipped = 0;
    while let Some(start) = rest.find('<') {
        if skipped == 0 {
            letters.push_str(&rest[..start]);
        }
        let end = start + rest[start..].find('>').expect("a tag ends");
        let tag = &rest[start..=end];
        if skipped > 0 && !tag.starts_with("<br") {
            if tag.starts_with("</") { skipped -= 1 } else { skipped += 1 }
        } else if let Some((_, length)) = tag.split_once("data-length=\"") {
            letters.push_str(&"_".repeat(length.split('"').next().unwrap().parse().unwrap()));
            skipped = 1;
        }
        rest = &rest[end + 1..];
    }
    letters.replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", "\"").replace("&amp;", "&")
}

const NOTE: &str = "---\na: b\n---\n# T *x*\n\n- [x] **a** `b`\n  1. c\n> q\n> r\n\n> [!tip] t\n> u\n\n| a | b |\n|--|--|\n| $x$ | d |\n\n$$\ny\n$$\n```rust\nlet ä = 1;\n```\n<div>\nz\n</div>\n\n![p](q.png) e \\* ü $m$ ==n== #o [l](k) [[w|v]]\n***";

#[test]
fn every_letter_keeps_its_place() {
    for touched in [vec![], vec![0..NOTE.len()], vec![20..20], vec![150..150]] {
        let page = page(NOTE, &touched, &[("> [!tip] t\n> u", "<p>box</p>"), ("![p](q.png)", "<img>")]);
        let mut end = 0;
        for row in &page.rows {
            assert_eq!(row.range.start, end, "nothing is left out");
            end = row.range.end + 1;
            let source = &NOTE[row.range.clone()];
            let letters = letters(row);
            assert_eq!(letters.encode_utf16().count(), source.encode_utf16().count(), "{letters:?} for {source:?}");
            assert!(letters.chars().zip(source.chars()).all(|(a, b)| a == b || a == '_'), "{letters:?} for {source:?}");
        }
        assert_eq!(end, NOTE.len() + 1);
    }
}

#[test]
fn signs_show_only_where_the_cursor_is() {
    let away = &html("a **b** c", &[0..0])[0];
    assert!(away.contains("<span class=\"strong\"><span class=\"hidden-sign\">**</span>b"), "{away}");
    for cursor in [2, 4, 7] {
        let near = &html("a **b** c", &[cursor..cursor])[0];
        assert!(near.contains("<span class=\"sign\">**</span>") && !near.contains("hidden-sign"), "{near}");
    }
}

#[test]
fn headings_know_the_space_around_them() {
    let rows = html("## a\n\n# b\nc", &[]);
    assert!(rows[0].starts_with("<div class=\"line h2 before-blank\">"), "{}", rows[0]);
    assert!(rows[2].starts_with("<div class=\"line h1 after-blank\">"), "{}", rows[2]);
}

#[test]
fn lists_have_bullets_and_boxes() {
    let rows = html("- a\n  - [ ] b\n1. c", &[0..0]);
    assert_eq!(page("  - a", &[], &[]).rows[0].signs, 4);
    assert!(rows[0].contains("item dot") && rows[0].contains("<span class=\"hidden-sign\">- </span>a"));
    assert!(rows[1].contains("aria-checked=\"false\"") && rows[1].contains("--depth: 1"));
    assert!(rows[2].contains("item ordered") && rows[2].contains("<span class=\"sign\">1. </span>c"));
}

#[test]
fn formulas_stand_in_the_text() {
    let away = &html("so $a<b$ is", &[0..0])[0];
    assert!(away.contains("data-length=\"5\" data-at=\"4\""), "{away}");
    assert!(away.contains("data-latex=\"a&lt;b\" data-inline"), "{away}");
    assert!(html("so $a<b$ is", &[3..3])[0].contains(">$a&lt;b$</span>"));
    // A formula with a mistake shows its source.
    let marks = [(4..5, crate::WRONG)];
    let view = View { touched: &[], marks: &marks, rendered: &HashMap::new(), with_pictures: true };
    let wrong = draw("so $a$", &Note::of("so $a$", true), &view);
    assert!(wrong.rows[0].html.contains("source") && !wrong.rows[0].html.contains("data-latex"));
}

#[test]
fn blocks_take_the_place_of_their_lines() {
    let text = "a\n$$\nx\n$$\nb";
    let rows = page(text, &[0..0], &[]).rows;
    assert_eq!(
        rows.iter().map(|row| (row.line, row.is_block)).collect::<Vec<_>>(),
        [(0, false), (1, true), (4, false)]
    );
    assert!(rows[1].html.contains("data-length=\"7\" data-at=\"3\""), "{}", rows[1].html);
    let touched = html(text, &[5..5]);
    assert_eq!(touched.len(), 5);
    assert!(touched[1].contains("filled filled-top source-line"), "{}", touched[1]);
}

#[test]
fn boxes_are_quotes_until_they_are_rendered() {
    let text = "> [!tip] T\n> a";
    let unknown = page(text, &[], &[]);
    assert_eq!(unknown.missing, [text]);
    assert_eq!(unknown.rows.len(), 2);
    let known = page(text, &[], &[(text, "<p>T</p>")]);
    assert!(known.missing.is_empty() && known.rows[0].is_block);
    // The cursor goes behind the `> ` of the second line.
    assert!(known.rows[0].html.contains("data-at=\"13\""), "{}", known.rows[0].html);
    assert_eq!(page(text, &[3..3], &[(text, "<p>T</p>")]).rows.len(), 2);
}

#[test]
fn tables_show_styled_cells() {
    let rows = html("| **a** | b |\n|:-:|--:|\n| `x \\| y` | [[M]] |", &[]);
    assert_eq!(rows.len(), 1);
    assert!(rows[0].contains("<th class=\"center\"><span class=\"strong\">a</span></th>"), "{}", rows[0]);
    assert!(rows[0].contains("<span class=\"code\" spellcheck=\"false\">x | y</span></td>"), "{}", rows[0]);
    assert!(rows[0].contains("data-at=\"2\""), "{}", rows[0]);
}

#[test]
fn fences_are_seen_only_while_code_is_edited() {
    let rows = html("```rust\nlet a;\n```", &[]);
    assert!(rows[0].contains("fence") && rows[0].contains(">rust</span>"), "{}", rows[0]);
    assert!(rows[1].contains("<span class=\"hl-keyword\">let</span>"), "{}", rows[1]);
    assert!(!html("```rust\nlet a;\n```", &[9..9])[0].contains("hidden-sign"));
}
