pub type Result<T> = std::result::Result<T, PdfError>;

#[derive(Debug, thiserror::Error)]
pub enum PdfError {
    #[error("This file is not a readable PDF.")]
    Unreadable,
    #[error("This PDF is protected with a password.")]
    Locked,
    #[error("This PDF is encrypted. Saving it would remove its encryption.")]
    Encrypted,
    #[error("The PDF has no page {}.", .0 + 1)]
    NoSuchPage(usize),
    #[error("A PDF needs at least one page.")]
    LastPage,
    #[error("That annotation no longer exists.")]
    NoSuchAnnotation,
    #[error("The picture could not be read.")]
    BadPicture,
    #[error("That file is not an image Preview++ can read.")]
    UnknownPicture,
    #[error("No signature was found in that image.")]
    NoSignature,
    #[error("A marked area is not on a visible part of the page.")]
    BadRedaction,
    #[error("The PDF could not be changed: {0}")]
    Structure(#[from] lopdf::Error),
    #[error("The PDF could not be written: {0}")]
    Write(#[from] std::io::Error),
}
