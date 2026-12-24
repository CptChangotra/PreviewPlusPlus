//! Completion for Zsh (Swift: ZshCompletion.swift).

use crate::saved;
use model::workspace::WorkspaceKind;

pub const FUNCTION: &str = include_str!("completion.zsh");

/// These would mean something else after `-g`.
const TAKEN: [&str; 15] = [
    "-g",
    "--group",
    "-w",
    "--workspace",
    "-t",
    "--temp",
    "--temporary",
    "--new-window",
    "--workspace-id",
    "--group-id",
    "-n",
    "--new",
    "-h",
    "--help",
    "-V",
];

/// What the function above asks for. Nothing helpful can be said if it does not work.
pub fn candidates(kind: &str) -> Vec<String> {
    let known = saved::workspaces().unwrap_or_default();
    let of = |kind| known.iter().filter(move |place| place.kind == kind);
    let ids = |kind| of(kind).map(|place| format!("{}\t{}", place.id, on_one_line(&place.name))).collect();
    match kind {
        "workspace-ids" => ids(WorkspaceKind::Folder),
        "group-ids" => ids(WorkspaceKind::Group),
        "workspace-names" => {
            let names = of(WorkspaceKind::Folder).filter(|place| on_one_line(&place.name) == place.name);
            names.map(|place| format!("-{}", place.name)).filter(|name| !TAKEN.contains(&name.as_str())).collect()
        }
        _ => Vec::new(),
    }
}

fn on_one_line(name: &str) -> String {
    name.replace(['\n', '\r', '\t'], " ")
}
