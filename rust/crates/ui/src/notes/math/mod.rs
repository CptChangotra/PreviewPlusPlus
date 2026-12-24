//! Writing formulas without knowing LaTeX.
//!
//! What to write and what is wrong comes from the `latex` crate. This is what one sees of it:
//!
//! * `library` is the panel with all symbols, `size` asks how large a table should be.
//! * `keys` takes the cursor from one empty box to the next.
//! * `state` decides what is marked in the text, `problems` says what the marks mean.
//! * `equation` shows the finished formula below its source.
//! * `picture` draws small formulas on buttons and in lists.

mod equation;
mod keys;
mod library;
mod picture;
mod problems;
mod size;
mod state;

pub use equation::EquationPopup;
pub use library::Library;
pub use picture::draw_pictures;
pub use problems::ProblemBar;
pub use size::{SizePicker, Sizing};
pub use state::Math;
