//! Asks the real GitHub, so it does not run with the other tests:
//!
//! ```text
//! cargo test -p update --test live -- --ignored
//! ```

use std::ops::ControlFlow;
use update::{Download, GitHub, Source, UpdateError, read_releases};

#[test]
#[ignore = "needs the internet"]
fn the_releases_are_there_and_a_file_arrives_whole() {
    let releases = read_releases(&GitHub.releases().unwrap()).unwrap();
    let newest = releases.iter().max_by_key(|release| release.version).expect("there is a release for Fedora");
    let is_package = |name: &str| name.starts_with("previewplusplus-") && name.ends_with(".rpm");
    assert!(newest.files.iter().any(|file| is_package(&file.name)), "{newest:?}");
    assert!(newest.files.iter().all(|file| file.sha256.is_some()), "GitHub gives checksums");

    let temp = tempfile::tempdir().unwrap();
    let folder = temp.path().join("update");
    let mut file = newest.files.iter().min_by_key(|file| file.size).unwrap().clone();
    let package = Download::prepare(&file, &folder).unwrap().run(&GitHub, |_| ControlFlow::Continue(())).unwrap();
    assert_eq!(std::fs::metadata(package.path()).unwrap().len(), file.size);

    file.sha256 = Some("0".repeat(64));
    let refused = Download::prepare(&file, &folder).unwrap().run(&GitHub, |_| ControlFlow::Continue(()));
    assert!(matches!(refused, Err(UpdateError::WrongFile)));
}
