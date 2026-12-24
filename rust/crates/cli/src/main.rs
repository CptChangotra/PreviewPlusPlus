//! `ppp` on the command line.

mod arguments;
mod commands;
mod failure;
mod opening;
mod saved;

use arguments::{Arguments, Command};
use clap::{CommandFactory, Parser};
use std::process::ExitCode;

fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("Error: {error:#}");
            failure::exit_code(&error)
        }
    }
}

fn run() -> anyhow::Result<()> {
    let arguments: Vec<_> = std::env::args_os().skip(1).collect();
    let is_command = |name| Arguments::command().find_subcommand(name).is_some();
    if !arguments.first().is_some_and(is_command) {
        return opening::run(arguments);
    }
    match Arguments::parse().command {
        Command::Serve(options) => commands::serve::run(options),
        Command::List { folder } => commands::list::run(&folder),
        Command::Read { file } => commands::read::run(&file),
        Command::Ocr { file } => commands::ocr::run(&file),
        Command::Glance { dark, file } => commands::glance::run(&file, dark),
        Command::Annotations { file } => commands::annotations::run(&file),
    }
}
