//! The vocabulary of the app: plain data types with no I/O.
//!
//! The server and the WebAssembly UI both depend on this crate, so a change to
//! the API is a compile error on whichever side has not caught up.

pub mod app;
pub mod document;
pub mod epub;
pub mod event;
pub mod file;
pub mod link;
pub mod markdown;
pub mod pdf;
pub mod search;
pub mod session;
pub mod settings;
pub mod update;
pub mod workspace;
