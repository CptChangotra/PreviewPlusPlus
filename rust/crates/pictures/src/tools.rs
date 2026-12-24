//! Programs of the system that read HEIC. The first one that is there and knows the picture does it.

use crate::PictureError;
use std::{fs, io::ErrorKind, path::Path, process::Command};

/// The first part of a command, whether the picture is named by an address, what is between the
/// names of both pictures, and what comes last.
struct Tool {
    program: &'static str,
    before: &'static [&'static str],
    wants_address: bool,
    between: &'static [&'static str],
    after: &'static [&'static str],
    result: &'static str,
}

const TOOLS: [Tool; 4] = [
    tool("heif-dec", &["--quiet", "-q", "92"], &[]),
    tool("heif-convert", &["--quiet", "-q", "92"], &[]),
    // Every GNOME has this one. It makes pictures as large as they are, up to this size.
    Tool {
        program: "glycin-thumbnailer",
        before: &["--input"],
        wants_address: true,
        between: &["--output"],
        after: &["--size", "8192"],
        result: "picture.png",
    },
    tool("magick", &[], &["-auto-orient", "-quality", "92"]),
];

const fn tool(program: &'static str, before: &'static [&'static str], between: &'static [&'static str]) -> Tool {
    Tool { program, before, wants_address: false, between, after: &[], result: "picture.jpg" }
}

pub fn from_heic(picture: &[u8]) -> Result<Vec<u8>, PictureError> {
    let unreadable = |error: std::io::Error| PictureError::Unreadable(error.to_string());
    // Nobody else can look into it.
    let folder = tempfile::tempdir().map_err(unreadable)?;
    let source = folder.path().join("picture.heic");
    fs::write(&source, picture).map_err(unreadable)?;
    for tool in TOOLS {
        let target = folder.path().join(tool.result);
        let mut command = Command::new(tool.program);
        command.args(tool.before);
        if tool.wants_address {
            // The folder has a plain name, so nothing has to be escaped.
            command.arg(format!("file://{}", source.display()));
        } else {
            command.arg(&source);
        }
        match command.args(tool.between).arg(&target).args(tool.after).output() {
            Ok(output) if output.status.success() => {
                if let Some(picture) = first_picture(folder.path(), &target) {
                    return Ok(picture);
                }
            }
            Err(error) if error.kind() != ErrorKind::NotFound => return Err(unreadable(error)),
            // It is not installed, or it does not know this kind of picture.
            _ => {}
        }
    }
    Err(PictureError::NoDecoder)
}

/// If there are several pictures in the file, they are numbered.
fn first_picture(folder: &Path, target: &Path) -> Option<Vec<u8>> {
    ["picture-1.jpg", "picture-0.jpg"]
        .iter()
        .map(|name| folder.join(name))
        .chain([target.to_owned()])
        .find_map(|path| fs::read(path).ok().filter(|picture| !picture.is_empty()))
}
