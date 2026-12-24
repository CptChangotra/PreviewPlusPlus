use crate::support::{color_at, edited, open, plain};
use model::pdf::{AnnotationShape, InkColor, PdfEdit, Point, Rect, RedactionMark};

#[test]
fn nothing_is_left_under_a_redaction() {
    let note = AnnotationShape::Note { at: Point { x: 300.0, y: 300.0 }, text: "hidden note".into() };
    let file = edited(
        &plain(&["Secret name", "Public"]),
        PdfEdit::AddAnnotation { id: "note".into(), page: 0, color: InkColor::Yellow, shape: note },
    );
    let word = file.text(0).unwrap()[0].words[0].bounds;

    let redacted = open(pdf::redact::export(&file, &[RedactionMark { page: 0, rect: word }]).unwrap());

    assert_eq!(redacted.page_count(), 2);
    assert_eq!(redacted.page_sizes(), file.page_sizes());
    assert!(redacted.text(0).unwrap().is_empty(), "no text layer survives");
    assert!(redacted.annotations().unwrap().is_empty());
    assert_eq!(color_at(&redacted, 0, word.x + word.width / 2.0, word.y + word.height / 2.0), [0; 3]);
    assert_eq!(color_at(&redacted, 0, 200.0, 400.0), [255; 3], "the rest is untouched");
}

#[test]
fn marks_that_hide_nothing_are_refused() {
    let file = plain(&["text"]);
    let mark = |page, x, width| RedactionMark { page, rect: Rect { x, y: 10.0, width, height: 10.0 } };
    for marks in [
        vec![],
        vec![mark(5, 0.0, 10.0)],
        vec![mark(0, 900.0, 10.0)],
        vec![mark(0, 0.0, 0.0)],
        vec![mark(0, f64::NAN, 1.0)],
    ] {
        assert!(pdf::redact::export(&file, &marks).is_err());
    }
}
