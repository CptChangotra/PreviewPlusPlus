//! What a window needs that has no frame of its own.
//!
//! * `buttons` close it and make it small or large, `handle` moves it by its upper edge.
//! * `full_screen` is the bar that comes down from the top while there is nothing but the document.

mod buttons;
mod full_screen;
mod handle;

pub use buttons::WindowButtons;
pub use full_screen::FullScreenBar;
pub use handle::use_handle;
