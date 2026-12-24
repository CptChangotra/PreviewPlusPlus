//! "Open With": the other programs that can open a file.

use gtk::gio::{self, prelude::AppInfoExt};
use model::file::OtherApp;
use std::path::Path;

/// This app itself, which is no other one.
const OWN_ID: &str = "com.previewplusplus.app.desktop";

pub fn apps_for(path: &Path) -> Vec<OtherApp> {
    let (kind, _) = gio::content_type_guess(Some(path), None);
    let usual = gio::AppInfo::default_for_type(&kind, false).and_then(|app| app.id());
    let mut apps: Vec<OtherApp> = gio::AppInfo::all_for_type(&kind)
        .iter()
        .filter(|app| app.should_show())
        .filter_map(|app| {
            let id = app.id()?;
            Some(OtherApp { is_default: Some(&id) == usual.as_ref(), id: id.into(), name: app.display_name().into() })
        })
        .filter(|app| app.id != OWN_ID)
        .collect();
    apps.sort_by_key(|app| (!app.is_default, app.name.to_lowercase()));
    apps.dedup_by(|a, b| a.id == b.id);
    apps
}

pub fn open_with(path: &Path, id: &str) {
    let (kind, _) = gio::content_type_guess(Some(path), None);
    let app = gio::AppInfo::all_for_type(&kind).into_iter().find(|app| app.id().as_deref() == Some(id));
    let Some(app) = app else { return tracing::warn!("There is no app {id} any more") };
    if let Err(error) = app.launch(&[gio::File::for_path(path)], None::<&gio::AppLaunchContext>) {
        tracing::error!("{id} did not open: {error}");
    }
}
