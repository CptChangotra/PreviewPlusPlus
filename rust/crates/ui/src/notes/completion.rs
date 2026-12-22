//! The list of suggestions next to the cursor.

use super::{
    editing::Change,
    editor::Editor,
    latex,
    offsets::{line_start, to_units},
    typing::{BLOCKS, Typing, typing},
};
use leptos::{ev, prelude::*};
use model::{
    document::DocumentKind,
    file::{FileNode, file_name, file_stem, parent_of},
};
use wasm_bindgen::prelude::*;

const MAX_SUGGESTIONS: usize = 8;

#[wasm_bindgen(module = "/js/caret.js")]
extern "C" {
    #[wasm_bindgen(js_name = caretPosition)]
    fn caret_position(layer: &web_sys::HtmlElement, line: u32, column: u32) -> Vec<f64>;
}

#[derive(Clone, Copy)]
pub struct Completion {
    suggestions: RwSignal<Vec<Suggestion>>,
    selected: RwSignal<usize>,
    /// Where the list appears, in window coordinates.
    position: RwSignal<(f64, f64)>,
}

#[derive(Clone, Debug, PartialEq)]
struct Suggestion {
    label: String,
    detail: String,
    change: Change,
}

impl Completion {
    pub fn new() -> Self {
        Self { suggestions: RwSignal::new(Vec::new()), selected: RwSignal::new(0), position: RwSignal::new((0.0, 0.0)) }
    }

    pub fn close(self) {
        if self.suggestions.with_untracked(|suggestions| !suggestions.is_empty()) {
            self.suggestions.set(Vec::new());
        }
    }

    /// Looks at what is being typed and offers to finish it.
    pub fn look(self, editor: Editor) {
        let selection = editor.selection();
        let is_note = editor.document.kind == DocumentKind::Markdown;
        if !is_note || !selection.is_empty() {
            return self.close();
        }
        let cursor = selection.start;
        let suggestions = editor.document.text.with_untracked(|text| match typing(text, cursor) {
            Some(Typing::Link { from, query }) => {
                let is_closed = text[cursor..].starts_with("]]");
                let range = from..if is_closed { cursor + 2 } else { cursor };
                editor.document.app.tree.with_untracked(|tree| links(tree, &query, range))
            }
            Some(Typing::Block { from, query }) => blocks(&query, from..cursor),
            Some(Typing::Formula { from, query }) => formulas(&query, from..cursor),
            None => Vec::new(),
        });
        if suggestions.is_empty() {
            return self.close();
        }
        if let Some(layer) = editor.layer.get_untracked() {
            let (line, column) = editor.document.text.with_untracked(|text| {
                let start = line_start(text, cursor);
                (text[..start].matches('\n').count() as u32, to_units(&text[start..], cursor - start))
            });
            if let [x, y] = caret_position(&layer, line, column)[..] {
                self.position.set((x, y));
            }
        }
        self.selected.set(0);
        self.suggestions.set(suggestions);
    }

    /// Whether the key was meant for the list.
    pub fn key(self, editor: Editor, event: &ev::KeyboardEvent) -> bool {
        let count = self.suggestions.with_untracked(Vec::len);
        if count == 0 {
            return false;
        }
        match event.key().as_str() {
            "ArrowDown" => self.selected.update(|index| *index = (*index + 1) % count),
            "ArrowUp" => self.selected.update(|index| *index = (*index + count - 1) % count),
            "Enter" | "Tab" => self.choose(editor, self.selected.get_untracked()),
            "Escape" => {
                event.stop_propagation();
                self.close();
            }
            _ => return false,
        }
        true
    }

    fn choose(self, editor: Editor, index: usize) {
        let chosen = self.suggestions.with_untracked(|suggestions| suggestions.get(index).cloned());
        self.close();
        if let Some(chosen) = chosen {
            editor.apply(chosen.change);
            // Applying it was a keystroke like any other and may have opened the list again.
            self.close();
        }
    }
}

