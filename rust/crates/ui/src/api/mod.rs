//! A typed client for the server's HTTP interface.

mod app;
mod documents;
mod files;
mod pdfs;
mod request;
mod updates;

pub use app::*;
pub use request::{Result, encode};
pub use updates::*;

use uuid::Uuid;

/// The routes of one workspace. Its methods are spread over the files of this module.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Project(pub Uuid);

impl Project {
    fn at(self, rest: &str) -> String {
        format!("/api/workspaces/{}/{rest}", self.0)
    }

    /// The address of a route that takes a document.
    fn about(self, route: &str, path: &str) -> String {
        self.at(&format!("{route}?path={}", encode(path)))
    }
}
