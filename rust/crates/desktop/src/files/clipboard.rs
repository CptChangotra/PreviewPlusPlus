//! Files on the clipboard, which file managers can paste, and the other way round. Only the thread
//! with the windows may use it.

use super::{addresses, path_of};
use gtk::{Clipboard, TargetEntry, TargetFlags, gdk};
use std::{path::PathBuf, sync::mpsc::Sender};

/// What GNOME Files looks for. It says in its first line whether files are copied or cut.
const GNOME: &str = "x-special/gnome-copied-files";
const ADDRESSES: &str = "text/uri-list";
const TEXT: &str = "UTF8_STRING";

pub fn copy(paths: &[PathBuf]) {
    let addresses = addresses(paths);
    let names: Vec<String> = paths.iter().map(|path| path.to_string_lossy().into_owned()).collect();
    let targets = [GNOME, ADDRESSES, TEXT].map(|name| TargetEntry::new(name, TargetFlags::empty(), 0));
    Clipboard::get(&gdk::SELECTION_CLIPBOARD).set_with_data(&targets, move |_, selection, _| {
        let target = selection.target();
        match target.name().as_str() {
            GNOME => selection.set(&target, 8, format!("copy\n{}", addresses.join("\n")).as_bytes()),
            ADDRESSES => drop(selection.set_uris(&addresses.iter().map(String::as_str).collect::<Vec<_>>())),
            _ => drop(selection.set_text(&names.join("\n"))),
        }
    });
}

/// Another program may own the clipboard and take a moment to answer.
pub fn ask_for_copied(answer: Sender<Vec<PathBuf>>) {
    Clipboard::get(&gdk::SELECTION_CLIPBOARD).request_uris(move |_, addresses| {
        // Nobody waits any longer if it took too long.
        let _ = answer.send(addresses.iter().filter_map(|address| path_of(address)).collect());
    });
}
