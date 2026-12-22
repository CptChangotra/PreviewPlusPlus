use crate::{commands::Command, pdf::Tool, state::use_app, widgets::Dialog};
use leptos::prelude::*;

/// Shortcuts that belong to one place and are handled there.
const IN_NOTES: &[(&str, &str)] = &[
    ("Ctrl+B", "Bold"),
    ("Ctrl+I", "Italic"),
    ("Ctrl+K", "Link"),
    ("[[", "Link to another document"),
    ("/", "Insert a block or a formula"),
    ("Tab", "Indent, or go to the next box of a formula"),
    ("Shift+Tab", "Go to the box before"),
];
const IN_PDFS: &[(&str, &str)] = &[
    ("Ctrl+F", "Find in this PDF"),
    ("Ctrl+Z", "Undo"),
    ("Ctrl+Shift+Z", "Redo"),
    ("Ctrl+C", "Copy the selected text"),
    ("Delete", "Delete the selected annotation"),
    ("Esc", "Put the tool away"),
];

#[component]
pub fn Shortcuts() -> impl IntoView {
    let app = use_app();
    let everywhere = Command::ALL.map(|command| (command.keys().label(), command.label().to_owned()));
    let own = |rows: &[(&str, &str)]| {
        rows.iter().map(|(keys, label)| ((*keys).to_owned(), (*label).to_owned())).collect::<Vec<_>>()
    };
    let tools = Tool::ALL.into_iter().map(|tool| (tool.key().to_uppercase(), tool.label().to_owned()));
    let pdfs = own(IN_PDFS).into_iter().chain(tools).collect::<Vec<_>>();
    view! {
        <Dialog label="Keyboard shortcuts" class="wide" close=move |()| app.close_overlay()>
            <h2>"Keyboard shortcuts"</h2>
            <div class="shortcut-columns">
                <ShortcutTable title="Everywhere" rows=everywhere.to_vec() />
                <ShortcutTable title="In PDFs" rows=pdfs />
                <ShortcutTable title="In notes" rows=own(IN_NOTES) />
            </div>
        </Dialog>
    }
}

#[component]
fn ShortcutTable(title: &'static str, rows: Vec<(String, String)>) -> impl IntoView {
    let rows = rows.into_iter().map(|(keys, label)| {
        view! {
            <tr>
                <td>{label}</td>
                <td><kbd>{keys}</kbd></td>
            </tr>
        }
    });
    view! {
        <section>
            <h3>{title}</h3>
            <table>
                <tbody>{rows.collect_view()}</tbody>
            </table>
        </section>
    }
}
