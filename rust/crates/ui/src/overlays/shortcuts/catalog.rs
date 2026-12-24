//! What the guide lists: the menus' shortcuts, then the ones that belong to one place.

use crate::{
    commands::{Command, MENUS, MenuEntry},
    state::App,
};
use leptos::prelude::*;

#[derive(Clone, Debug, PartialEq)]
pub struct Entry {
    pub section: &'static str,
    pub title: String,
    /// Alternatives, each as its caps.
    pub keys: Vec<Vec<String>>,
}

/// The ones a beginner needs most, on top while nothing is searched.
const COMMON: [Command; 5] =
    [Command::QuickOpen, Command::OpenFile, Command::Find, Command::ToggleLeftIsland, Command::DarkPages];

/// Handled where they are typed, so there is no command for them.
/// How the keys are written says [`keys`].
const CONTEXTUAL: &[(&str, &str, &str)] = &[
    ("Tabs and Navigation", "Close the Highlighted Tab in the Switcher", "Ctrl ⇥ W"),
    ("Tabs and Navigation", "Open the Highlighted Tab in a Split Pane", "Ctrl ⇥ S"),
    ("Quick Open", "Select the Previous or Next Result", "↑ / ↓"),
    ("Quick Open", "Open the Selected Result in a Tab", "↩"),
    ("Quick Open", "Open the Selected Result in a Split", "Ctrl ↩"),
    ("Find Options", "Match Case", "Ctrl Alt C"),
    ("Find Options", "Whole Word", "Ctrl Alt W"),
    ("Find Options", "Regular Expression", "Ctrl Alt R"),
    ("Find Options", "Relaxed Matching", "Ctrl Alt L"),
    ("New Document", "Switch Between Markdown and PDF", "⇥"),
    ("EPUB Reading", "Previous or Next Chapter", "← / →"),
    ("EPUB Reading", "Scroll the Chapter", "↑ / ↓"),
    ("PDF Reading", "Previous or Next Page", "← / →"),
    ("PDF Reading", "Scroll or Change Page, Depending on Layout", "↑ / ↓"),
    ("PDF Tools", "Cycle the Active Annotation Color", "Alt ↑ / Alt ↓"),
    ("PDF Tools", "Remove the Selected Annotation", "Del / ⌫"),
    ("PDF Tools", "Put the Tool Away", "Esc"),
    ("Sidebar", "Rename the Selected File", "F2"),
    ("Sidebar", "Move the Selected File to the Trash", "Del"),
    ("Markdown", "Link to Another Document", "[ ["),
    ("Markdown", "Insert a Block or a Formula", "/"),
    ("Markdown", "Next or Previous Box of a Formula", "⇥ / ⇧ ⇥"),
];

/// What Vim's keys do, while they are wanted.
const VIM: &[(&str, &str)] = &[
    ("Go to the Pane on the Left or Right", "Ctrl W H / Ctrl W L"),
    ("Go to the Terminal", "Ctrl W J"),
    ("Go to the Next Pane", "Ctrl W W"),
    ("Split Pane", "Ctrl W V"),
    ("Close Split Pane", "Ctrl W C"),
    ("Keep Only This Pane", "Ctrl W O"),
    ("Make Panes the Same Width", "Ctrl W ="),
    ("Move Down or Up in the Left Pane or Document", "J / K"),
    ("Close or Open a Folder in the Left Pane", "H / L"),
    ("First or Last Row in the Left Pane", "G G / ⇧ G"),
    ("Open the Selected File", "O / ↩"),
    ("Back to the Document", "Esc"),
    ("Scroll a PDF, Book, or Image", "J / K"),
    ("Previous or Next Page or Chapter", "H / L"),
    ("Go to a PDF Page by Its Number", "1 2 ⇧ G"),
    ("Start or End of the Document", "G G / ⇧ G"),
    ("Scroll a Whole Screen", "Ctrl F / Ctrl B"),
    ("Type Before or After the Cursor", "I / A"),
    ("Type at the Start or End of the Line", "⇧ I / ⇧ A"),
    ("New Line Below or Above", "O / ⇧ O"),
    ("Back to Normal Mode", "Esc / Ctrl ["),
    ("Move by Character or Line", "H / J / K / L"),
    ("Next or Previous Word", "W / B"),
    ("Start or End of the Line", "0 / $"),
    ("Scroll Half a Screen", "Ctrl D / Ctrl U"),
    ("Delete, Copy, or Change a Line", "D D / Y Y / C C"),
    ("Delete a Word", "D W"),
    ("Paste After or Before the Cursor", "P / ⇧ P"),
    ("Select Text or Lines", "V / ⇧ V"),
    ("Undo or Redo", "U / Ctrl R"),
    ("Repeat the Last Change", "."),
    ("Find, Then Next or Previous Match", "/ / N / ⇧ N"),
];

