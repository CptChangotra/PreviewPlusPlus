use model::document::FileVersion;
use sha2::{Digest, Sha256};

pub fn version_of(bytes: &[u8]) -> FileVersion {
    // Half the digest is far more than enough to tell versions of one file apart.
    FileVersion(Sha256::digest(bytes)[..16].iter().map(|byte| format!("{byte:02x}")).collect())
}
