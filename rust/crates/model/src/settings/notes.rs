//! How notes look and where their files go (Swift: MarkdownStyle.swift, AppSettings.swift).

use crate::{
    file::{file_name, file_stem, join, parent_of},
    session::ContentWidth,
};
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct NoteSettings {
    pub font: NoteFont,
    /// In CSS pixels.
    pub size: u8,
    /// How wide "Readable" is, in CSS pixels.
    pub readable_width: u16,
    /// Whether a single line break in the text is no line break on the page.
    pub strict_breaks: bool,
    pub check_spelling: bool,
    pub line_numbers: LineNumbers,
    /// Whether keys are commands, as in Vim.
    pub vim: bool,
    /// Shows the file's name above the text.
    pub show_title: bool,
    pub show_breadcrumb: bool,
    /// The pill with the number of words.
    pub show_status: bool,
    /// Where pasted pictures go.
    pub paste_folder: AttachmentFolder,
    /// Where files go that are dropped into a note.
    pub attachment_folder: AttachmentFolder,
    pub custom_folder: String,
    pub link_format: LinkFormat,
    pub content_width: ContentWidth,
    pub render_html: bool,
    /// Shows what a note looks like while it is written.
    pub live_preview: bool,
    /// Lets notes load pictures from the internet. Off keeps rendering fully offline.
    pub remote_images: bool,
    /// Shows the symbols and forms for formulas above notes.
    pub formula_library: bool,
    /// Marks mistakes in formulas.
    pub check_formulas: bool,
}

impl NoteSettings {
    /// The smallest and the largest text.
    pub const SIZES: (u8, u8) = (12, 24);
    pub const WIDTHS: (u16, u16) = (480, 1100);

    /// The link that shows `file` in the note at `note`.
    pub fn attachment_link(&self, note: &str, file: &str) -> String {
        match self.link_format {
            LinkFormat::Wikilink => format!("![[{}]]", file_name(file)),
            LinkFormat::Markdown => {
                let path = relative(parent_of(note), file);
                let path = if path.contains(' ') { format!("<{path}>") } else { path };
                format!("![{}]({path})", file_stem(file).replace(']', "\\]"))
            }
        }
    }

    pub fn attachments_of(&self, note: &str) -> String {
        self.attachment_folder.of(note, &self.custom_folder)
    }

    pub fn pasted_into(&self, note: &str) -> String {
        self.paste_folder.of(note, &self.custom_folder)
    }
}

impl Default for NoteSettings {
    fn default() -> Self {
        Self {
            font: NoteFont::System,
            size: 16,
            readable_width: 700,
            strict_breaks: false,
            check_spelling: false,
            line_numbers: LineNumbers::Off,
            vim: false,
            show_title: true,
            show_breadcrumb: true,
            show_status: true,
            paste_folder: AttachmentFolder::DocumentAssets,
            attachment_folder: AttachmentFolder::Root,
            custom_folder: DEFAULT_FOLDER.into(),
            link_format: LinkFormat::Wikilink,
            content_width: ContentWidth::Readable,
            render_html: true,
            live_preview: true,
            remote_images: false,
            formula_library: false,
            check_formulas: true,
        }
    }
}

const DEFAULT_FOLDER: &str = "attachments";

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum NoteFont {
    #[default]
    System,
    /// The macOS app has "New York" here, which only exists on a Mac.
    Serif,
    Monospace,
}

impl NoteFont {
    pub const ALL: [Self; 3] = [Self::System, Self::Serif, Self::Monospace];

