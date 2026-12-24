//! Everything a reader can add to a page.

use super::{InkColor, Placement, Point, Rect, TextBoxStyle};
use serde::{Deserialize, Serialize};

/// Side length of a sticky note's icon, in points.
pub const NOTE_SIZE: f64 = 20.0;
/// Room for an arrow's head beside its line.
const ARROW_MARGIN: f64 = 14.0;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Annotation {
    /// Stable across saves.
    pub id: String,
    pub page: usize,
    pub bounds: Rect,
    pub color: InkColor,
    pub shape: AnnotationShape,
}

/// What an annotation is and everything needed to draw it again.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum AnnotationShape {
    Markup {
        style: MarkupStyle,
        lines: Vec<Rect>,
        text: String,
    },
    Note {
        at: Point,
        text: String,
    },
    TextBox {
        rect: Rect,
        text: String,
        style: TextBoxStyle,
    },
    Ink {
        strokes: Vec<Vec<Point>>,
        width: f64,
    },
    Figure {
        figure: Figure,
        start: Point,
        end: Point,
        width: f64,
    },
    /// A picture. `png` is base64 and only sent when adding one.
    Picture {
        place: Placement,
        png: Option<String>,
    },
    /// Made by another program. It can be listed and deleted, not edited.
    Other {
        name: String,
        text: String,
    },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum MarkupStyle {
    Highlight,
    Underline,
    Strikethrough,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Figure {
    Rectangle,
    Ellipse,
    Line,
    Arrow,
}

impl MarkupStyle {
    pub const ALL: [Self; 3] = [Self::Highlight, Self::Underline, Self::Strikethrough];
}

impl Figure {
    pub const ALL: [Self; 4] = [Self::Rectangle, Self::Ellipse, Self::Line, Self::Arrow];
}

impl AnnotationShape {
    pub fn label(&self) -> &str {
        match self {
            Self::Markup { style: MarkupStyle::Highlight, .. } => "Highlight",
            Self::Markup { style: MarkupStyle::Underline, .. } => "Underline",
            Self::Markup { style: MarkupStyle::Strikethrough, .. } => "Strikethrough",
            Self::Note { .. } => "Sticky Note",
            Self::TextBox { .. } => "Text Box",
            Self::Ink { .. } => "Ink Stroke",
            Self::Figure { .. } => "Shape",
            Self::Picture { .. } => "Image",
            Self::Other { name, .. } => name,
        }
    }

    /// The words it carries, for lists and search.
    pub fn text(&self) -> &str {
        match self {
            Self::Markup { text, .. }
            | Self::Note { text, .. }
            | Self::TextBox { text, .. }
            | Self::Other { text, .. } => text,
            Self::Ink { .. } | Self::Figure { .. } | Self::Picture { .. } => "",
        }
    }

    /// What a list shows below the label.
    pub fn excerpt(&self) -> &str {
        match (self, self.text().trim()) {
            (Self::Ink { .. }, _) => "Freehand drawing",
            (_, "") => self.label(),
            (_, text) => text,
        }
    }

    /// The same annotation, shifted. Markup stays on its words and other programs' work stays put.
    pub fn moved(&self, dx: f64, dy: f64) -> Self {
        let point = |p: &Point| Point { x: p.x + dx, y: p.y + dy };
        let shift = |r: &Rect| Rect { x: r.x + dx, y: r.y + dy, ..*r };
        let mut moved = self.clone();
        match &mut moved {
            Self::Note { at, .. } => *at = point(at),
            Self::TextBox { rect, .. } => *rect = shift(rect),
            Self::Picture { place, .. } => place.rect = shift(&place.rect),
            Self::Ink { strokes, .. } => {
                strokes.iter_mut().flatten().for_each(|p| *p = point(p));
            }
            Self::Figure { start, end, .. } => {
                *start = point(start);
                *end = point(end);
            }
            Self::Markup { .. } | Self::Other { .. } => {}
        }
        moved
    }

    /// The area it covers on the page.
    pub fn bounds(&self) -> Rect {
        match self {
            Self::Markup { lines, .. } => {
                lines.iter().copied().reduce(|area, line| area.union(&line)).unwrap_or_default()
            }
            Self::Note { at, .. } => Rect { x: at.x, y: at.y, width: NOTE_SIZE, height: NOTE_SIZE },
            Self::TextBox { rect, .. } => *rect,
            Self::Picture { place, .. } => place.bounds(),
            Self::Ink { strokes, width } => {
                Rect::around(strokes.iter().flatten().copied()).unwrap_or_default().expanded(*width)
            }
            Self::Figure { figure, start, end, width } => {
                let margin = if *figure == Figure::Arrow { width + ARROW_MARGIN } else { *width };
                Rect::spanning(*start, *end).expanded(margin)
            }
            Self::Other { .. } => Rect::default(),
        }
    }

    pub const fn is_movable(&self) -> bool {
        !matches!(self, Self::Markup { .. } | Self::Other { .. })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn moving_shifts_drawings_but_leaves_markup_on_its_words() {
        let ink = AnnotationShape::Ink { strokes: vec![vec![Point { x: 1.0, y: 2.0 }]], width: 2.0 };
        let AnnotationShape::Ink { strokes, .. } = ink.moved(10.0, 5.0) else { panic!("still ink") };
        assert_eq!(strokes[0][0], Point { x: 11.0, y: 7.0 });

        let markup = AnnotationShape::Markup { style: MarkupStyle::Highlight, lines: vec![], text: "word".into() };
        assert_eq!(markup.moved(10.0, 5.0), markup);
    }
}
