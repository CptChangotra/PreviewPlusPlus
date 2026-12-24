//! The fonts that text on a page can have. They belong to the computer that the files are on, which
//! may be another one than the one with the window.

use crate::{api, browser};
use leptos::{prelude::*, task::spawn_local};
use model::font::InstalledFont;
use std::collections::{HashMap, HashSet};

#[derive(Clone, Copy)]
pub struct Fonts {
    /// `None` until they have been asked for and have arrived.
    list: RwSignal<Option<Vec<InstalledFont>>>,
    /// What missing fonts are replaced with, by the name of the missing one.
    stand_ins: RwSignal<HashMap<String, InstalledFont>>,
    asked: StoredValue<HashSet<String>>,
    /// The fonts that this page has been told about.
    faces: StoredValue<HashSet<String>>,
    /// Counts the files that have arrived.
    arrived: RwSignal<usize>,
}

/// Whether a font is bold and italic.
fn kind_of(font: &InstalledFont) -> (bool, bool) {
    let style = font.style.to_lowercase();
    (style.contains("bold") || style.contains("black"), style.contains("italic") || style.contains("oblique"))
}

/// A name as style sheets write it. It comes from a file, and must not end the quotes.
fn quoted(name: &str) -> String {
    let name: String = name.chars().filter(|letter| !matches!(letter, '"' | '\\' | '\n' | ';' | '{' | '}')).collect();
    format!("\"{name}\", Helvetica, \"Nimbus Sans\", Arial, \"Liberation Sans\", sans-serif")
}

impl Fonts {
    pub fn new() -> Self {
        Self {
            list: RwSignal::new(None),
            stand_ins: RwSignal::new(HashMap::new()),
            asked: StoredValue::new(HashSet::new()),
            faces: StoredValue::new(HashSet::new()),
            arrived: RwSignal::new(0),
        }
    }

    /// Whether this is the first time that somebody asks for it.
    fn is_new(self, what: &str) -> bool {
        self.asked.try_update_value(|asked| asked.insert(what.to_owned())) == Some(true)
    }

    /// All fonts by family. The first call fetches them.
    pub fn all(self) -> Vec<InstalledFont> {
        if self.is_new("") {
            spawn_local(async move {
                if let Ok(fonts) = api::fonts().await {
                    self.list.set(Some(fonts));
                }
            });
        }
        self.list.get().unwrap_or_default()
    }

    pub fn known(self, name: &str) -> Option<InstalledFont> {
        self.all().into_iter().find(|font| font.name == name)
    }

    /// Whether the font with this name is not installed.
    pub fn is_missing(self, name: &str) -> bool {
        self.known(name).is_none() && self.list.with(Option::is_some)
    }

    /// The font that text is written with, which is another one if the wanted one is missing.
    fn used(self, name: &str) -> Option<InstalledFont> {
        if let Some(font) = self.known(name) {
            return Some(font);
        }
        if self.list.with(Option::is_some) && self.is_new(name) {
            let name = name.to_owned();
            spawn_local(async move {
                if let Ok(font) = api::stand_in_font(&name).await {
                    self.stand_ins.update(|fonts| drop(fonts.insert(name, font)));
                }
            });
        }
        self.stand_ins.with(|fonts| fonts.get(name).cloned())
    }

    /// The styles that write in this font. Lines are as far apart as in the finished PDF.
    pub fn css(self, name: &str) -> String {
        let font = self.used(name).unwrap_or_else(|| InstalledFont { line: 1.15, ..InstalledFont::default() });
        format!("line-height: {:.4};{}", font.line, self.letters(&font))
    }

