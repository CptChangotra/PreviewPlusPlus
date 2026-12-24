//! `ppp glance`, which the preview of a file manager runs.

use std::{
    io::{self, Write},
    path::Path,
};

pub fn run(file: &Path, is_dark: bool) -> anyhow::Result<()> {
    let page = glance::page(file, is_dark, server::text_of)?;
    io::stdout().write_all(page.as_bytes())?;
    Ok(())
}
