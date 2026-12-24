//! Reading pictures in whatever format the browser knows.

use leptos::prelude::*;
use wasm_bindgen::JsCast;
use wasm_bindgen_futures::JsFuture;

/// Sharp when printed over a full page, without making the PDF huge.
const MOST: f64 = 2000.0;

pub fn png_address(base64: &str) -> String {
    format!("data:image/png;base64,{base64}")
}

pub fn base64(bytes: &[u8]) -> String {
    // The browser's own function wants text with one letter per byte.
    let letters: String = bytes.iter().map(|byte| char::from(*byte)).collect();
    window().btoa(&letters).unwrap_or_default()
}

/// The width and height of a picture, once it has been loaded.
pub async fn picture_size(address: &str) -> Option<(f64, f64)> {
    let picture = load(address).await?;
    Some((f64::from(picture.natural_width()), f64::from(picture.natural_height())))
}

/// A picture as a PNG in base64, and how large it was.
pub async fn read_as_png(file: &web_sys::Blob) -> Option<(String, (f64, f64))> {
    let address = web_sys::Url::create_object_url_with_blob(file).ok()?;
    let picture = load(&address).await;
    let _ = web_sys::Url::revoke_object_url(&address);
    let picture = picture?;
    let (width, height) = (f64::from(picture.natural_width()), f64::from(picture.natural_height()));
    // Drawings without a size of their own have none.
    let (width, height) = if width * height > 0.0 { (width, height) } else { (300.0, 300.0) };
    let scale = (MOST / width.max(height)).min(1.0);
    let canvas: web_sys::HtmlCanvasElement = document().create_element("canvas").ok()?.unchecked_into();
    canvas.set_width((width * scale) as u32);
    canvas.set_height((height * scale) as u32);
    let pen: web_sys::CanvasRenderingContext2d = canvas.get_context("2d").ok()??.unchecked_into();
    pen.draw_image_with_html_image_element_and_dw_and_dh(&picture, 0.0, 0.0, width * scale, height * scale).ok()?;
    let png = canvas.to_data_url().ok()?.split_once(',')?.1.to_owned();
    Some((png, (width, height)))
}

async fn load(address: &str) -> Option<web_sys::HtmlImageElement> {
    let picture = web_sys::HtmlImageElement::new().ok()?;
    picture.set_src(address);
    JsFuture::from(picture.decode()).await.ok()?;
    Some(picture)
}