    pub const fn label(self) -> &'static str {
        match self {
            Self::System => "System",
            Self::Serif => "Serif",
            Self::Monospace => "Monospace",
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum LineNumbers {
    #[default]
    Off,
    Absolute,
    /// The current line has its own number, the others count from it.
    Hybrid,
}

impl LineNumbers {
    pub const ALL: [Self; 3] = [Self::Off, Self::Absolute, Self::Hybrid];

    pub const fn label(self) -> &'static str {
        match self {
            Self::Off => "Off",
            Self::Absolute => "Absolute",
            Self::Hybrid => "Hybrid",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AttachmentFolder {
    Root,
    Custom,
    SameAsNote,
    AssetsSubfolder,
    DocumentAssets,
}

impl AttachmentFolder {
    /// The choices for files that are dropped into a note.
    pub const ATTACHMENTS: [Self; 3] = [Self::Root, Self::Custom, Self::SameAsNote];
    /// The choices for pasted pictures.
    pub const PASTED: [Self; 3] = [Self::SameAsNote, Self::AssetsSubfolder, Self::DocumentAssets];

    pub const fn label(self) -> &'static str {
        match self {
            Self::Root => "Workspace root (attachments/)",
            Self::Custom => "Custom folder in workspace",
            Self::SameAsNote => "Same folder as document",
            Self::AssetsSubfolder => "assets/ subfolder",
            Self::DocumentAssets => "<document name>.assets/ subfolder",
        }
    }

    /// The folder for the files of the note at `note`, relative to the workspace.
    fn of(self, note: &str, custom: &str) -> String {
        let parent = parent_of(note);
        match self {
            Self::Root => DEFAULT_FOLDER.to_owned(),
            Self::Custom => {
                // The name is typed by hand. It must not lead out of the workspace or into a hidden folder.
                let name = custom.trim().replace(['/', '\\', ':'], "-");
                let name = name.trim_start_matches('.');
                if name.is_empty() { DEFAULT_FOLDER.to_owned() } else { name.to_owned() }
            }
            Self::SameAsNote => parent.to_owned(),
            Self::AssetsSubfolder => join(parent, "assets"),
            Self::DocumentAssets => join(parent, &format!("{}.assets", file_stem(note))),
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum LinkFormat {
    #[default]
    Wikilink,
    Markdown,
}

impl LinkFormat {
    pub const ALL: [Self; 2] = [Self::Wikilink, Self::Markdown];

    pub const fn label(self) -> &'static str {
        match self {
            Self::Wikilink => "Wikilink (![[file.png]])",
            Self::Markdown => "Markdown (![](path))",
        }
    }
}

/// The way from a folder to a file, with `..` where it leads upwards.
fn relative(folder: &str, file: &str) -> String {
    let base: Vec<&str> = folder.split('/').filter(|part| !part.is_empty()).collect();
    let target: Vec<&str> = file.split('/').collect();
    let shared = base.iter().zip(&target).take_while(|(a, b)| a == b).count();
    let up = std::iter::repeat_n("..", base.len() - shared);
    up.chain(target[shared..].iter().copied()).collect::<Vec<_>>().join("/")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn attachments_have_their_place() {
        let folder = |folder: AttachmentFolder, custom| folder.of("Week 1/Rings.md", custom);
        assert_eq!(folder(AttachmentFolder::Root, ""), "attachments");
        assert_eq!(folder(AttachmentFolder::Custom, " Pictures "), "Pictures");
        assert_eq!(folder(AttachmentFolder::Custom, "../../etc"), "-..-etc");
        assert_eq!(folder(AttachmentFolder::Custom, " "), "attachments");
        assert_eq!(folder(AttachmentFolder::SameAsNote, ""), "Week 1");
        assert_eq!(folder(AttachmentFolder::AssetsSubfolder, ""), "Week 1/assets");
        assert_eq!(folder(AttachmentFolder::DocumentAssets, ""), "Week 1/Rings.assets");
        assert_eq!(AttachmentFolder::DocumentAssets.of("Rings.md", ""), "Rings.assets");
    }

    #[test]
    fn links_come_in_two_formats() {
        let mut settings = NoteSettings::default();
        assert_eq!(settings.attachment_link("a/n.md", "a/n.assets/x.png"), "![[x.png]]");
        settings.link_format = LinkFormat::Markdown;
        assert_eq!(settings.attachment_link("a/n.md", "a/n.assets/x.png"), "![x](n.assets/x.png)");
        assert_eq!(settings.attachment_link("a/b/n.md", "attachments/x y.png"), "![x y](<../../attachments/x y.png>)");
    }
}
