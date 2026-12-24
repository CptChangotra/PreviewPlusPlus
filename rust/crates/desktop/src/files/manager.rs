//! The file manager. Those of all desktops listen to the same calls.

use super::{addresses, folder_of};
use gtk::{
    gio::{self, BusType, DBusCallFlags},
    glib::{Error, prelude::ToVariant},
};
use std::path::PathBuf;

const NAME: &str = "org.freedesktop.FileManager1";
const PATH: &str = "/org/freedesktop/FileManager1";
/// It may have to be started first.
const PATIENCE_MS: i32 = 10_000;

pub fn reveal(paths: &[PathBuf]) {
    if let Err(error) = call("ShowItems", paths) {
        tracing::warn!("The file manager cannot point at files: {error}");
        // The folder is the next best thing.
        let _ = paths.first().map(|path| opener::open(folder_of(path)));
    }
}

pub fn show_info(paths: &[PathBuf]) {
    if let Err(error) = call("ShowItemProperties", paths) {
        tracing::warn!("The file manager cannot tell about files: {error}");
        reveal(paths);
    }
}

fn call(method: &str, paths: &[PathBuf]) -> Result<(), Error> {
    let bus = gio::bus_get_sync(BusType::Session, gio::Cancellable::NONE)?;
    // The second one would name the program that is being started.
    let parameters = (addresses(paths), "").to_variant();
    let flags = DBusCallFlags::NONE;
    bus.call_sync(Some(NAME), PATH, NAME, method, Some(&parameters), None, flags, PATIENCE_MS, gio::Cancellable::NONE)?;
    Ok(())
}
