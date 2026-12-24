//! Exit codes, following `sysexits.h` like the original `ppp`.

use anyhow::Error;
use epub::EpubError;
use library::LibraryError;
use pdf::PdfError;
use std::process::ExitCode;

const BAD_DATA: u8 = 65;
const NO_INPUT: u8 = 66;
const IO_ERROR: u8 = 74;

/// A file the app has no reader for.
#[derive(Debug)]
pub struct Unsupported(pub &'static str);

impl std::fmt::Display for Unsupported {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(self.0)
    }
}

impl std::error::Error for Unsupported {}

pub fn exit_code(error: &Error) -> ExitCode {
    let code = if error.is::<Unsupported>() || error.is::<PdfError>() || error.is::<EpubError>() {
        BAD_DATA
    } else {
        match error.downcast_ref::<LibraryError>() {
            Some(LibraryError::NotFound) => NO_INPUT,
            Some(LibraryError::NotText | LibraryError::NotRichText) => BAD_DATA,
            Some(_) => IO_ERROR,
            None => 1,
        }
    };
    ExitCode::from(code)
}
