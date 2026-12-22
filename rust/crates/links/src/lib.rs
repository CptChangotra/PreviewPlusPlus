//! Which document links to which.
//!
//! An [`Index`] is kept per workspace and refreshed when files change. It answers where
//! a link leads, who links here, where a `#tag` is used, and what the graph looks like.

mod graph;
mod index;
mod resolve;

pub use index::Index;