fn links(tree: &[FileNode], query: &str, range: std::ops::Range<usize>) -> Vec<Suggestion> {
    let query = query.to_lowercase();
    let files: Vec<&FileNode> = tree.iter().flat_map(FileNode::files).collect();
    let mut found: Vec<&&FileNode> = files.iter().filter(|file| file.path.to_lowercase().contains(&query)).collect();
    found.sort_by_key(|file| (!file.name.to_lowercase().starts_with(&query), file.name.to_lowercase()));
    let name_of = |file: &FileNode| {
        // Notes are linked by title. The folder is needed only when the name alone is ambiguous.
        let is_unique = files.iter().filter(|other| other.name.eq_ignore_ascii_case(&file.name)).count() == 1;
        let path = if is_unique { file.name.as_str() } else { file.path.as_str() };
        match file.kind() {
            Some(DocumentKind::Markdown) if is_unique => file_stem(path).to_owned(),
            _ => path.to_owned(),
        }
    };
    let suggest = |file: &&&FileNode| Suggestion {
        label: file_name(&file.path).to_owned(),
        detail: parent_of(&file.path).to_owned(),
        change: Change::insert(range.clone(), &format!("{}]]", name_of(file))),
    };
    found.iter().take(MAX_SUGGESTIONS).map(suggest).collect()
}

fn blocks(query: &str, range: std::ops::Range<usize>) -> Vec<Suggestion> {
    let query = query.to_lowercase();
    let matching = BLOCKS.iter().filter(|block| block.name.to_lowercase().contains(&query));
    let suggest = |block: &super::typing::Block| {
        let (text, cursor) = block.expand();
        let cursor = range.start + cursor;
        Suggestion {
            label: block.name.to_owned(),
            detail: text.lines().next().unwrap_or_default().to_owned(),
            change: Change { range: range.clone(), text, selection: cursor..cursor },
        }
    };
    matching.map(suggest).collect()
}

fn formulas(query: &str, range: std::ops::Range<usize>) -> Vec<Suggestion> {
    let suggest = |(command, symbol): (&'static str, &'static str)| {
        let text = format!("\\{}", command.replacen('|', "", 1));
        let cursor = range.start + command.find('|').map_or(text.len(), |mark| mark + 1);
        Suggestion {
            label: format!("\\{}", command.split(['{', '\n', ' ', '_']).next().unwrap_or(command)),
            detail: symbol.to_owned(),
            change: Change { range: range.clone(), text, selection: cursor..cursor },
        }
    };
    latex::matching(query).into_iter().take(MAX_SUGGESTIONS).map(suggest).collect()
}

#[component]
pub fn CompletionList(editor: Editor) -> impl IntoView {
    let completion = editor.completion;
    let position = move || {
        let (x, y) = completion.position.get();
        format!("left: {x}px; top: {}px", y + 4.0)
    };
    view! {
        <Show when=move || completion.suggestions.with(|suggestions| !suggestions.is_empty())>
            <ul class="popup completion" role="listbox" style=position>
                {move || completion.suggestions.get().into_iter().enumerate().map(|(index, suggestion)| view! {
                    <li
                        role="option"
                        class="choice"
                        class:selected=move || completion.selected.get() == index
                        aria-selected=move || (completion.selected.get() == index).to_string()
                        // A click would take the focus from the editor, which closes the list before it is chosen.
                        on:mousedown=move |event| {
                            event.prevent_default();
                            completion.choose(editor, index);
                        }
                    >
                        <span class="choice-title">{suggestion.label}</span>
                        <span class="choice-detail">{suggestion.detail}</span>
                    </li>
                }).collect_view()}
            </ul>
        </Show>
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use model::file::FileEntry;

    fn file(path: &str) -> FileNode {
        let kind = DocumentKind::detect(path).unwrap();
        FileNode { name: file_name(path).into(), path: path.into(), entry: FileEntry::File { kind, tag: None } }
    }

    #[test]
    fn links_are_as_short_as_they_can_be() {
        let tree = [file("a/Intro.md"), file("b/Intro.md"), file("b/Vectors.md"), file("b/slides.pdf")];
        let inserted = |query: &str| links(&tree, query, 0..0).into_iter().map(|s| s.change.text).collect::<Vec<_>>();
        assert_eq!(inserted("intro"), ["a/Intro.md]]", "b/Intro.md]]"]);
        assert_eq!(inserted("vec"), ["Vectors]]"]);
        assert_eq!(inserted("slides"), ["slides.pdf]]"]);
    }

    #[test]
    fn the_cursor_lands_in_the_first_gap() {
        let fraction = &formulas("frac", 5..10)[0];
        assert_eq!((fraction.change.text.as_str(), fraction.change.selection.clone()), ("\\frac{}{}", 11..11));
        assert_eq!(blocks("bullet", 0..7)[0].change.selection, 2..2);
    }
}
