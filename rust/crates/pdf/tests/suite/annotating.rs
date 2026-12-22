use crate::support::{color_at, document, edited, plain};
use lopdf::dictionary;
use model::pdf::{AnnotationShape, Figure, InkColor, MarkupStyle, PdfEdit, Point, Rect};

fn add(page: usize, color: InkColor, shape: AnnotationShape) -> PdfEdit {
    PdfEdit::AddAnnotation { page, color, shape }
}

fn box_shape(figure: Figure) -> AnnotationShape {
    AnnotationShape::Figure {
        figure,
        start: Point { x: 60.0, y: 200.0 },
        end: Point { x: 160.0, y: 260.0 },
        width: 4.0,
    }
}

fn assert_close(a: f64, b: f64) {
    assert!((a - b).abs() < 0.01, "{a} is not {b}");
}

/// Every shape must read back as it was written, on upright and on rotated pages.
#[test]
fn shapes_survive_saving() {
    let rect = Rect { x: 40.0, y: 300.0, width: 150.0, height: 60.0 };
    let shapes = [
        AnnotationShape::Markup { style: MarkupStyle::Highlight, lines: vec![rect], text: "words".into() },
        AnnotationShape::Markup { style: MarkupStyle::Strikethrough, lines: vec![rect, rect], text: "words".into() },
        AnnotationShape::Note { at: Point { x: 30.0, y: 30.0 }, text: "Prüfung: ∑ und\nzweite Zeile".into() },
        AnnotationShape::TextBox { rect, text: "In the box".into(), font_size: 14.0 },
        AnnotationShape::Ink {
            strokes: vec![vec![Point { x: 10.0, y: 20.0 }, Point { x: 50.0, y: 90.0 }]],
            width: 3.0,
        },
        box_shape(Figure::Rectangle),
        box_shape(Figure::Ellipse),
        box_shape(Figure::Line),
        box_shape(Figure::Arrow),
    ];
    for rotation in [0, 90, 180, 270] {
        for shape in &shapes {
            let file = document(&["Page"], || dictionary! { "Rotate" => rotation });
            let file = edited(&file, add(0, InkColor::Pink, shape.clone()));
            let found = file.annotations().unwrap();
            assert_eq!(found.len(), 1);
            assert_eq!(found[0].color, InkColor::Pink, "{shape:?}");
            assert_same(&found[0].shape, shape);
        }
    }
}

/// Equal up to the rounding of stored coordinates.
fn assert_same(a: &AnnotationShape, b: &AnnotationShape) {
    let numbers = |shape: &AnnotationShape| -> Vec<f64> {
        let text = format!("{shape:?}");
        text.split(|c: char| !(c.is_ascii_digit() || c == '.' || c == '-'))
            .filter_map(|part| part.parse().ok())
            .collect()
    };
    let words = |shape: &AnnotationShape| -> String {
        format!("{shape:?}").chars().filter(|c| !(c.is_ascii_digit() || *c == '.' || *c == '-')).collect()
    };
    assert_eq!(words(a), words(b));
    numbers(a).iter().zip(numbers(b)).for_each(|(a, b)| assert_close(*a, b));
}

#[test]
fn annotations_are_drawn_where_they_were_placed() {
    for rotation in [0, 90, 180, 270] {
        let file = document(&[""], || dictionary! { "Rotate" => rotation });
        let file = edited(&file, add(0, InkColor::Blue, box_shape(Figure::Rectangle)));
        let [r, _, b] = color_at(&file, 0, 60.0, 230.0);
        assert!(b > r + 100, "no blue edge at rotation {rotation}");
        assert_eq!(color_at(&file, 0, 110.0, 230.0), [255; 3], "the middle stays clear");
    }
}

#[test]
fn highlights_keep_text_readable() {
    let file = plain(&["Hello"]);
    let word = file.text(0).unwrap()[0].words[0].bounds;
    let darkest = |file: &pdf::PdfFile| {
        let image = file.render(0, pdf::RenderOptions { scale: 2.0, dark: false }).unwrap();
        image
            .pixels
            .as_chunks::<4>()
            .0
            .iter()
            .map(|p| u32::from(p[0]) + u32::from(p[1]) + u32::from(p[2]))
            .min()
            .unwrap()
    };
    let shape = AnnotationShape::Markup { style: MarkupStyle::Highlight, lines: vec![word], text: "Hello".into() };
    let marked = edited(&file, add(0, InkColor::Yellow, shape));
    assert!(darkest(&marked) <= darkest(&file) + 10);
    let [r, _, b] = color_at(&marked, 0, word.x + 0.5, word.y + 1.0);
    assert!(r > b + 40, "the background is yellow");
}

#[test]
fn text_boxes_grow_to_fit() {
    let rect = Rect { x: 40.0, y: 40.0, width: 80.0, height: 10.0 };
    let shape = AnnotationShape::TextBox { rect, text: "several words that need lines".into(), font_size: 12.0 };
    let file = edited(&plain(&[""]), add(0, InkColor::Black, shape));
    assert!(file.annotations().unwrap()[0].bounds.height > 40.0);
}

#[test]
fn updates_and_removals_touch_only_their_target() {
    let file = edited(&plain(&["Page"]), add(0, InkColor::Green, box_shape(Figure::Ellipse)));
    let file = edited(&file, add(0, InkColor::Pink, box_shape(Figure::Line)));
    let [ellipse, line] = file.annotations().unwrap().try_into().unwrap();

    let moved = ellipse.shape.moved(100.0, 0.0);
    let file = edited(&file, PdfEdit::UpdateAnnotation { id: ellipse.id.clone(), color: InkColor::Blue, shape: moved });
    let after = file.annotations().unwrap();
    assert_eq!(after[0].id, ellipse.id);
    assert_eq!(after[0].color, InkColor::Blue);
    assert_close(after[0].bounds.x, ellipse.bounds.x + 100.0);
    assert_eq!(after[1], line);

    let file = edited(&file, PdfEdit::RemoveAnnotations { ids: vec![ellipse.id] });
    assert_eq!(file.annotations().unwrap(), [line]);
}

#[test]
fn pictures_can_be_added_and_stretched() {
    // One red pixel.
    let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC";
    let rect = Rect { x: 100.0, y: 100.0, width: 50.0, height: 50.0 };
    let file = edited(&plain(&[""]), add(0, InkColor::Black, AnnotationShape::Picture { rect, png: Some(png.into()) }));
    assert_eq!(color_at(&file, 0, 125.0, 125.0), [255, 0, 0]);

    let id = file.annotations().unwrap()[0].id.clone();
    let wide = AnnotationShape::Picture { rect: Rect { width: 200.0, ..rect }, png: None };
    let file = edited(&file, PdfEdit::UpdateAnnotation { id, color: InkColor::Black, shape: wide });
    assert_eq!(color_at(&file, 0, 280.0, 125.0), [255, 0, 0]);
}
