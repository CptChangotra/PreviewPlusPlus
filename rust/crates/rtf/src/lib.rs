//! Rich text files.
//!
//! A document is its plain text and, next to it, how long stretches of it look. That way everything that
//! works with plain text, such as searching and Vim's commands, works here as well.
//!
//! * `style` is what letters and paragraphs can look like.
//! * `runs` keeps the looks of a text together while it changes.
//! * `head` is what a file says before its first letter.
//! * `read` and `write` go from the source to a document and back.
//!
//! No I/O: the UI runs this as WebAssembly.
//!
//! Swift: RTFDocument.swift, where AppKit does all of this

mod head;
mod read;
mod runs;
mod style;
mod write;

pub use head::{Font, Head};
pub use read::{NotRichText, read};
pub use runs::Runs;
pub use style::{Align, Color, LineHeight, Paragraph, Shift, Style};
pub use write::write;

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Document {
    pub head: Head,
    pub text: String,
    pub runs: Runs,
    /// Why it must not be saved.
    pub lock: Option<Lock>,
}

/// Saving would lose something that is in the file.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Lock {
    /// It has pictures, or parts that belong to other programs.
    Objects,
    /// It has tables or footnotes.
    Layout,
    /// Its author wants it so.
    ReadOnly,
}

impl Lock {
    pub const fn reason(self) -> &'static str {
        match self {
            Self::Objects => "Read-only. Embedded pictures or objects may be missing from this view.",
            Self::Layout => "Read-only. Tables or footnotes may look different in this view.",
            Self::ReadOnly => "This rich text document is marked read-only.",
        }
    }
}

/// A file with nothing in it.
pub fn empty() -> String {
    write(&Head::default(), "", &Runs::default())
}

/// Bytes that are no ASCII are written out, so that the file can be handled as text.
/// What letters they are depends on the font, which only reading it tells.
pub fn to_source(bytes: &[u8]) -> String {
    let mut source = String::with_capacity(bytes.len());
    for byte in bytes {
        if byte.is_ascii() {
            source.push(char::from(*byte));
        } else {
            source.push_str(&format!("\\'{byte:02x}"));
        }
    }
    source
}
