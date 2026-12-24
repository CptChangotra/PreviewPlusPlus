//! The fonts of this computer.

mod folders;
mod tables;

use crate::{
    face::{Face, height},
    standard::Standard,
};
use model::font::InstalledFont;
use skrifa::{FontRef, MetadataProvider, instance::LocationRef, string::StringId};
use std::{
    collections::HashMap,
    fs::File,
    path::{Path, PathBuf},
    sync::{Arc, LazyLock, Mutex, PoisonError},
};

/// A font to write with.
#[derive(Clone)]
pub enum Font {
    Standard(Standard),
    Installed(Arc<Face>),
}

pub struct Library {
    entries: Vec<Entry>,
    by_name: HashMap<String, usize>,
    opened: Mutex<HashMap<usize, Option<Arc<Face>>>>,
    /// Which font has a letter that the chosen one lacks.
    stand_ins: Mutex<HashMap<(char, bool), Option<usize>>>,
}

struct Entry {
    font: InstalledFont,
    path: PathBuf,
    index: u32,
    /// The number of the named style in a variable font.
    instance: Option<usize>,
}

/// Fonts that only exist on a Mac or on Windows, and what looks like them. The first one that is installed counts.
const LOOKALIKES: [(&str, &[&str]); 14] = [
    ("Georgia", &["Gelasio", "Noto Serif", "Liberation Serif", "DejaVu Serif"]),
    ("Arial", &["Liberation Sans", "Arimo"]),
    ("ArialMT", &["Liberation Sans", "Arimo"]),
    ("HelveticaNeue", &["Liberation Sans", "Arimo"]),
    ("TimesNewRomanPSMT", &["Liberation Serif", "Tinos"]),
    ("TimesNewRomanPS", &["Liberation Serif", "Tinos"]),
    ("CourierNewPSMT", &["Liberation Mono", "Cousine"]),
    ("CourierNewPS", &["Liberation Mono", "Cousine"]),
    ("Calibri", &["Carlito"]),
    ("Cambria", &["Caladea"]),
    ("Palatino", &["TeX Gyre Pagella", "P052"]),
    ("SFPro", &["Adwaita Sans", "Inter"]),
    ("NewYork", &["Source Serif 4", "Noto Serif"]),
    ("Menlo", &["DejaVu Sans Mono", "Adwaita Mono"]),
];

/// Asked first for letters that a font does not have.
const BROAD_FAMILIES: [&str; 5] = ["Noto Sans", "DejaVu Sans", "Liberation Sans", "Droid Sans", "Adwaita Sans"];