/// "↑ / ↓" are two ways, "Ctrl ⇥ W" is one of three keys. A "/" can also be a key itself.
fn keys(keys: &str) -> Vec<Vec<String>> {
    let parts = |keys: &str| keys.split(' ').map(str::to_owned).collect::<Vec<_>>();
    let (slash, rest) = match keys.strip_prefix('/') {
        Some(rest) => (Some(parts("/")), rest.strip_prefix(" / ").unwrap_or(rest)),
        None => (None, keys),
    };
    slash.into_iter().chain((!rest.is_empty()).then(|| rest.split(" / ").map(parts)).into_iter().flatten()).collect()
}

pub fn entries(app: App) -> Vec<Entry> {
    let known = |command: Command, section: &'static str| {
        let keys = command.shown_keys(app)?.parts();
        Some(Entry { section, title: command.title().to_owned(), keys: vec![keys] })
    };
    // Bold is the same in both menus.
    let is_new = |section: &str, command: &Command| {
        section != "Rich Text" || !matches!(command, Command::Bold | Command::Italic)
    };
    let in_menus = MENUS.iter().flat_map(|menu| {
        let commands = menu.entries.iter().filter_map(MenuEntry::command);
        commands.filter(|command| is_new(menu.title, command)).filter_map(|command| known(command, menu.title))
    });
    let contextual = CONTEXTUAL.iter().map(|(section, title, shortcut)| Entry {
        section,
        title: (*title).to_owned(),
        keys: keys(shortcut),
    });
    // Named so that nobody takes them for shortcuts that work everywhere.
    let has_vim = app.settings.with(|settings| settings.notes.vim);
    let vim = VIM.iter().filter(|_| has_vim).map(|(title, shortcut)| Entry {
        section: "Vim",
        title: format!("Vim: {title}"),
        keys: keys(shortcut),
    });
    in_menus.chain(contextual).chain(vim).collect()
}

/// The entries that contain every word of `query`, by section.
pub fn sections(all: &[Entry], query: &str) -> Vec<(&'static str, Vec<Entry>)> {
    let words: Vec<String> = query.split_whitespace().map(str::to_lowercase).collect();
    let matches = |entry: &&Entry| {
        let keys = entry.keys.iter().map(|keys| keys.join("+")).collect::<Vec<_>>().join(" ");
        let text = format!("{} {} {keys}", entry.section, entry.title).to_lowercase();
        words.iter().all(|word| text.contains(word.as_str()))
    };
    let common = |entry: &Entry| words.is_empty() && COMMON.iter().any(|command| command.title() == entry.title);
    let (first, rest): (Vec<Entry>, Vec<Entry>) = all.iter().filter(matches).cloned().partition(common);
    let mut names: Vec<&'static str> = rest.iter().map(|entry| entry.section).collect();
    names.sort_unstable();
    names.dedup();
    let named = names
        .into_iter()
        .map(|name| (name, rest.iter().filter(|entry| entry.section == name).cloned().collect::<Vec<_>>()));
    let common = (!first.is_empty()).then_some(("Common Shortcuts", first));
    common.into_iter().chain(named).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn entry(section: &'static str, title: &str, keys: &[&str]) -> Entry {
        Entry { section, title: title.into(), keys: vec![keys.iter().map(|key| (*key).to_owned()).collect()] }
    }

    #[test]
    fn finds_by_name_section_and_keys() {
        let all = [entry("View", "Zoom In", &["Ctrl", "+"]), entry("File", "Save", &["Ctrl", "S"])];
        let titles = |query: &str| {
            let found = sections(&all, query);
            found.into_iter().flat_map(|(_, entries)| entries).map(|entry| entry.title).collect::<Vec<_>>()
        };
        assert_eq!(titles(""), ["Save", "Zoom In"]);
        assert_eq!(titles("zoom view"), ["Zoom In"]);
        assert_eq!(titles("ctrl+s"), ["Save"]);
        assert!(titles("nothing").is_empty());
    }

    #[test]
    fn a_slash_is_a_key_or_an_or() {
        assert_eq!(keys("/"), [["/"]]);
        assert_eq!(keys("↑ / ↓"), [["↑"], ["↓"]]);
        assert_eq!(keys("/ / N / ⇧ N"), [vec!["/"], vec!["N"], vec!["⇧", "N"]]);
    }

    #[test]
    fn common_ones_come_first_and_only_once() {
        let all = [entry("Edit", Command::Find.title(), &["Ctrl", "F"]), entry("Edit", "Undo", &["Ctrl", "Z"])];
        let found = sections(&all, "");
        assert_eq!(found[0].0, "Common Shortcuts");
        assert_eq!(found[1].1.len(), 1);
        assert_eq!(sections(&all, "find")[0].0, "Edit");
    }
}
