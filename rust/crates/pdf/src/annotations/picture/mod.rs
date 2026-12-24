//! Pictures and signatures on a page (Swift: ImageObjectController.swift).

mod decode;
mod embed;
mod metadata;
mod source;

pub use decode::decode;
pub use embed::embed;
pub use metadata::{is_ours, placement, set_placement};
pub use source::{image_of, render};