impl Library {
    /// The fonts of this computer. The first call looks through all folders with fonts.
    pub fn installed() -> &'static Self {
        static INSTALLED: LazyLock<Library> = LazyLock::new(|| Library::of_files(&folders::font_files()));
        &INSTALLED
    }

    pub fn of_files(paths: &[PathBuf]) -> Self {
        let mut library = Self {
            entries: Vec::new(),
            by_name: HashMap::new(),
            opened: Mutex::default(),
            stand_ins: Mutex::default(),
        };
        for entry in paths.iter().flat_map(|path| entries_of(path).unwrap_or_default()) {
            // The same font is often installed twice.
            if !library.by_name.contains_key(&entry.font.name) {
                library.by_name.insert(entry.font.name.clone(), library.entries.len());
                library.entries.push(entry);
            }
        }
        library
    }

    /// All fonts by family, and those first that every PDF viewer has.
    pub fn list(&self) -> Vec<InstalledFont> {
        let standard = Standard::all().map(|(font, family, style)| describe(font, family, style));
        let taken = |family: &str| Standard::all().any(|(_, name, _)| name == family);
        let mut fonts: Vec<_> =
            self.entries.iter().map(|entry| entry.font.clone()).filter(|font| !taken(&font.family)).collect();
        fonts.extend(standard);
        let rank = |style: &str| usize::from(style != "Regular");
        fonts.sort_by(|a, b| {
            let families = a.family.to_lowercase().cmp(&b.family.to_lowercase());
            families.then(rank(&a.style).cmp(&rank(&b.style))).then_with(|| a.style.cmp(&b.style))
        });
        fonts
    }

    /// What text in this font is written with: the font itself, or whatever stands in for it.
    pub fn stand_in(&self, name: &str) -> InstalledFont {
        if Standard::named(name).is_none()
            && let Some(index) = self.by_name.get(name).copied().or_else(|| self.lookalike(name))
        {
            return self.entries[index].font.clone();
        }
        let wanted = Standard::named(name).unwrap_or_else(|| Standard::instead_of(name));
        let all = Standard::all().map(|(font, family, style)| (font, describe(font, family, style)));
        all.into_iter().find(|(font, _)| *font == wanted).map(|(_, font)| font).unwrap_or_default()
    }

    /// The file of an installed font, for browsers.
    pub fn file(&self, name: &str) -> Option<Vec<u8>> {
        let entry = &self.entries[*self.by_name.get(name)?];
        tables::single(&entry.path, entry.index)
    }

    /// The font with this name, or what looks most like it.
    pub fn find(&self, name: &str) -> Font {
        if let Some(standard) = Standard::named(name) {
            return Font::Standard(standard);
        }
        let known = self.by_name.get(name).copied().or_else(|| self.lookalike(name));
        let face = known.and_then(|index| self.open(index));
        face.map_or_else(|| Font::Standard(Standard::instead_of(name)), Font::Installed)
    }

    /// Whether text in this font looks as it was meant to, or at least much like it.
    pub fn knows(&self, name: &str) -> bool {
        Standard::named(name).is_some() || self.by_name.contains_key(name) || self.lookalike(name).is_some()
    }

    fn lookalike(&self, name: &str) -> Option<usize> {
        let (family, style) = name.split_once('-').unwrap_or((name, ""));
        let (_, families) = LOOKALIKES.iter().find(|(known, _)| *known == family)?;
        let style = style.trim_end_matches("MT").to_lowercase();
        let has = |part: &str| style.contains(part);
        let wanted = (has("bold"), has("italic") || has("oblique"));
        families.iter().find_map(|family| {
            self.entries.iter().position(|entry| {
                let style = entry.font.style.to_lowercase();
                let found = (style.contains("bold"), style.contains("italic") || style.contains("oblique"));
                entry.font.family == *family && found == wanted && (found != (false, false) || is_plain(&style))
            })
        })
    }

    /// An installed font that has this letter.
    pub fn with_letter(&self, letter: char, is_bold: bool) -> Option<Arc<Face>> {
        let known = self.stand_ins.lock().unwrap_or_else(PoisonError::into_inner).get(&(letter, is_bold)).copied();
        let index = known.unwrap_or_else(|| {
            let found = self.search_letter(letter, is_bold).or_else(|| self.search_letter(letter, false));
            self.stand_ins.lock().unwrap_or_else(PoisonError::into_inner).insert((letter, is_bold), found);
            found
        });
        self.open(index?)
    }

    fn search_letter(&self, letter: char, is_bold: bool) -> Option<usize> {
        let style = if is_bold { "Bold" } else { "Regular" };
        let rank = |family: &str| {
            let position = BROAD_FAMILIES.iter().position(|broad| family == *broad);
            // "Noto Sans Arabic" and its many siblings come next.
            position.unwrap_or(if family.starts_with("Noto Sans") { 10 } else { 11 })
        };
        let mut candidates: Vec<usize> =
            (0..self.entries.len()).filter(|index| self.entries[*index].font.style == style).collect();
        candidates.sort_by_key(|index| rank(&self.entries[*index].font.family));
        candidates.into_iter().find(|index| self.has_letter(*index, letter))
    }

    fn has_letter(&self, index: usize, letter: char) -> bool {
        let entry = &self.entries[index];
        let part = File::open(&entry.path).ok().and_then(|mut file| {
            tables::part_of(&mut file, entry.index, |tag| matches!(tag, b"cmap" | b"head" | b"maxp"))
        });
        let glyph = part.and_then(|part| FontRef::new(&part).ok()?.charmap().map(letter));
        glyph.is_some_and(|glyph| glyph.to_u32() != 0)
    }

    fn open(&self, index: usize) -> Option<Arc<Face>> {
        let mut opened = self.opened.lock().unwrap_or_else(PoisonError::into_inner);
        let entry = &self.entries[index];
        opened
            .entry(index)
            .or_insert_with(|| {
                let bytes = std::fs::read(&entry.path).ok()?;
                Face::new(&entry.font.name, bytes.into(), entry.index, entry.instance).map(Arc::new)
            })
            .clone()
    }
}

