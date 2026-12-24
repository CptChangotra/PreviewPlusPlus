//! Runs the real program.

use model::{
    pdf::PageStyle,
    workspace::{Workspace, WorkspaceColor},
};
use std::process::{Command, Output};
use storage::Store;

fn run(folder: &std::path::Path, arguments: &[&str]) -> Output {
    let mut command = Command::new(env!("CARGO_BIN_EXE_ppp"));
    command
        .current_dir(folder)
        .args(arguments)
        .env("PREVIEWPLUSPLUS_DATA", folder.join("data"))
        .env_remove("PREVIEWPLUSPLUS_PASSWORD")
        .output()
        .unwrap()
}

fn json(output: &Output) -> serde_json::Value {
    assert!(output.status.success(), "{}", String::from_utf8_lossy(&output.stderr));
    serde_json::from_slice(&output.stdout).unwrap()
}

#[test]
fn creates_lists_and_reads_documents() {
    let folder = tempfile::tempdir().unwrap();
    let at = folder.path();
    std::fs::write(at.join("Untitled.pdf"), pdf::create::blank(PageStyle::Blank).unwrap()).unwrap();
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

/// None of this gets as far as starting the desktop app.
#[test]
fn says_why_something_cannot_be_opened() {
    let folder = tempfile::tempdir().unwrap();
    let at = folder.path();
    std::fs::write(at.join("a.md"), "").unwrap();
    let complaint = |arguments: &[&str]| {
        let output = run(at, arguments);
        assert_eq!(output.status.code(), Some(1), "{arguments:?}");
        String::from_utf8(output.stderr).unwrap()
    };
    assert_eq!(complaint(&["b.md"]), "Error: File not found: b.md\n");
    assert!(complaint(&["."]).contains("Use -w to open a directory as a workspace."));
    assert!(complaint(&["b", "-w"]).contains("Directory not found: b"));
    assert!(complaint(&["a.md", "--fast"]).contains("Unknown option '--fast'"));
    assert!(complaint(&["a.md", "-g", "-Nowhere"]).contains("No workspaces exist yet."));

    let workspace = Workspace::folder("My Notes", at.to_str().unwrap(), WorkspaceColor::Rose);
    let store = Store::open(&storage::database(&at.join("data"))).unwrap();
    store.save_workspace(&workspace).unwrap();
    assert!(complaint(&["a.md", "-g", "-Nowhere"]).contains("  - My Notes [Pink]  /"));
    let output = |arguments: &[&str]| String::from_utf8(run(at, arguments).stdout).unwrap();
    assert_eq!(output(&["--completion-candidates", "workspace-ids"]), format!("{}\tMy Notes\n", workspace.id));
    assert_eq!(output(&["--completion-candidates", "workspace-names"]), "-My Notes\n");
    assert_eq!(output(&["--completion-candidates", "group-ids"]), "");
    assert!(output(&["--zsh-completion"]).starts_with("#compdef ppp"));
    assert!(output(&["--help"]).contains("ppp <file>... -g -<workspace>"));
}
