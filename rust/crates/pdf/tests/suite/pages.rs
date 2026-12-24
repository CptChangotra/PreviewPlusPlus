use crate::support::{edited, open, page_texts, plain};
use model::pdf::{AnnotationShape, InkColor, PageStyle, PdfEdit, Point};

#[test]
fn moves_deletes_and_duplicates() {
    let file = plain(&["one", "two", "three"]);
    assert_eq!(page_texts(&edited(&file, PdfEdit::MovePage { from: 0, to: 2 })), ["two", "three", "one"]);
    assert_eq!(page_texts(&edited(&file, PdfEdit::MovePage { from: 2, to: 0 })), ["three", "one", "two"]);
    assert_eq!(page_texts(&edited(&file, PdfEdit::DeletePages { pages: vec![0, 2] })), ["two"]);
    assert_eq!(
        page_texts(&edited(&file, PdfEdit::DuplicatePages { pages: vec![1, 0] })),
        ["one", "one", "two", "two", "three"]
    );
}

#[test]
fn deleted_pages_leave_the_file() {
    let file = edited(&plain(&["keep", "secret"]), PdfEdit::DeletePages { pages: vec![1] });
    let document = lopdf::Document::load_mem(file.bytes()).unwrap();
    let leaked = document.objects.values().any(|object| {
        object.as_stream().is_ok_and(|stream| {
            stream.get_plain_content().is_ok_and(|content| String::from_utf8_lossy(&content).contains("secret"))
        })
    });
    assert!(!leaked);
}

#[test]
fn the_last_page_stays() {
    let file = plain(&["only"]);
    assert!(pdf::edit::apply(&file, &PdfEdit::DeletePages { pages: vec![0] }, None).is_err());
}

#[test]
fn rotation_adds_up_and_wraps() {
    let mut file = plain(&["turn"]);
    for expected in [(600.0, 400.0), (400.0, 600.0), (600.0, 400.0), (400.0, 600.0)] {
        file = edited(&file, PdfEdit::RotatePages { pages: vec![0], degrees: -90 });
        let size = file.page_sizes()[0];
        assert_eq!((size.width, size.height), expected);
    }
}

#[test]
fn inserted_pages_match_their_neighbour() {
    for style in [PageStyle::Blank, PageStyle::Ruled, PageStyle::Grid] {
        let file = edited(&plain(&["one", "two"]), PdfEdit::InsertPage { at: 1, style });
        assert_eq!(page_texts(&file), ["one", "", "two"]);
        assert_eq!(file.page_sizes()[1], file.page_sizes()[0]);
    }
}

#[test]
fn imports_every_page_of_another_file() {
    let file = plain(&["one", "two"]);
    let source = plain(&["alpha", "beta"]);
    let edit = PdfEdit::ImportPages { source: "other.pdf".into(), at: 1, pages: Vec::new() };
    let merged = open(pdf::edit::apply(&file, &edit, Some(source.bytes())).unwrap());
    assert_eq!(page_texts(&merged), ["one", "alpha", "beta", "two"]);
}

#[test]
fn imports_only_the_chosen_pages() {
    let (file, source) = (plain(&["one"]), plain(&["alpha", "beta", "gamma"]));
    let import = |pages| {
        let edit = PdfEdit::ImportPages { source: "other.pdf".into(), at: 1, pages };
        pdf::edit::apply(&file, &edit, Some(source.bytes()))
    };
    assert_eq!(page_texts(&open(import(vec![2, 0]).unwrap())), ["one", "alpha", "gamma"]);
    assert!(import(vec![3]).is_err());
}

#[test]
fn notes_on_a_duplicate_are_independent() {
    let note = AnnotationShape::Note { at: Point { x: 10.0, y: 10.0 }, text: "original".into() };
    let file = edited(
        &plain(&["page"]),
        PdfEdit::AddAnnotation { id: "note".into(), page: 0, color: InkColor::Yellow, shape: note },
    );
    let file = edited(&file, PdfEdit::DuplicatePages { pages: vec![0] });
    let notes = file.annotations().unwrap();
    assert_eq!(notes.len(), 2);
    assert_ne!(notes[0].id, notes[1].id);
    let file = edited(&file, PdfEdit::RemoveAnnotations { ids: vec![notes[1].id.clone()] });
    assert_eq!(file.annotations().unwrap()[0].page, 0);
}

#[test]
fn new_documents_have_one_page() {
    let file = open(pdf::create::blank(PageStyle::Blank).unwrap());
    assert_eq!(file.page_count(), 1);
}

#[test]
fn extracted_pages_are_a_file_of_their_own() {
    let file = plain(&["one", "two", "three"]);
    let extracted = |pages: &[usize]| pdf::edit::extract(&file, pages).map(|bytes| page_texts(&open(bytes)));
    assert_eq!(extracted(&[2, 0]).unwrap(), ["one", "three"]);
    assert_eq!(extracted(&[0, 1, 2]).unwrap(), ["one", "two", "three"]);
    assert!(extracted(&[]).is_err() && extracted(&[3]).is_err());
}
