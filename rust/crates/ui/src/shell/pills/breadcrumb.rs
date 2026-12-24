use crate::{
    state::use_app,
    widgets::{Glyph, Icon},
};
use leptos::prelude::*;
use model::{document::DocumentKind, file::file_name};

/// Below this width, not even the name of the file is worth reading.
const LEAST: f64 = 90.0;

/// "Week 1 › Lecture notes.md", for notes only. A click shows the place in the file tree.
/// `room` is what the pills to the left and right leave free.
#[component]
pub fn Breadcrumb(room: Signal<f64>) -> impl IntoView {
    let app = use_app();
    let path = Memo::new(move |_| {
        app.session.with(|session| {
            session.focused().filter(|pane| pane.kind == DocumentKind::Markdown).map(|pane| pane.path.clone())
        })
    });
    let is_shown = move || app.settings.with(|settings| settings.notes.show_breadcrumb) && room.get() >= LEAST;
    let parts = Memo::new(move |_| path.get().filter(|_| is_shown()).map(|path| parts(&path, room.get())));
    move || {
        let parts = parts.get()?;
        let part = |(index, path): (usize, String)| {
            let name = file_name(&path).to_owned();
            view! {
                {(index > 0).then(|| view! { <Icon glyph=Glyph::Forward small=true /> })}
                <button type="button" title=path.clone() on:click=move |_| app.reveal_in_sidebar(&path)>{name}</button>
            }
        };
        Some(view! {
            <div class="pill breadcrumb" style:max-width=move || format!("{}px", room.get())>
                {parts.into_iter().enumerate().map(part).collect_view()}
            </div>
        })
    }
}

/// The folders and the file, each with its full path. Without room for all of them, only the file.
fn parts(path: &str, room: f64) -> Vec<String> {
    let ends = path.match_indices('/').map(|(index, _)| index).chain([path.len()]);
    let parts: Vec<String> = ends.map(|end| path[..end].to_owned()).collect();
    if width(&parts) <= room { parts } else { vec![path.to_owned()] }
}

/// About how wide the pill gets. Measuring it would take a second look at every change.
fn width(parts: &[String]) -> f64 {
    let letters: usize = parts.iter().map(|part| file_name(part).chars().count()).sum();
    letters as f64 * 6.3 + (parts.len() - 1) as f64 * 16.0 + 24.0
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn folders_go_before_the_name_is_cut() {
        assert_eq!(parts("Week 1/Day 2/Notes.md", 400.0), ["Week 1", "Week 1/Day 2", "Week 1/Day 2/Notes.md"]);
        assert_eq!(parts("Week 1/Day 2/Notes.md", 100.0), ["Week 1/Day 2/Notes.md"]);
        assert_eq!(parts("Notes.md", 10.0), ["Notes.md"]);
    }
}
