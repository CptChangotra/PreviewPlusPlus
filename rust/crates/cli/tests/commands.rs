//! Runs the real program.

use std::process::{Command, Output};

fn run(folder: &std::path::Path, arguments: &[&str]) -> Output {
    let mut command = Command::new(env!("CARGO_BIN_EXE_ppp"));
    command.current_dir(folder).args(arguments).env_remove("PREVIEWPLUSPLUS_PASSWORD").output().unwrap()
}

fn json(output: &Output) -> serde_json::Value {
    assert!(output.status.success(), "{}", String::from_utf8_lossy(&output.stderr));
    serde_json::from_slice(&output.stdout).unwrap()
}

#[test]
fn creates_lists_and_reads_documents() {
    let folder = tempfile::tempdir().unwrap();
    let at = folder.path();
    assert!(run(at, &["new", "md", "Idea"]).status.success());
    assert!(run(at, &["new", "pdf"]).status.success());
    std::fs::write(at.join("Idea.md"), "# Größe").unwrap();

    let kinds: Vec<_> = json(&run(at, &["list"])).as_array().unwrap().iter().map(|file| file["kind"].clone()).collect();
    assert_eq!(kinds, ["markdown", "pdf"]);
    assert_eq!(json(&run(at, &["read", "Idea.md"]))["text"], "# Größe");
    assert_eq!(json(&run(at, &["annotations", "Untitled.pdf"])), serde_json::json!([]));
}

#[test]
fn failures_have_the_documented_exit_codes() {
    let folder = tempfile::tempdir().unwrap();
    let at = folder.path();
    std::fs::write(at.join("a.md"), "").unwrap();
    std::fs::write(at.join("b.pdf"), "not a pdf").unwrap();
    let code = |arguments: &[&str]| run(at, arguments).status.code();
    assert_eq!(code(&["read", "missing.md"]), Some(66));
    assert_eq!(code(&["annotations", "a.md"]), Some(65));
    assert_eq!(code(&["read", "b.pdf"]), Some(65));
}

#[test]
fn refuses_to_expose_documents_without_a_password() {
    let folder = tempfile::tempdir().unwrap();
    let data = folder.path().join("data");
    let data = data.to_str().unwrap();
    let output =
        run(folder.path(), &["serve", "--documents", ".", "--data", data, "--address", "0.0.0.0", "--port", "0"]);
    assert!(!output.status.success());
    assert!(String::from_utf8_lossy(&output.stderr).contains("PREVIEWPLUSPLUS_PASSWORD"));
}
