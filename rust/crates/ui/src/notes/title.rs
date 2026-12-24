//! The file's name above the text. Writing another one renames the file.
//!
//! Swift: MarkdownTitleField in MarkdownChrome.swift

use super::document::NoteDocument;
use leptos::{ev, html, prelude::*};
use model::file::{FileOperation, file_name, file_stem};

#[component]
pub fn TitleField(document: NoteDocument) -> impl IntoView {
    let field = NodeRef::<html::Input>::new();
    let problem = RwSignal::new(false);
    let title = move || document.path.with(|path| file_stem(path).to_owned());
    let reset = move || {
        if let Some(field) = field.get_untracked() {
            field.set_value(&untrack(title));
        }
        problem.set(false);
    };
    let leave = move || {
        if let Some(field) = field.get_untracked() {
            let _ = field.blur();
        }
    };
    let rename = move || {
        let name = field.get_untracked().map(|field| field.value().trim().to_owned()).unwrap_or_default();
        if !is_valid(&name) {
            return problem.set(true);
        }
        let path = document.path.get_untracked();
        if name != file_stem(&path) {
            // The ending is not part of the title.
            let ending = file_name(&path).strip_prefix(file_stem(&path)).unwrap_or_default();
            let name = format!("{name}{ending}");
            document.app.operate(FileOperation::Rename { path, name }, |_| {});
        }
        leave();
    };
    let on_key = move |event: ev::KeyboardEvent| match event.key().as_str() {
        "Enter" => {
            event.prevent_default();
            rename();
        }
        "Escape" => {
            event.stop_propagation();
            reset();
            leave();
        }
        _ => {}
    };
    view! {
        <div class="note-title">
            <input
                type="text"
                aria-label="Document title"
                autocomplete="off"
                spellcheck="false"
                node_ref=field
                title=title
                prop:value=title
                on:keydown=on_key
                on:blur=move |_| reset()
            />
            <Show when=move || problem.get()><small role="alert">"Enter a valid file name."</small></Show>
        </div>
    }
}

fn is_valid(name: &str) -> bool {
    !matches!(name, "" | "." | "..") && !name.contains(['/', ':', '\n', '\r', '\0'])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn titles_have_to_be_file_names() {
        assert!(is_valid("Week 1. Rings"));
        assert!(!is_valid("") && !is_valid("..") && !is_valid("a/b") && !is_valid("a:b"));
    }
}
