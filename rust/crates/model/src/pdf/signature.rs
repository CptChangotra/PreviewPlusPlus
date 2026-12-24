//! Signatures that are kept for the next time (Swift: SavedSignature.swift).

use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct SavedSignature {
    pub id: Uuid,
    pub name: String,
    /// In base64, with a transparent background.
    pub png: String,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct NewSignature {
    pub name: String,
    pub png: String,
}
