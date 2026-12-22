//! Turns `crates/ui` into the files a browser loads.
//!
//! `wasm-bindgen` is used as a library, pinned to the version the UI links against.
//! That avoids its classic trap, a separately installed tool of a different version.

use anyhow::{Context, ensure};
use std::{
    fs,
    path::{Path, PathBuf},
    process::Command,
};
use wasm_bindgen_cli_support::Bindgen;

const TARGET: &str = "wasm32-unknown-unknown";

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Mode {
    Debug,
    Release,
}

pub fn build(mode: Mode) -> anyhow::Result<()> {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).parent().context("xtask sits inside the workspace")?;
    let ui = root.join("crates/ui");
    let wasm = compile(root, mode)?;

    // The folder is filled from scratch, so that nothing outdated is left in it.
    let dist = ui.join("dist");
    if dist.exists() {
        fs::remove_dir_all(&dist)?;
    }
    fs::create_dir_all(&dist)?;
    Bindgen::new().input_path(wasm).web(true)?.typescript(false).debug(mode == Mode::Debug).generate(&dist)?;
    fs::write(dist.join("app.css"), styles(&ui.join("styles"))?)?;
    copy_folder(&ui.join("public"), &dist)?;
    copy_folder(&ui.join("vendor"), &dist.join("vendor"))?;

    let size = fs::metadata(dist.join("ui_bg.wasm"))?.len() / 1024;
    println!("The UI is ready in {} ({size} KiB of WebAssembly).", dist.display());
    Ok(())
}

fn compile(root: &Path, mode: Mode) -> anyhow::Result<PathBuf> {
    let profile = match mode {
        Mode::Debug => "wasm-dev",
        Mode::Release => "wasm-release",
    };
    let cargo = std::env::var_os("CARGO").unwrap_or_else(|| "cargo".into());
    let status = Command::new(cargo)
        .current_dir(root)
        .args(["build", "--package", "ui", "--target", TARGET, "--profile", profile])
        .status()?;
    ensure!(status.success(), "The UI does not compile. If the target is missing: rustup target add {TARGET}");
    let target = std::env::var_os("CARGO_TARGET_DIR").map_or_else(|| root.join("target"), PathBuf::from);
    Ok(target.join(TARGET).join(profile).join("ui.wasm"))
}

/// One style sheet from many. Their numbered names decide the order.
fn styles(folder: &Path) -> anyhow::Result<String> {
    let mut files: Vec<PathBuf> =
        fs::read_dir(folder)?.map(|entry| Ok(entry?.path())).collect::<anyhow::Result<_>>()?;
    files.sort();
    let sheets: Vec<String> = files.iter().map(fs::read_to_string).collect::<Result<_, _>>()?;
    Ok(sheets.join("\n"))
}

fn copy_folder(from: &Path, to: &Path) -> anyhow::Result<()> {
    fs::create_dir_all(to)?;
    for entry in fs::read_dir(from)? {
        let entry = entry?;
        let target = to.join(entry.file_name());
        if entry.file_type()?.is_dir() {
            copy_folder(&entry.path(), &target)?;
        } else {
            fs::copy(entry.path(), target)?;
        }
    }
    Ok(())
}
