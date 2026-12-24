//! The vocabulary of the app: plain data types with no I/O.
//!
//! The server and the WebAssembly UI both depend on this crate, so a change to
//! the API is a compile error on whichever side has not caught up.

pub mod app;
pub mod ask;
pub mod book;
pub mod citation;
pub mod document;
pub mod event;
pub mod file;
pub mod floating;
pub mod font;
pub mod link;
pub mod markdown;
pub mod name;
pub mod pdf;
pub mod print;
pub mod quick_open;
pub mod recent;
pub mod search;
pub mod session;
pub mod settings;
pub mod terminal;
pub mod update;
pub mod window;
pub mod workspace;
