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
    pub const ALL: [Self; 14] = [
        Self::Markup(MarkupStyle::Highlight),
        Self::Markup(MarkupStyle::Underline),
        Self::Markup(MarkupStyle::Strikethrough),
        Self::Note,
        Self::TextBox,
        Self::Ink,
        Self::Eraser,
        Self::Figure(Figure::Rectangle),
        Self::Figure(Figure::Ellipse),
        Self::Figure(Figure::Line),
        Self::Figure(Figure::Arrow),
        Self::Picture,
        Self::Signature,
        Self::Redact,
    ];

    /// The most used ones, always in view. The rest is in a menu.
    pub const IN_BAR: usize = 7;

    pub const fn label(self) -> &'static str {
        match self {
            Self::Markup(MarkupStyle::Highlight) => "Highlight",
            Self::Markup(MarkupStyle::Underline) => "Underline",
            Self::Markup(MarkupStyle::Strikethrough) => "Strike through",
            Self::Note => "Note",
            Self::TextBox => "Text box",
            Self::Ink => "Draw",
            Self::Eraser => "Erase drawings",
            Self::Figure(Figure::Rectangle) => "Rectangle",
            Self::Figure(Figure::Ellipse) => "Ellipse",
            Self::Figure(Figure::Line) => "Line",
            Self::Figure(Figure::Arrow) => "Arrow",
            Self::Picture => "Picture",
            Self::Signature => "Signature",
            Self::Redact => "Redact",
        }
    }

    pub const fn key(self) -> &'static str {
        match self {
            Self::Markup(MarkupStyle::Highlight) => "h",
            Self::Markup(MarkupStyle::Underline) => "u",
            Self::Markup(MarkupStyle::Strikethrough) => "s",
            Self::Note => "n",
            Self::TextBox => "t",
            Self::Ink => "d",
            Self::Eraser => "e",
            Self::Figure(Figure::Rectangle) => "r",
            Self::Figure(Figure::Ellipse) => "o",
            Self::Figure(Figure::Line) => "l",
            Self::Figure(Figure::Arrow) => "a",
            Self::Picture => "p",
            Self::Signature => "g",
            Self::Redact => "x",
        }
    }

    pub const fn glyph(self) -> Glyph {
        match self {
            Self::Markup(MarkupStyle::Highlight) => Glyph::Highlight,
            Self::Markup(MarkupStyle::Underline) => Glyph::Underline,
            Self::Markup(MarkupStyle::Strikethrough) => Glyph::Strike,
            Self::Note => Glyph::Note,
            Self::TextBox => Glyph::TextBox,
            Self::Ink => Glyph::Pen,
            Self::Eraser => Glyph::Eraser,
            Self::Figure(Figure::Rectangle) => Glyph::Rectangle,
            Self::Figure(Figure::Ellipse) => Glyph::Ellipse,
            Self::Figure(Figure::Line) => Glyph::Line,
            Self::Figure(Figure::Arrow) => Glyph::Arrow,
            Self::Picture => Glyph::Picture,
            Self::Signature => Glyph::Signature,
            Self::Redact => Glyph::Redact,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_tool_has_its_own_key() {
        for (index, tool) in Tool::ALL.iter().enumerate() {
            assert!(Tool::ALL[index + 1..].iter().all(|other| other.key() != tool.key()), "{tool:?}");
        }
    }
}
