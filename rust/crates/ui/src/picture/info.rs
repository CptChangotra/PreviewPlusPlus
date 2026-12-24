//! How large a picture is (Swift: the pill in ImageViewerView.swift).

use super::PictureDocument;
use leptos::prelude::*;

#[component]
pub fn InfoPill(picture: PictureDocument, version: RwSignal<usize>) -> impl IntoView {
    let bytes = LocalResource::new(move || {
        version.track();
        let path = picture.path.get();
        async move { picture.project.file_size(&path).await }
    });
    let text = move || {
        let (width, height) = picture.natural.get();
        if width == 0.0 {
            return None;
        }
        let size = bytes.get().flatten().map(|bytes| format!(" • {}", in_words(bytes))).unwrap_or_default();
        Some(view! { <p class="pill picture-info">{format!("{width} × {height} px{size}")}</p> })
    };
    view! { <Show when=move || !picture.app.is_floating()>{text}</Show> }
}

/// A size as file managers write it.
fn in_words(bytes: u64) -> String {
    const UNITS: [(&str, f64, usize); 3] = [("GB", 1e9, 2), ("MB", 1e6, 1), ("KB", 1e3, 0)];
    match UNITS.iter().find(|(_, size, _)| bytes as f64 >= *size) {
        Some((unit, size, digits)) => format!("{:.digits$} {unit}", bytes as f64 / size),
        None if bytes == 1 => "1 byte".to_owned(),
        None => format!("{bytes} bytes"),
    }
}

#[cfg(test)]
mod tests {
    use super::in_words;

    #[test]
    fn sizes_are_short() {
        let sizes = [1, 999, 1_600, 2_340_000, 5_123_000_000].map(in_words);
        assert_eq!(sizes, ["1 byte", "999 bytes", "2 KB", "2.3 MB", "5.12 GB"]);
    }
}
