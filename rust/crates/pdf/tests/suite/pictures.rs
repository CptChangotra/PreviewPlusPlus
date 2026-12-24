use crate::support::{color_at, document, edited, open, plain};
use base64::{Engine, prelude::BASE64_STANDARD};
use image::{ImageFormat, Rgb, RgbImage};
use lopdf::dictionary;
use model::pdf::{AnnotationShape, InkColor, PdfEdit, Placement, Rect};
use pdf::PdfFile;
use std::io::Cursor;

const RED: [u8; 3] = [255, 0, 0];
const BLUE: [u8; 3] = [0, 0, 255];

/// The left half is red, the right one blue.
fn picture(format: ImageFormat) -> String {
    let picture = RgbImage::from_fn(40, 20, |x, _| Rgb(if x < 20 { RED } else { BLUE }));
    let mut bytes = Cursor::new(Vec::new());
    picture.write_to(&mut bytes, format).unwrap();
    BASE64_STANDARD.encode(bytes.into_inner())
}

fn add(file: &PdfFile, place: Placement, png: String) -> PdfFile {
    let shape = AnnotationShape::Picture { place, png: Some(png) };
    edited(file, PdfEdit::AddAnnotation { id: "picture".into(), page: 0, color: InkColor::Black, shape })
}

fn change(file: &PdfFile, place: Placement) -> PdfFile {
    let shape = AnnotationShape::Picture { place, png: None };
    edited(file, PdfEdit::UpdateAnnotation { id: "picture".into(), page: 0, color: InkColor::Black, shape })
}

fn place_of(file: &PdfFile) -> Placement {
    let AnnotationShape::Picture { place, png: None } = file.annotations().unwrap()[0].shape else { panic!() };
    place
}

fn is_near(a: Placement, b: Placement) -> bool {
    let numbers = |place: Placement| {
        let Placement { rect, turn, crop } = place;
        [rect.x, rect.y, rect.width, rect.height, turn, crop.x, crop.y, crop.width, crop.height]
    };
    numbers(a).iter().zip(numbers(b)).all(|(a, b)| (a - b).abs() < 0.01)
}

#[test]
fn pictures_can_be_added_and_stretched() {
    let rect = Rect { x: 100.0, y: 100.0, width: 100.0, height: 50.0 };
    for format in [ImageFormat::Png, ImageFormat::Jpeg] {
        let file = add(&plain(&[""]), Placement::upright(rect), picture(format));
        let colors = |file: &PdfFile, xs: [f64; 2]| xs.map(|x| color_at(file, 0, x, 125.0));
        let [left, right] = colors(&file, [110.0, 190.0]);
        assert!(left[0] > 240 && left[2] < 20 && right[2] > 240 && right[0] < 20, "{left:?} {right:?}");
        let wide = change(&file, Placement::upright(Rect { width: 200.0, ..rect }));
        assert!(color_at(&wide, 0, 280.0, 125.0)[2] > 240);
    }
}

/// On every page, however it is turned, a picture shows the way it was placed.
#[test]
fn turned_and_cropped_pictures_look_right_and_can_be_changed_again() {
    let rect = Rect { x: 100.0, y: 200.0, width: 100.0, height: 50.0 };
    let turned = Placement { turn: 90.0, ..Placement::upright(rect) };
    // Three quarters are left: all of the red half, half of the blue one.
    let cropped = Placement { crop: Rect { x: 0.0, y: 0.0, width: 0.75, height: 0.5 }, ..Placement::upright(rect) };
    for rotation in [0, 90, 180, 270] {
        let page = document(&[""], || dictionary! { "Rotate" => rotation });
        let file = add(&page, turned, picture(ImageFormat::Png));
        assert!(is_near(place_of(&file), turned), "{rotation}: {:?}", place_of(&file));
        // A quarter turn clockwise brings the left end to the top.
        assert_eq!(color_at(&file, 0, 150.0, 180.0), RED, "{rotation}");
        assert_eq!(color_at(&file, 0, 150.0, 270.0), BLUE, "{rotation}");
        assert_eq!(color_at(&file, 0, 110.0, 225.0), [255; 3], "{rotation}");

        let file = change(&file, cropped);
        assert!(is_near(place_of(&file), cropped), "{rotation}: {:?}", place_of(&file));
        assert_eq!(color_at(&file, 0, 160.0, 225.0), RED, "{rotation}");
        assert_eq!(color_at(&file, 0, 175.0, 225.0), BLUE, "{rotation}");
    }
}

#[test]
fn the_whole_picture_stays_in_the_file() {
    let crop = Rect { x: 0.0, y: 0.0, width: 0.25, height: 1.0 };
    let rect = Rect { x: 100.0, y: 200.0, width: 100.0, height: 50.0 };
    let file = add(&plain(&[""]), Placement { crop, ..Placement::upright(rect) }, picture(ImageFormat::Png));
    let whole = file.annotation_picture("picture").unwrap();
    assert_eq!((whole.width, whole.height), (40, 20));
    assert_eq!(whole.pixels[..4], [255, 0, 0, 255]);
    assert_eq!(whole.pixels[39 * 4..40 * 4], [0, 0, 255, 255]);
    assert!(file.annotation_picture("another").is_err());
}

#[test]
fn a_page_can_be_drawn_without_some_annotations() {
    let rect = Rect { x: 100.0, y: 200.0, width: 100.0, height: 50.0 };
    let file = add(&plain(&[""]), Placement::upright(rect), picture(ImageFormat::Png));
    let without = open(pdf::edit::without(&file, &["picture".into(), "unknown".into()]).unwrap());
    assert_eq!(color_at(&without, 0, 110.0, 225.0), [255; 3]);
    let flat = open(pdf::flatten::export(&file).unwrap());
    assert_eq!(color_at(&flat, 0, 110.0, 225.0), RED);
    assert!(flat.annotations().unwrap().is_empty());
}
