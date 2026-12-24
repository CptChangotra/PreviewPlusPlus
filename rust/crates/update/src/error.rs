use std::io;

pub type Result<T> = std::result::Result<T, UpdateError>;

/// The messages are shown to the user as they are.
#[derive(Debug, thiserror::Error)]
pub enum UpdateError {
    #[error("GitHub cannot be reached. Is there an internet connection?")]
    Unreachable,
    #[error("GitHub asks to wait a while before asking again.")]
    TooOften,
    #[error("GitHub's answer could not be understood.")]
    Unreadable,
    #[error("The download broke off.")]
    BrokeOff,
    #[error("The download was stopped.")]
    Stopped,
    #[error("The download is not the file that GitHub has, so it was thrown away.")]
    WrongFile,
    #[error("GitHub gives no checksum for the package, so nobody can tell whether it arrives unchanged.")]
    NoChecksum,
    #[error("The password was not given.")]
    NoPassword,
    #[error("The system did not install it: {0}")]
    Refused(String),
    #[error("The system says it is done, but the old version is still there.")]
    StillOld,
    #[error("The package could not be stored: {0}")]
    Io(#[from] io::Error),
}
