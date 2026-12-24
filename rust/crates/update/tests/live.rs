//! Asks the real GitHub, so it does not run with the other tests:
//!
//! ```text
//! cargo test -p update --test live -- --ignored
//! ```

use std::{io::Read, ops::ControlFlow};
use update::{Download, File, GitHub, Source, UpdateError, read_releases};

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
    let fetch = |file: &File| {
        let mut download = Download::prepare(file, &folder).unwrap();
        download.run(&GitHub, |_| ControlFlow::Continue(()))?;
        download.finish()
    };
    let package = fetch(&file).unwrap();
    let whole = std::fs::read(package.path()).unwrap();
    assert_eq!(whole.len() as u64, file.size);

    let mut rest = Vec::new();
    let mut incoming = GitHub.open(&file.url, 5).unwrap();
    incoming.body.read_to_end(&mut rest).unwrap();
    assert_eq!((incoming.from, rest.as_slice()), (5, &whole[5..]), "a paused download can go on");

    file.sha256 = Some("0".repeat(64));
    assert!(matches!(fetch(&file), Err(UpdateError::WrongFile)));
}
