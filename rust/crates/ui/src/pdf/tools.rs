use crate::widgets::Glyph;
use model::pdf::{Figure, MarkupStyle};

/// What the pointer does. Without a tool it selects.
///
/// A tool stays in hand until it is clicked again or Escape is pressed, so that marking
/// ten sentences takes ten strokes and not twenty clicks.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Tool {
    Markup(MarkupStyle),
    Note,
    TextBox,
    Ink,
    Eraser,
    Figure(Figure),
    Picture,
    Signature,
    Redact,
}

impl Tool {
    pub const fn label(self) -> &'static str {
        match self {
            Self::Markup(MarkupStyle::Highlight) => "Highlight",
            Self::Markup(MarkupStyle::Underline) => "Underline",
            Self::Markup(MarkupStyle::Strikethrough) => "Strikethrough",
            Self::Note => "Sticky Note",
            Self::TextBox => "Text Box",
            Self::Ink => "Freehand Draw",
            Self::Eraser => "Eraser",
            Self::Figure(Figure::Rectangle) => "Rectangle",
            Self::Figure(Figure::Ellipse) => "Ellipse",
            Self::Figure(Figure::Line) => "Line",
            Self::Figure(Figure::Arrow) => "Arrow",
            Self::Picture => "Insert Image",
            Self::Signature => "Signature",
            Self::Redact => "Mark Redaction",
        }
    }

    /// What the pill at the lower edge says while the tool is in hand.
    pub const fn hint(self) -> &'static str {
        match self {
            Self::Markup(MarkupStyle::Highlight) => "Highlight Armed — select text",
            Self::Markup(MarkupStyle::Underline) => "Underline Armed — select text",
            Self::Markup(MarkupStyle::Strikethrough) => "Strikethrough Armed — select text",
            Self::Note => "Sticky Note — click page",
            Self::TextBox => "Text Box — click page",
            Self::Ink => "Freehand Ink",
            Self::Signature => "Signature — click page",
            Self::Picture => "Insert Image — click page",
            Self::Eraser | Self::Figure(_) | Self::Redact => self.label(),
        }
    }

    /// Whether its colour can be chosen. Lines under and through words are always black.
    pub const fn has_color(self) -> bool {
        matches!(self, Self::Markup(MarkupStyle::Highlight) | Self::Note | Self::TextBox | Self::Ink | Self::Figure(_))
    }

    pub const fn glyph(self) -> Glyph {
        match self {
            Self::Markup(MarkupStyle::Highlight) => Glyph::Highlight,
            Self::Markup(MarkupStyle::Underline) => Glyph::Underline,
            Self::Markup(MarkupStyle::Strikethrough) => Glyph::Strike,
            Self::Note => Glyph::NoteText,
            Self::TextBox => Glyph::TextBox,
            Self::Ink => Glyph::PenTip,
            Self::Eraser => Glyph::Eraser,
            Self::Figure(Figure::Rectangle) => Glyph::Rectangle,
            Self::Figure(Figure::Ellipse) => Glyph::Ellipse,
            Self::Figure(Figure::Line) => Glyph::Line,
            Self::Figure(Figure::Arrow) => Glyph::Arrow,
            Self::Picture => Glyph::PictureAdd,
            Self::Signature => Glyph::Signature,
            Self::Redact => Glyph::Redact,
        }
    }
}
