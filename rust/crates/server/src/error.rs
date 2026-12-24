//! Failures, as the UI sees them.

use axum::{
    Json,
    http::StatusCode,
    response::{IntoResponse, Response},
};
use epub::EpubError;
use library::LibraryError;
use model::app::{ApiError, ErrorCode};
use ocr::OcrError;
use pdf::PdfError;
use pictures::PictureError;
use storage::StorageError;

pub type Result<T> = std::result::Result<T, AppError>;

#[derive(Debug)]
pub struct AppError(ApiError);

impl AppError {
    pub fn new(code: ErrorCode, message: impl Into<String>) -> Self {
        Self(ApiError { code, message: message.into() })
    }
}

impl From<AppError> for ApiError {
    fn from(AppError(error): AppError) -> Self {
        error
    }
}

impl From<ApiError> for AppError {
    fn from(error: ApiError) -> Self {
        Self(error)
    }
}

impl IntoResponse for AppError {
    fn into_response(self) -> Response {
        let status = match self.0.code {
            ErrorCode::NotSignedIn => StatusCode::UNAUTHORIZED,
            ErrorCode::Forbidden => StatusCode::FORBIDDEN,
            ErrorCode::NotFound => StatusCode::NOT_FOUND,
            ErrorCode::Conflict | ErrorCode::AlreadyExists => StatusCode::CONFLICT,
            ErrorCode::Invalid => StatusCode::BAD_REQUEST,
            ErrorCode::Unsupported => StatusCode::UNPROCESSABLE_ENTITY,
            ErrorCode::Internal => {
                tracing::error!("{}", self.0.message);
                StatusCode::INTERNAL_SERVER_ERROR
            }
        };
        (status, Json(self.0)).into_response()
    }
}

/// Gives each error type its code. The message is always the error's own.
macro_rules! codes {
    ($type:ty, $error:ident => $code:expr) => {
        impl From<$type> for AppError {
            fn from($error: $type) -> Self {
                Self::new($code, $error.to_string())
            }
        }
    };
}

codes!(StorageError, _error => ErrorCode::Internal);
codes!(tokio::task::JoinError, _error => ErrorCode::Internal);
codes!(LibraryError, error => match error {
    LibraryError::OutsideWorkspace | LibraryError::PermissionDenied => ErrorCode::Forbidden,
    LibraryError::NotFound => ErrorCode::NotFound,
    LibraryError::Conflict => ErrorCode::Conflict,
    LibraryError::AlreadyExists => ErrorCode::AlreadyExists,
    LibraryError::BadName(_) | LibraryError::IntoItself => ErrorCode::Invalid,
    LibraryError::NotText | LibraryError::NotRichText => ErrorCode::Unsupported,
    LibraryError::Trash(_) | LibraryError::Watch(_) | LibraryError::Io(_) => ErrorCode::Internal,
});
codes!(PdfError, error => match error {
    PdfError::Unreadable | PdfError::Locked | PdfError::Encrypted => ErrorCode::Unsupported,
    PdfError::NoSuchPage(_) | PdfError::NoSuchAnnotation => ErrorCode::NotFound,
    PdfError::LastPage | PdfError::BadPicture | PdfError::BadRedaction => ErrorCode::Invalid,
    PdfError::Structure(_) | PdfError::UnknownPicture | PdfError::NoSignature => ErrorCode::Unsupported,
    PdfError::Write(_) => ErrorCode::Internal,
});
codes!(EpubError, error => match error {
    EpubError::Unreadable => ErrorCode::Unsupported,
    EpubError::NoSuchFile(_) => ErrorCode::NotFound,
    EpubError::Io(_) => ErrorCode::Internal,
});
codes!(PictureError, error => match error {
    PictureError::NoDecoder | PictureError::Unreadable(_) => ErrorCode::Unsupported,
});
codes!(OcrError, error => match error {
    OcrError::NotInstalled => ErrorCode::Unsupported,
    OcrError::Failed(_) => ErrorCode::Internal,
});
