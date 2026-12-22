//! What the browser offers, in a form that is pleasant to use from Rust.

mod crash;
mod dom;
mod observe;
mod timing;

pub use crash::report_crashes;
pub use dom::*;
pub use observe::*;
pub use timing::*;
