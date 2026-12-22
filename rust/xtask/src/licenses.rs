//! Collects the license texts of everything that ends up in the programs.
//!
//! Most of these licenses ask for their text to be passed on together with the program.

use anyhow::{Context, ensure};
use serde_json::Value;
use std::{
    collections::{BTreeMap, BTreeSet, HashMap},
    fs,
    path::Path,
    process::Command,
};

/// The programs and the interface inside them.
const ROOTS: [&str; 3] = ["cli", "desktop", "ui"];
const PLATFORMS: [&str; 2] = ["x86_64-unknown-linux-gnu", "wasm32-unknown-unknown"];
const VENDORED: [(&str, &str); 2] = [("MathJax", "MathJax-LICENSE.txt"), ("Mermaid", "Mermaid-LICENSE.txt")];
const RULE: &str = "--------------------------------------------------------------------------------";

/// Prints each text once, below the names of the libraries that use it.
pub fn print() -> anyhow::Result<()> {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).parent().context("xtask sits inside the workspace")?;
    let mut texts: BTreeMap<String, BTreeSet<String>> = BTreeMap::new();
    for (name, file) in VENDORED {
        let text = fs::read_to_string(root.join("crates/ui/vendor").join(file))?;
        texts.entry(tidy(&text)).or_default().insert(name.to_owned());
    }
    for library in libraries(&metadata(root)?)? {
        for text in library.texts()? {
            texts.entry(text).or_default().insert(library.title.clone());
        }
    }
    println!("Preview++ contains the following libraries. These are their licenses.");
    for (text, names) in texts {
        println!("\n{RULE}\n{}\n{RULE}\n\n{text}", names.into_iter().collect::<Vec<_>>().join("\n"));
    }
    Ok(())
}

struct Library {
    title: String,
    license: String,
    manifest: String,
}

impl Library {
    fn texts(&self) -> anyhow::Result<Vec<String>> {
        let folder = Path::new(&self.manifest).parent().context("a manifest is in a folder")?;
        let mut texts = Vec::new();
        for entry in fs::read_dir(folder)? {
            let entry = entry?;
            let name = entry.file_name().to_string_lossy().to_uppercase();
            let is_license = ["LICENSE", "LICENCE", "UNLICENSE", "COPYING", "COPYRIGHT", "NOTICE"]
                .iter()
                .any(|start| name.starts_with(start));
            if is_license && entry.file_type()?.is_file() {
                texts.push(tidy(&String::from_utf8_lossy(&fs::read(entry.path())?)));
            }
        }
        if texts.is_empty() {
            texts.push(format!("Published without a license text, under: {}", self.license));
        }
        Ok(texts)
    }
}

fn tidy(text: &str) -> String {
    text.lines().map(str::trim_end).collect::<Vec<_>>().join("\n").trim_matches('\n').to_owned()
}

fn metadata(root: &Path) -> anyhow::Result<Value> {
    let cargo = std::env::var_os("CARGO").unwrap_or_else(|| "cargo".into());
    let mut command = Command::new(cargo);
    command.current_dir(root).args(["metadata", "--locked", "--format-version", "1"]);
    for platform in PLATFORMS {
        command.args(["--filter-platform", platform]);
    }
    let output = command.stderr(std::process::Stdio::inherit()).output()?;
    ensure!(output.status.success(), "Cargo cannot list the libraries.");
    Ok(serde_json::from_slice(&output.stdout)?)
}

/// Everything the roots need when they run. What only builds or tests them is left out, and so are they.
fn libraries(metadata: &Value) -> anyhow::Result<Vec<Library>> {
    let list = |value: &Value| value.as_array().cloned().unwrap_or_default();
    let text = |value: &Value| value.as_str().unwrap_or_default().to_owned();
    let packages: HashMap<String, Value> =
        list(&metadata["packages"]).into_iter().map(|package| (text(&package["id"]), package)).collect();
    let needs: HashMap<String, Vec<String>> = list(&metadata["resolve"]["nodes"])
        .iter()
        .map(|node| {
            let runs = |need: &&Value| list(&need["dep_kinds"]).iter().any(|kind| kind["kind"].is_null());
            (text(&node["id"]), list(&node["deps"]).iter().filter(runs).map(|need| text(&need["pkg"])).collect())
        })
        .collect();

    let is_root = |package: &Value| package["source"].is_null() && ROOTS.contains(&text(&package["name"]).as_str());
    let mut open: Vec<String> =
        packages.iter().filter(|(_, package)| is_root(package)).map(|(id, _)| id.clone()).collect();
    ensure!(open.len() == ROOTS.len(), "The programs have been renamed. Adjust the list in xtask.");
    let mut seen = BTreeSet::new();
    while let Some(id) = open.pop() {
        if seen.insert(id.clone()) {
            open.extend(needs.get(&id).into_iter().flatten().cloned());
        }
    }
    let foreign = seen.iter().filter_map(|id| packages.get(id)).filter(|package| !package["source"].is_null());
    Ok(foreign
        .map(|package| Library {
            title: format!("{} {}", text(&package["name"]), text(&package["version"])),
            license: text(&package["license"]),
            manifest: text(&package["manifest_path"]),
        })
        .collect())
}