fn describe(font: Standard, family: &str, style: &str) -> InstalledFont {
    let (name, line) = (font.name().to_owned(), font.height().line());
    InstalledFont { name, family: family.into(), style: style.into(), line, variation: String::new() }
}

fn is_plain(style: &str) -> bool {
    matches!(style, "" | "regular" | "book" | "roman")
}

fn entries_of(path: &Path) -> Option<Vec<Entry>> {
    /// A broken file must not keep us busy.
    const MOST: u32 = 64;
    let mut file = File::open(path).ok()?;
    let count = tables::font_count(&mut file)?.min(MOST);
    let mut entries = Vec::new();
    for index in 0..count {
        let is_needed = |tag: &[u8; 4]| {
            matches!(tag, b"name" | b"head" | b"hhea" | b"maxp" | b"OS/2" | b"fvar" | b"avar" | b"MVAR" | b"post")
        };
        if let Some(part) = tables::part_of(&mut file, index, is_needed)
            && let Ok(font) = FontRef::new(&part)
        {
            entries.extend(styles_of(&font, path, index));
        }
    }
    Some(entries)
}

/// The font itself, or each named style of a variable one.
fn styles_of(font: &FontRef<'_>, path: &Path, index: u32) -> Vec<Entry> {
    let text = |id: StringId| {
        let text: String = font.localized_strings(id).english_or_first()?.chars().collect();
        Some(text.trim().to_owned()).filter(|text| !text.is_empty())
    };
    let Some(family) = text(StringId::TYPOGRAPHIC_FAMILY_NAME).or_else(|| text(StringId::FAMILY_NAME)) else {
        return Vec::new();
    };
    let style = text(StringId::TYPOGRAPHIC_SUBFAMILY_NAME).or_else(|| text(StringId::SUBFAMILY_NAME));
    let style = style.unwrap_or_else(|| "Regular".into());
    let dashed = |style: &str| format!("{}-{}", family.replace(' ', ""), style.replace(' ', ""));
    let main_name = text(StringId::POSTSCRIPT_NAME).unwrap_or_else(|| dashed(&style));
    let entry = |name: String, style: String, instance, variation, location: LocationRef<'_>| {
        let line = height(font, location).line();
        let font = InstalledFont { name, family: family.clone(), style, line, variation };
        Entry { font, path: path.to_owned(), index, instance }
    };
    let instances = font.named_instances();
    if instances.is_empty() {
        return vec![entry(main_name, style, None, String::new(), LocationRef::default())];
    }
    let tags: Vec<String> = font.axes().iter().map(|axis| axis.tag().to_string()).collect();
    let named = instances.iter().enumerate().map(|(number, instance)| {
        let style = text(instance.subfamily_name_id()).unwrap_or_else(|| format!("Style {}", number + 1));
        let name = instance.postscript_name_id().and_then(text).unwrap_or_else(|| dashed(&style));
        let sliders = tags.iter().zip(instance.user_coords()).map(|(tag, value)| format!("\"{tag}\" {value}"));
        let variation = sliders.collect::<Vec<_>>().join(", ");
        entry(name, style, Some(number), variation, LocationRef::new(instance.location().coords()))
    });
    named.collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_computer_without_fonts_still_writes() {
        let library = Library::of_files(&[]);
        let names: Vec<_> = library.list().into_iter().map(|font| font.title()).collect();
        assert_eq!((names.len(), names[4].as_str(), names[5].as_str()), (12, "Helvetica", "Helvetica — Bold"));
        let Font::Standard(found) = library.find("Georgia-Bold") else { panic!("nothing is installed") };
        assert_eq!(found.name(), "Times-Bold");
        assert!(library.knows("Helvetica") && !library.knows("Georgia"));
        assert_eq!(library.stand_in("Georgia-Bold").title(), "Times — Bold");
        assert!(library.with_letter('ж', false).is_none());
    }

    #[test]
    fn installed_fonts_can_be_listed_and_opened() {
        let library = Library::installed();
        for font in library.list().iter().filter(|font| Standard::named(&font.name).is_none()).take(20) {
            assert!(!font.name.is_empty() && !font.family.is_empty(), "{font:?}");
            assert!((0.5..5.0).contains(&font.line), "{font:?}");
            assert!(library.knows(&font.name));
        }
    }
}
