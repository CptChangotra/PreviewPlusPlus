//! Prints PDFs and pictures, whose pages are pictures already.

use super::{dom::make, printer};
use crate::{pdf::Viewer, picture::PictureDocument};
use futures_util::future::join_all;
use leptos::{prelude::*, task::spawn_local};
use model::file::file_stem;
use wasm_bindgen::JsCast;
use wasm_bindgen_futures::JsFuture;
use web_sys::{Element, HtmlImageElement};

/// 216 dots per inch.
const SHARPNESS: f64 = 3.0;

pub fn print_pdf(viewer: Viewer) {
    let document = viewer.document;
    let Some(info) = document.info.get_untracked() else { return };
    let path = document.path.get_untracked();
    let sources =
        (0..info.pages.len()).map(|page| document.project.page_url(&path, page, SHARPNESS, false, &info.version, &[]));
    viewer.app.tell("Preparing the pages for the printer…");
    print_pictures(sources.collect(), path);
}

pub fn print_picture(picture: PictureDocument) {
    let path = picture.path.get_untracked();
    print_pictures(vec![picture.project.file_url(&path)], path);
}

fn print_pictures(sources: Vec<String>, path: String) {
    let pictures: Vec<HtmlImageElement> = sources
        .iter()
        .map(|source| {
            let picture: HtmlImageElement = make("img", "").unchecked_into();
            picture.set_src(source);
            picture
        })
        .collect();
    spawn_local(async move {
        // Waits until every picture can be drawn.
        join_all(pictures.iter().map(|picture| JsFuture::from(picture.decode()))).await;
        let pages: Vec<Element> = pictures.into_iter().map(Into::into).collect();
        printer::print(&pages, None, file_stem(&path));
    });
}
