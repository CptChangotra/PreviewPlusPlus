//! What the browser offers, in a form that is pleasant to use from Rust.

mod clipboard;
mod crash;
mod dom;
mod floating;
mod fonts;
mod frame;
mod observe;
mod pictures;
mod sound;
mod timing;
mod window;

pub use clipboard::*;
pub use crash::report_crashes;
pub use dom::*;
pub use floating::*;
pub use fonts::*;
pub use frame::*;
pub use observe::*;
pub use pictures::*;
pub use sound::beep;
pub use timing::*;
pub use window::*;
