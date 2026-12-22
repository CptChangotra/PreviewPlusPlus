use clap::{Args, Parser, Subcommand, ValueEnum};
use std::{
    net::{IpAddr, Ipv4Addr},
    path::PathBuf,
};

/// Read, annotate and link your PDFs, notes and books.
#[derive(Parser)]
#[command(name = "ppp", version, args_conflicts_with_subcommands = true)]
pub struct Arguments {
    #[command(subcommand)]
    pub command: Option<Command>,
    /// Documents or folders to open in the desktop app
    pub paths: Vec<PathBuf>,
}

#[derive(Subcommand)]
pub enum Command {
    /// Serve the app to browsers
    Serve(Serve),
    /// List supported files as JSON
    List {
        #[arg(default_value = ".")]
        folder: PathBuf,
    },
    /// Print a document's text as JSON
    Read { file: PathBuf },
    /// Recognise the text in a scanned PDF or a picture, as JSON
    Ocr { file: PathBuf },
    /// List a PDF's annotations as JSON
    Annotations { file: PathBuf },
    /// Create a document in the current folder
    New {
        kind: NewKind,
        #[arg(default_value = "Untitled")]
        name: String,
    },
}

#[derive(Clone, Copy, ValueEnum)]
pub enum NewKind {
    Md,
    Pdf,
}

#[derive(Args)]
pub struct Serve {
    /// Folder that holds the documents. Nothing outside it can be opened
    #[arg(long, env = "PREVIEWPLUSPLUS_DOCUMENTS")]
    pub documents: PathBuf,
    /// Folder for the app's own database and caches
    #[arg(long, env = "PREVIEWPLUSPLUS_DATA")]
    pub data: PathBuf,
    /// Address to listen on
    #[arg(long, env = "PREVIEWPLUSPLUS_ADDRESS", default_value_t = IpAddr::V4(Ipv4Addr::LOCALHOST))]
    pub address: IpAddr,
    #[arg(long, env = "PREVIEWPLUSPLUS_PORT", default_value_t = 8080)]
    pub port: u16,
    /// Where a container's port is published, if that differs from the address above
    #[arg(long, env = "PREVIEWPLUSPLUS_PUBLISHED_ON")]
    pub published_on: Option<IpAddr>,
    /// Required to be reachable from other computers. Set it in the environment, where `ps` does not show it
    #[arg(long, env = "PREVIEWPLUSPLUS_PASSWORD", hide_env_values = true)]
    pub password: Option<String>,
}
