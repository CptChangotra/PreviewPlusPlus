//! Where fonts are installed.

use std::path::{Path, PathBuf};

pub fn font_files() -> Vec<PathBuf> {
    let mut files = Vec::new();
    for folder in folders() {
        collect(&folder, &mut files, 0);
    }
    // The same order every time, whatever the file system thinks.
    files.sort();
    files
}

fn folders() -> Vec<PathBuf> {
    let variable = |name: &str| std::env::var_os(name).map(PathBuf::from);
    let mut folders = Vec::new();
    if cfg!(windows) {
        folders.extend(variable("WINDIR").map(|windows| windows.join("Fonts")));
        folders.extend(variable("LOCALAPPDATA").map(|local| local.join("Microsoft/Windows/Fonts")));
        return folders;
    }
    if let Some(home) = variable("HOME") {
        folders.push(variable("XDG_DATA_HOME").unwrap_or_else(|| home.join(".local/share")).join("fonts"));
        folders.push(home.join(".fonts"));
        folders.push(home.join("Library/Fonts"));
    }
    let shared = ["/usr/local/share/fonts", "/usr/share/fonts", "/Library/Fonts", "/System/Library/Fonts"];
    folders.extend(shared.map(PathBuf::from));
    folders
}

fn collect(folder: &Path, files: &mut Vec<PathBuf>, depth: usize) {
    const DEEPEST: usize = 8;
    let Ok(entries) = std::fs::read_dir(folder) else { return };
    for path in entries.flatten().map(|entry| entry.path()) {
        if path.is_dir() {
            if depth < DEEPEST {
                collect(&path, files, depth + 1);
            }
        } else if is_font(&path) {
            files.push(path);
        }
    }
}

fn is_font(path: &Path) -> bool {
    let extension = path.extension().and_then(|extension| extension.to_str()).unwrap_or_default();
    ["ttf", "otf", "ttc", "otc"].iter().any(|known| extension.eq_ignore_ascii_case(known))
}