    /// The same for rich text, which names a family and says whether it is bold or italic. Lines are as
    /// high as the font wants them to be.
    pub fn rich_css(self, family: &str, bold: bool, italic: bool) -> String {
        match self.face(family, bold, italic) {
            Some(font) => {
                let (is_bold, is_italic) = kind_of(&font);
                let mut css = self.letters(&font);
                // Not every family has all of them, and browsers can make up the rest.
                if bold && !is_bold {
                    css.push_str("font-weight: 700;");
                }
                if italic && !is_italic {
                    css.push_str("font-style: italic;");
                }
                css
            }
            None => {
                let (weight, slant) = (if bold { 700 } else { 400 }, if italic { "italic" } else { "normal" });
                format!("font-family: {}; font-weight: {weight}; font-style: {slant};", quoted(family))
            }
        }
    }

    /// The member of a family that comes closest.
    pub fn face(self, family: &str, bold: bool, italic: bool) -> Option<InstalledFont> {
        let all = self.all();
        let is_same = |font: &&InstalledFont| font.family.eq_ignore_ascii_case(family) || font.name == family;
        let family = match all.iter().find(is_same) {
            Some(font) => font.family.clone(),
            None => self.used(family)?.family,
        };
        let members = all.iter().filter(|font| font.family == family);
        let distance = |font: &&InstalledFont| {
            let (is_bold, is_italic) = kind_of(font);
            let is_plain = matches!(font.style.as_str(), "" | "Regular" | "Book" | "Bold" | "Italic" | "Bold Italic");
            (is_bold != bold, is_italic != italic, !is_plain, font.style.len())
        };
        members.min_by_key(distance).cloned()
    }

    /// What says which letters are used.
    fn letters(self, font: &InstalledFont) -> String {
        let mut css = String::new();
        let style = font.style.to_lowercase();
        let family = match font.family.as_str() {
            "Helvetica" | "" => r#"Helvetica, "Nimbus Sans", Arial, "Liberation Sans", sans-serif"#.to_owned(),
            "Times" => r#"Times, "Nimbus Roman", "Times New Roman", "Liberation Serif", serif"#.to_owned(),
            "Courier" => r#"Courier, "Nimbus Mono PS", "Courier New", "Liberation Mono", monospace"#.to_owned(),
            _ => {
                self.add_face(font);
                if !font.variation.is_empty() {
                    css.push_str(&format!("font-variation-settings: {};", font.variation));
                }
                // The file itself is bold or slanted already.
                return format!(r#"{css}font-family: "page {}";"#, font.name);
            }
        };
        let weight = if style.contains("bold") { 700 } else { 400 };
        let slant = if style.contains("italic") || style.contains("oblique") { "italic" } else { "normal" };
        // PDF viewers put the letters of these fonts beside each other as they come.
        format!(
            "{css}font-family: {family}; font-weight: {weight}; font-style: {slant}; font-kerning: none; font-variant-ligatures: none;"
        )
    }

    /// Runs whoever calls it again when a font may look different, because more is known.
    pub fn track_all(self) {
        self.arrived.track();
        self.list.track();
        self.stand_ins.track();
    }

    /// Runs whoever calls it again when words may have another size, because the file of a font is there now.
    pub fn track(self) {
        self.arrived.track();
    }

    /// Tells the page where the file of a font is, and fetches it.
    fn add_face(self, font: &InstalledFont) {
        let name = &font.name;
        if self.faces.try_update_value(|faces| faces.insert(name.clone())) != Some(true) {
            return;
        }
        let page = document();
        if let (Ok(Some(head)), Ok(style)) = (page.query_selector("head"), page.create_element("style")) {
            let rule = format!(r#"@font-face {{ font-family: "page {name}"; src: url("{}"); }}"#, api::font_url(name));
            style.set_text_content(Some(&rule));
            let _ = head.append_child(&style);
        }
        let name = name.clone();
        spawn_local(async move {
            browser::load_font(&format!("page {name}")).await;
            self.arrived.try_update(|arrived| *arrived += 1);
        });
    }

    /// Waits until words in this font have their right size.
    pub async fn load(self, name: &str) {
        let is_file = untrack(|| self.css(name)).contains("\"page ");
        if is_file {
            browser::load_font(&format!("page {name}")).await;
        }
    }
}
