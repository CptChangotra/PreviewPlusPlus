//! Pictures and signatures on their way onto a page.

use super::Viewer;
use leptos::prelude::*;
use model::pdf::{AnnotationShape, Point, Rect};
use wasm_bindgen::{JsCast, closure::Closure};

/// How large a picture becomes when its place is clicked rather than drawn.
const SIZE: f64 = 180.0;

/// A picture that has been chosen but not placed.
#[derive(Clone, Debug, PartialEq)]
pub struct LoosePicture {
    /// In base64.
    pub png: String,
    /// Width divided by height. Pictures look wrong when stretched, so this never changes.
    pub aspect: f64,
}

impl LoosePicture {
    /// Fits into the area the user has drawn.
    pub fn placed_in(self, area: Rect) -> AnnotationShape {
        AnnotationShape::Picture { rect: area.inscribed(self.aspect), png: Some(self.png) }
    }

    pub fn placed_at(self, center: Point) -> AnnotationShape {
        self.placed_in(Rect { x: center.x - SIZE / 2.0, y: center.y - SIZE / 2.0, width: SIZE, height: SIZE })
    }
}

impl Viewer {
    /// Asks for a picture and holds it until the user shows where it goes.
    pub fn pick_picture(self) {
        choose_file(move |picture| {
            self.picture.set(Some(picture));
            self.app.tell("Now click or drag where the picture should go.");
        });
    }
}

fn choose_file(done: impl FnOnce(LoosePicture) + 'static) {
    let Ok(input) = document().create_element("input").map(JsCast::unchecked_into::<web_sys::HtmlInputElement>) else {
        return;
    };
    input.set_type("file");
    input.set_accept("image/*");
    let chosen = {
        let input = input.clone();
        Closure::once_into_js(move || {
            if let Some(file) = input.files().and_then(|files| files.get(0)) {
                read_as_png(&file, done);
            }
        })
    };
    let _ = input.add_event_listener_with_callback("change", chosen.unchecked_ref());
    input.click();
}

/// Decodes a picture in whatever format the browser knows.
fn read_as_png(file: &web_sys::File, done: impl FnOnce(LoosePicture) + 'static) {
    let Ok(address) = web_sys::Url::create_object_url_with_blob(file) else { return };
    let Ok(picture) = web_sys::HtmlImageElement::new() else { return };
    let loaded = {
        let (picture, address) = (picture.clone(), address.clone());
        Closure::once_into_js(move || {
            let _ = web_sys::Url::revoke_object_url(&address);
            if let Some(picture) = draw_to_png(&picture) {
                done(picture);
            }
        })
    };
    let _ = picture.add_event_listener_with_callback("load", loaded.unchecked_ref());
    picture.set_src(&address);
}

fn draw_to_png(picture: &web_sys::HtmlImageElement) -> Option<LoosePicture> {
    /// Sharp when printed over a full page, without making the PDF huge.
    const MAX_SIDE: f64 = 2000.0;
    let (width, height) = (f64::from(picture.natural_width()), f64::from(picture.natural_height()));
    let scale = (MAX_SIDE / width.max(height)).min(1.0);
    let canvas: web_sys::HtmlCanvasElement = document().create_element("canvas").ok()?.unchecked_into();
    canvas.set_width((width * scale) as u32);
    canvas.set_height((height * scale) as u32);
    let pen: web_sys::CanvasRenderingContext2d = canvas.get_context("2d").ok()??.unchecked_into();
    pen.draw_image_with_html_image_element_and_dw_and_dh(picture, 0.0, 0.0, width * scale, height * scale).ok()?;
    let png = canvas.to_data_url().ok()?.split_once(',')?.1.to_owned();
    Some(LoosePicture { png, aspect: width / height })
}
