use crate::support::{document, plain};
use lopdf::dictionary;
use model::search::FindOptions;

#[test]
fn reads_words_where_they_are() {
    let file = plain(&["Hello wide world"]);
    let line = &file.text(0).unwrap()[0];
    assert_eq!(line.text(), "Hello wide world");
    let first = &line.words[0].bounds;
    // The baseline is 100 points from the top of a 600 point page.
    assert!((first.x - 50.0).abs() < 1.0, "{first:?}");
    assert!(first.y > 80.0 && first.y < 90.0 && first.bottom() > 100.0, "{first:?}");
}

#[test]
fn rotated_pages_are_described_as_seen() {
    let file = document(&["Sideways"], || dictionary! { "Rotate" => 90 });
    let size = file.page_sizes()[0];
    assert_eq!((size.width, size.height), (600.0, 400.0));
    let word = file.text(0).unwrap()[0].words[0].bounds;
    assert!(word.right() <= 600.0 && word.bottom() <= 400.0 && word.y >= 0.0, "{word:?}");
}

#[test]
fn finds_text_on_the_right_page() {
    let pattern = find::Pattern::new("second page", FindOptions::default()).unwrap().unwrap();
    let file = plain(&["First page", "Second PAGE"]);
    let found: Vec<_> = (0..2).flat_map(|page| pdf::find(&file.text(page).unwrap(), page, &pattern)).collect();
    assert_eq!(found.len(), 1);
    assert_eq!(found[0].page, 1);
}

#[test]
fn rejects_files_that_are_not_pdfs() {
    assert!(pdf::PdfFile::open(std::sync::Arc::new(b"not a pdf".to_vec())).is_err());
}
