//! What GitHub says about the releases.

use crate::{REPOSITORY, Result, UpdateError, Version};
use serde::Deserialize;

/// The versions for Fedora have their own tags, because the macOS app uses `v1.2.3` already.
const TAG: &str = "fedora-v";

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Release {
    pub version: Version,
    pub files: Vec<File>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct File {
    pub name: String,
    pub url: String,
    /// In bytes.
    pub size: u64,
    /// In hexadecimal. GitHub works it out itself when a file is uploaded.
    pub sha256: Option<String>,
}

impl Release {
    /// Its page, with what is new in it and its files.
    pub fn page(&self) -> String {
        format!("https://github.com/{REPOSITORY}/releases/tag/{TAG}{}", self.version)
    }
}

#[derive(Deserialize)]
struct Listed {
    tag_name: String,
    draft: bool,
    assets: Vec<Asset>,
}

#[derive(Deserialize)]
struct Asset {
    name: String,
    browser_download_url: String,
    size: u64,
    digest: Option<String>,
}

/// Reads GitHub's list. Pre-releases count, drafts and the macOS app's releases do not.
pub fn read_releases(json: &str) -> Result<Vec<Release>> {
    let listed: Vec<Listed> = serde_json::from_str(json).map_err(|_| UpdateError::Unreadable)?;
    let releases = listed.into_iter().filter(|listed| !listed.draft).filter_map(|listed| {
        let version = listed.tag_name.strip_prefix(TAG)?.parse().ok()?;
        Some(Release { version, files: listed.assets.into_iter().filter_map(File::read).collect() })
    });
    Ok(releases.collect())
}

impl File {
    fn read(asset: Asset) -> Option<Self> {
        // The name becomes a file on this computer, and the address leads to something that root installs.
        let is_ours = asset.browser_download_url.starts_with(&format!("https://github.com/{REPOSITORY}/"));
        let is_plain = !asset.name.contains(['/', '\\']) && !asset.name.starts_with('.');
        let sha256 = asset.digest.as_deref().and_then(|digest| digest.strip_prefix("sha256:"));
        (is_ours && is_plain).then(|| Self {
            sha256: sha256.map(str::to_ascii_lowercase),
            name: asset.name,
            url: asset.browser_download_url,
            size: asset.size,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn listed(tag: &str, draft: bool, prerelease: bool) -> serde_json::Value {
        json!({ "tag_name": tag, "draft": draft, "prerelease": prerelease, "assets": [] })
    }

    #[test]
    fn a_release_is_read_with_its_files() {
        let address = format!("https://github.com/{REPOSITORY}/releases/download/fedora-v0.3.0/a.rpm");
        let json = json!([{
            "tag_name": "fedora-v0.3.0", "draft": false, "prerelease": false, "body": "ignored",
            "assets": [
                { "name": "a.rpm", "size": 7, "browser_download_url": address, "digest": "sha256:ABCDEF" },
                { "name": "b.rpm", "size": 8, "browser_download_url": address, "digest": null },
            ],
        }]);
        let releases = read_releases(&json.to_string()).unwrap();
        assert_eq!(releases[0].version, Version(0, 3, 0));
        assert_eq!(releases[0].page(), format!("https://github.com/{REPOSITORY}/releases/tag/fedora-v0.3.0"));
        let file = File { name: "a.rpm".into(), url: address, size: 7, sha256: Some("abcdef".into()) };
        assert_eq!(releases[0].files[0], file);
        assert_eq!(releases[0].files[1].sha256, None);
    }

    #[test]
    fn pre_releases_count_but_drafts_and_other_tags_do_not() {
        let all = json!([
            listed("fedora-v0.5.0", true, false),
            listed("fedora-v0.4.0", false, true),
            listed("fedora-v0.3.0", false, false),
            listed("v9.0.0", false, false),
            listed("fedora-vnext", false, false),
        ]);
        let versions: Vec<_> =
            read_releases(&all.to_string()).unwrap().into_iter().map(|release| release.version).collect();
        assert_eq!(versions, [Version(0, 4, 0), Version(0, 3, 0)]);
    }

    #[test]
    fn files_from_elsewhere_or_with_strange_names_are_left_out() {
        let ours = format!("https://github.com/{REPOSITORY}/releases/download/x");
        let files = [
            ("a.rpm", "https://example.com/a.rpm"),
            ("a.rpm", "http://github.com/a.rpm"),
            ("../a.rpm", &ours),
            (".a", &ours),
        ];
        let assets: Vec<_> = files
            .iter()
            .map(|(name, url)| json!({ "name": name, "size": 1, "browser_download_url": url, "digest": null }))
            .collect();
        let json = json!([{ "tag_name": "fedora-v0.3.0", "draft": false, "assets": assets }]);
        assert_eq!(read_releases(&json.to_string()).unwrap()[0].files, []);
    }

    #[test]
    fn something_else_is_an_error() {
        for text in ["", "<html>", r#"{"message":"Not Found"}"#] {
            assert!(matches!(read_releases(text), Err(UpdateError::Unreadable)), "{text}");
        }
    }
}
