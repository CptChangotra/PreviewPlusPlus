//! `ppp` on the command line.

mod arguments;
mod commands;
mod failure;

use arguments::{Arguments, Command};
use clap::Parser;
use std::process::ExitCode;

fn main() -> ExitCode {
    let arguments = Arguments::parse();
    let result = match arguments.command {
        None => commands::open::run(&arguments.paths),
        Some(Command::Serve(options)) => commands::serve::run(options),
        Some(Command::List { folder }) => commands::list::run(&folder),
        Some(Command::Read { file }) => commands::read::run(&file),
        Some(Command::Ocr { file }) => commands::ocr::run(&file),
        Some(Command::Annotations { file }) => commands::annotations::run(&file),
        Some(Command::New { kind, name }) => commands::new::run(kind, &name),
    };
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("Error: {error:#}");
            failure::exit_code(&error)
        }
    }
}
