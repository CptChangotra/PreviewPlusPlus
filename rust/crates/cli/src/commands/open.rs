//! Hands documents to the desktop app, which is a program of its own so that
//! servers and scripts do not need a browser engine installed.

use anyhow::{Context, bail};
use std::{
    path::PathBuf,
    process::{Command, Stdio},
};

const DESKTOP: &str = "previewplusplus";

pub fn run(paths: &[PathBuf]) -> anyhow::Result<()> {
    let paths: Vec<PathBuf> = paths
        .iter()
        .map(|path| path.canonicalize().with_context(|| format!("“{}” does not exist", path.display())))
        .collect::<Result<_, _>>()?;
    // Prefer the one installed next to this program over whatever is first in PATH.
    let beside = std::env::current_exe()?.with_file_name(format!("{DESKTOP}{}", std::env::consts::EXE_SUFFIX));
    let program = if beside.exists() { beside } else { DESKTOP.into() };
    let started =
        Command::new(program).args(paths).stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).spawn();
    if started.is_err() {
        bail!("The desktop app is not installed. `ppp serve` runs the app in a browser instead.");
    }
    Ok(())
}
