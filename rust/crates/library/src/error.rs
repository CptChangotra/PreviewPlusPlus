use std::io;

pub type Result<T> = std::result::Result<T, LibraryError>;

#[derive(Debug, thiserror::Error)]
pub enum LibraryError {
    #[error("That path is outside the workspace.")]
    OutsideWorkspace,
    #[error("The file or folder does not exist.")]
    NotFound,
    #[error("Something with that name already exists.")]
    AlreadyExists,
    #[error("The file was changed by another program.")]
    Conflict,
    #[error("“{0}” cannot be used as a name.")]
    BadName(String),
    #[error("A folder cannot be moved into itself.")]
    IntoItself,
    #[error("The file is not text.")]
    NotText,
    #[error("The file is damaged, or it is not rich text.")]
    NotRichText,
    #[error("It could not be moved to the trash: {0}")]
    Trash(#[from] trash::Error),
    #[error("Permission denied. Check who owns the folder.")]
    PermissionDenied,
    #[error("The folder cannot be watched for changes: {0}")]
    Watch(#[from] notify::Error),
    #[error("{0}")]
    Io(io::Error),
}

impl From<io::Error> for LibraryError {
    fn from(error: io::Error) -> Self {
        match error.kind() {
            io::ErrorKind::NotFound => Self::NotFound,
            io::ErrorKind::AlreadyExists => Self::AlreadyExists,
            io::ErrorKind::PermissionDenied | io::ErrorKind::ReadOnlyFilesystem => Self::PermissionDenied,
            _ => Self::Io(error),
        }
    }
}
