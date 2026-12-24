//! What `ppp` is asked to open (Swift: CLICommand.swift).
//!
//! The options are those of the macOS app. `-g -<workspace>` is why a library cannot read them.

use std::{ffi::OsString, path::PathBuf};
use uuid::Uuid;

#[derive(Debug, PartialEq, Eq)]
pub enum Request {
    Help,
    Version,
    App,
    Files(Vec<PathBuf>),
    Group {
        files: Vec<PathBuf>,
        workspace: Option<String>,
        temporary: bool,
    },
    Folder {
        path: PathBuf,
        temporary: bool,
    },
    /// A saved workspace or group.
    Saved {
        id: Uuid,
        new_window: bool,
    },
    New {
        kind: NewKind,
        name: Option<String>,
    },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NewKind {
    Pdf,
    Markdown,
    RichText,
}

#[derive(Debug, PartialEq, Eq, thiserror::Error)]
pub enum Mistake {
    #[error("Expected at least one file path with -g.")]
    NoFiles,
    #[error("Cannot combine -w (workspace), -g (group), -n (new document), --workspace-id, or --group-id.")]
    SeveralModes,
    #[error("Expected document type after -n (use 'pdf', 'md', or 'rtf').")]
    NoKind,
    #[error("Unsupported document type '{0}' for -n. Use 'pdf', 'md', or 'rtf'.")]
    UnknownKind(String),
    #[error("Expected a UUID value after {0}.")]
    NoId(&'static str),
    #[error("Invalid UUID '{0}'.")]
    WrongId(String),
    #[error("Expected at most one directory path with -w.")]
    SeveralFolders,
    #[error("Unknown option '{0}'. Run 'ppp --help' for usage.")]
    UnknownOption(String),
}

/// Only one of them can be asked for at a time.
enum Mode {
    Group,
    Folder,
    New(NewKind),
    Saved(Uuid),
}

pub fn parse(arguments: impl IntoIterator<Item = OsString>) -> Result<Request, Mistake> {
    let mut arguments = arguments.into_iter();
    let mut modes = Vec::new();
    let mut paths = Vec::new();
    // Either a workspace for `-g`, or an option that does not exist. That is clear at the end.
    let mut other: Option<String> = None;
    let (mut temporary, mut new_window) = (false, false);
    while let Some(argument) = arguments.next() {
        let mut value = || arguments.next().map(|value| value.to_string_lossy().into_owned());
        match argument.to_str() {
            Some("-h" | "--help") => return Ok(Request::Help),
            Some("-V" | "--version") => return Ok(Request::Version),
            Some("-g" | "--group") => modes.push(Mode::Group),
            Some("-w" | "--workspace") => modes.push(Mode::Folder),
            Some("-t" | "--temp" | "--temporary") => temporary = true,
            Some("--new-window") => new_window = true,
            Some("--workspace-id") => modes.push(Mode::Saved(id(value().ok_or(Mistake::NoId("--workspace-id"))?)?)),
            Some("--group-id") => modes.push(Mode::Saved(id(value().ok_or(Mistake::NoId("--group-id"))?)?)),
            Some("-n" | "--new") => modes.push(Mode::New(kind(value().ok_or(Mistake::NoKind)?)?)),
            Some(option) if option.starts_with('-') && option != "-" => {
                if other.replace(option[1..].to_owned()).is_some() {
                    return Err(Mistake::UnknownOption(option.to_owned()));
                }
            }
            _ => paths.push(PathBuf::from(argument)),
        }
    }
    if modes.len() > 1 {
        return Err(Mistake::SeveralModes);
    }
    let mode = modes.pop();
    if let (Some(other), false) = (&other, matches!(mode, Some(Mode::Group))) {
        return Err(Mistake::UnknownOption(format!("-{other}")));
    }
    Ok(match mode {
        None if paths.is_empty() => Request::App,
        None => Request::Files(paths),
        Some(Mode::Group) if paths.is_empty() => return Err(Mistake::NoFiles),
        Some(Mode::Group) => Request::Group { files: paths, workspace: other, temporary },
        Some(Mode::Folder) if paths.len() > 1 => return Err(Mistake::SeveralFolders),
        Some(Mode::Folder) => Request::Folder { path: paths.pop().unwrap_or_else(|| ".".into()), temporary },
        Some(Mode::Saved(id)) => Request::Saved { id, new_window },
        Some(Mode::New(kind)) => {
            Request::New { kind, name: paths.first().map(|name| name.to_string_lossy().into_owned()) }
        }
    })
}

fn id(text: String) -> Result<Uuid, Mistake> {
    text.parse().map_err(|_| Mistake::WrongId(text))
}

fn kind(text: String) -> Result<NewKind, Mistake> {
    match text.to_lowercase().as_str() {
        "pdf" => Ok(NewKind::Pdf),
        "md" | "markdown" => Ok(NewKind::Markdown),
        "rtf" => Ok(NewKind::RichText),
        _ => Err(Mistake::UnknownKind(text)),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn read(line: &str) -> Result<Request, Mistake> {
        parse(line.split_whitespace().map(OsString::from))
    }

    fn paths(names: &[&str]) -> Vec<PathBuf> {
        names.iter().map(PathBuf::from).collect()
    }

    #[test]
    fn files_folders_and_groups() {
        assert_eq!(read(""), Ok(Request::App));
        assert_eq!(read("a.pdf b.md"), Ok(Request::Files(paths(&["a.pdf", "b.md"]))));
        assert_eq!(read("-w"), Ok(Request::Folder { path: ".".into(), temporary: false }));
        assert_eq!(read("notes -w -t"), Ok(Request::Folder { path: "notes".into(), temporary: true }));
        let group = |workspace: Option<&str>, temporary| Request::Group {
            files: paths(&["a.pdf", "b.md"]),
            workspace: workspace.map(str::to_owned),
            temporary,
        };
        assert_eq!(read("a.pdf b.md -g"), Ok(group(None, false)));
        assert_eq!(read("a.pdf b.md -g -t -Algebra"), Ok(group(Some("Algebra"), true)));
        assert_eq!(read("-Algebra a.pdf --group b.md"), Ok(group(Some("Algebra"), false)));
    }

    #[test]
    fn saved_places_and_new_documents() {
        let id = Uuid::new_v4();
        assert_eq!(read(&format!("--group-id {id}")), Ok(Request::Saved { id, new_window: false }));
        assert_eq!(read(&format!("--workspace-id {id} --new-window")), Ok(Request::Saved { id, new_window: true }));
        assert_eq!(read("-n rtf"), Ok(Request::New { kind: NewKind::RichText, name: None }));
        assert_eq!(read("-n PDF"), Ok(Request::New { kind: NewKind::Pdf, name: None }));
        assert_eq!(read("-n md Idea"), Ok(Request::New { kind: NewKind::Markdown, name: Some("Idea".into()) }));
    }

    #[test]
    fn mistakes_are_explained() {
        let cases = [
            ("-g", Mistake::NoFiles),
            ("a.pdf -g -w", Mistake::SeveralModes),
            ("-n", Mistake::NoKind),
            ("-n docx", Mistake::UnknownKind("docx".into())),
            ("--group-id", Mistake::NoId("--group-id")),
            ("--workspace-id 7", Mistake::WrongId("7".into())),
            ("a b -w", Mistake::SeveralFolders),
            ("a.pdf --fast", Mistake::UnknownOption("--fast".into())),
            ("a.pdf -g -One -Two", Mistake::UnknownOption("-Two".into())),
        ];
        for (line, mistake) in cases {
            assert_eq!(read(line), Err(mistake), "{line}");
        }
    }
}
