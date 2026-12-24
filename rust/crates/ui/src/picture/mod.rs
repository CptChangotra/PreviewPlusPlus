//! Looking at pictures (Swift: ImageViewerView.swift).
//!
//! `document` knows the zoom and how the picture is turned, `text` the words in it, `view` shows it.

mod document;
mod info;
mod text;
mod view;

pub use document::PictureDocument;
pub use view::PictureView;
