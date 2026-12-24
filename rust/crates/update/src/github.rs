//! The only part that talks to the internet.

use crate::{REPOSITORY, Result, UpdateError, Version};
use std::{io::Read, sync::Arc, time::Duration};
use ureq::{
    Agent,
    tls::{RootCerts, TlsConfig, TlsProvider},
};

/// Where new versions come from. Tests have their own.
pub trait Source: Send + Sync {
    /// GitHub's list of releases, as JSON.
    fn releases(&self) -> Result<String>;
    /// Starts to fetch a file, without the bytes before `from` if that is possible.
    fn open(&self, url: &str, from: u64) -> Result<Incoming>;
}

/// A file on its way.
pub struct Incoming {
    /// The place of the first byte in the file.
    pub from: u64,
    pub body: Box<dyn Read>,
}

pub struct GitHub;

/// Without a connection, a download does not end but goes silent. This is how long that may last.
const SILENCE: Duration = Duration::from_secs(15);

/// More than a hundred releases with long texts would need.
const MAX_LIST_BYTES: u64 = 8 << 20;

impl Source for GitHub {
    fn releases(&self) -> Result<String> {
        let address = format!("https://api.github.com/repos/{REPOSITORY}/releases?per_page=100");
        let request = agent(Some(Duration::from_secs(20))).get(address).header("Accept", "application/vnd.github+json");
        let mut answer = request.call().map_err(explain)?;
        answer.body_mut().with_config().limit(MAX_LIST_BYTES).read_to_string().map_err(explain)
    }

    fn open(&self, url: &str, from: u64) -> Result<Incoming> {
        let mut request = agent(None).get(url);
        if from > 0 {
            request = request.header("Range", format!("bytes={from}-"));
        }
        let answer = request.call().map_err(explain)?;
        // Who does not know about parts of files sends all of it.
        let from = if answer.status().as_u16() == 206 { from } else { 0 };
        // The download counts the bytes itself.
        let body = Box::new(answer.into_body().into_with_config().limit(u64::MAX).reader());
        Ok(Incoming { from, body })
    }
}

/// `patience` is for the whole request. A download may take as long as it needs.
fn agent(patience: Option<Duration>) -> Agent {
    // The certificates the system trusts, and through its proxy, so that it works wherever a browser does.
    #[allow(deprecated)] // ureq promises no stable way to choose the cryptography yet.
    let tls = TlsConfig::builder()
        .provider(TlsProvider::Rustls)
        .root_certs(RootCerts::PlatformVerifier)
        .unversioned_rustls_crypto_provider(Arc::new(rustls::crypto::ring::default_provider()))
        .build();
    Agent::config_builder()
        .tls_config(tls)
        .https_only(true)
        .user_agent(format!("PreviewPlusPlus/{}", Version::running()))
        .timeout_global(patience)
        .timeout_connect(Some(Duration::from_secs(20)))
        .timeout_recv_response(Some(Duration::from_secs(30)))
        .timeout_per_read(Some(SILENCE))
        .build()
        .into()
}

fn explain(error: ureq::Error) -> UpdateError {
    tracing::debug!("GitHub: {error}");
    match error {
        ureq::Error::StatusCode(403 | 429) => UpdateError::TooOften,
        ureq::Error::StatusCode(_) => UpdateError::Unreadable,
        _ => UpdateError::Unreachable,
    }
}
