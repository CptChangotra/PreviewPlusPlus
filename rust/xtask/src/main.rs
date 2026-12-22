//! Development tasks. Run `cargo xtask` for a list.

mod licenses;
mod ui;

use anyhow::bail;

const HELP: &str = "\
Usage: cargo xtask <task>

  ui           Build the UI for release into crates/ui/dist
  ui --debug   The same, faster to build but larger
  licenses     Print the license texts of all libraries in the programs";

fn main() -> anyhow::Result<()> {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    match arguments.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        ["ui"] => ui::build(ui::Mode::Release),
        ["ui", "--debug"] => ui::build(ui::Mode::Debug),
        ["licenses"] => licenses::print(),
        [] | ["help" | "--help" | "-h"] => {
            println!("{HELP}");
            Ok(())
        }
        _ => bail!("There is no such task.\n\n{HELP}"),
    }
}
