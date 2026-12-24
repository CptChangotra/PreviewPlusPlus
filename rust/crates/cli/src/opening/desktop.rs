use anyhow::bail;
use model::window::Wish;
use std::process::{Command, Stdio};

const DESKTOP: &str = "previewplusplus";

/// Starts the desktop app, which hands the wish on if it is running already.
pub fn pass_on(wish: &Wish) -> anyhow::Result<()> {
    // Prefer the one installed next to this program over whatever is first in PATH.
    let beside = std::env::current_exe()?.with_file_name(format!("{DESKTOP}{}", std::env::consts::EXE_SUFFIX));
    let program = if beside.exists() { beside } else { DESKTOP.into() };
    let mut command = Command::new(program);
    command.arg("--wish").arg(serde_json::to_string(wish)?);
    if command.stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).spawn().is_err() {
        bail!("The desktop app is not installed. `ppp serve` runs the app in a browser instead.");
    }
    Ok(())
}
