//! Annotations as the window draws them, for as long as the picture of the page does not have them.
//!
//! The coordinates are those of the page, so the shapes scale with it. The server draws the same
//! (see `appearance` in the crate `pdf`).

use super::Area;
use crate::pdf::{
    text_box::BoxView,
    viewer::{Draft, Viewer},
};
use leptos::prelude::*;
use model::pdf::{AnnotationShape, Figure, InkColor, MarkupStyle, NOTE_SIZE, Placement, Point, Rect, Rgba};

/// A line that the eraser is about to remove is marked with this many points more.
const DOOMED: f64 = 4.0;

impl Viewer {
    /// Everything that the picture of a page lacks, from the lowest to the topmost.
    pub(super) fn drawn_here(self, page: usize, lacking: &[String]) -> Vec<Draft> {
        let moving = self.moving();
        let undrawn: Vec<_> = self.document.undrawn(page).into_iter().map(|annotation| annotation.id).collect();
        let is_mine = |id: &String| (lacking.contains(id) || undrawn.contains(id)) && !moving.contains(id);
        let mut drawn: Vec<_> = self.document.annotations.with(|all| {
            let here = all.iter().filter(|annotation| annotation.page == page && is_mine(&annotation.id));
            here.map(Draft::of).collect()
        });
        self.drafts.with(|drafts| drawn.extend(drafts.iter().filter(|draft| draft.page == page).cloned()));
        drawn
    }

    /// A colour of the palette as this page shows it.
    fn shown_ink(self, color: InkColor) -> String {
        self.shown(color.into())
    }

    /// Highlights lie in a layer of their own, which darkens light pages and lightens dark ones.
    fn shown_highlight(self, color: InkColor) -> String {
        let Rgba { r, g, b, .. } = color.into();
        let [r, g, b] = [r, g, b].map(|part| 0.45 + 0.55 * part);
        let tint = Rgba::rgb(r, g, b);
        if !self.has_dark_pages() {
            return tint.css();
        }
        let (wanted, paper) = (tint.on_dark_page(), Rgba::WHITE.on_dark_page());
        let light = |wanted: f64, paper: f64| (1.0 - (1.0 - wanted) / (1.0 - paper)).clamp(0.0, 1.0);
        Rgba::rgb(light(wanted.r, paper.r), light(wanted.g, paper.g), light(wanted.b, paper.b)).css()
    }
}

#[component]
pub(super) fn Highlights(drawn: Memo<Vec<Draft>>, viewer: Viewer) -> impl IntoView {
    let lines = move |draft: Draft| match draft.shape {
        AnnotationShape::Markup { style: MarkupStyle::Highlight, lines, .. } => {
            let fill = viewer.shown_highlight(draft.color);
            lines.into_iter().map(|bounds| view! { <Area bounds class="" fill=fill.clone() /> }).collect()
        }
        _ => Vec::new(),
    };
    move || drawn.get().into_iter().flat_map(lines).collect_view()
}

/// All but highlights and text boxes.
#[component]
pub(super) fn Drawings(drawn: Memo<Vec<Draft>>, index: usize, viewer: Viewer) -> impl IntoView {
    let ink = move || {
        let (_, line) = viewer.ink.get().filter(|(page, _)| *page == index)?;
        let shape = AnnotationShape::Ink { strokes: vec![line], width: viewer.brush() };
        Some(view! { <Drawing draft=Draft::new(index, viewer.color.get(), shape) viewer /> })
    };
    let doomed = Memo::new(move |_| viewer.hover.with(|hover| hover.doomed.clone()));
    let mark = move || {
        let annotation = viewer.document.annotation(&doomed.get()?).filter(|annotation| annotation.page == index)?;
        let AnnotationShape::Ink { strokes, width } = annotation.shape else { return None };
        Some(view! { <path class="drawn-line doomed" d=path(&strokes) stroke-width=width + DOOMED /> })
    };
    view! {
        {move || drawn.get().into_iter().map(|draft| view! { <Drawing draft viewer /> }).collect_view()}
        {ink}
        {mark}
    }
}

/// Text boxes are ordinary elements, because only those can break lines.
#[component]
pub(super) fn Boxes(drawn: Memo<Vec<Draft>>, viewer: Viewer, scale: Memo<f64>) -> impl IntoView {
    let text_box = move |draft: Draft| match draft.shape {
        AnnotationShape::TextBox { rect, text, style } => Some(view! { <BoxView rect text style viewer scale /> }),
        _ => None,
    };
    move || drawn.get().into_iter().filter_map(text_box).collect_view()
}

#[component]
pub fn Drawing(draft: Draft, viewer: Viewer) -> impl IntoView {
    let Draft { id, color, shape, .. } = draft;
    let css = viewer.shown_ink(color);
    match shape {
        AnnotationShape::Markup { style: MarkupStyle::Highlight, .. }
        | AnnotationShape::TextBox { .. }
        | AnnotationShape::Other { .. } => ().into_any(),
        AnnotationShape::Markup { style, lines, .. } => {
            let line = |line| view! { <Area bounds=bar(style, line) class="" fill=css.clone() /> };
            lines.into_iter().map(line).collect_view().into_any()
        }
        AnnotationShape::Note { at, .. } => note(at, color, viewer).into_any(),
        AnnotationShape::Ink { strokes, width } => {
            view! { <path class="drawn-line" d=path(&strokes) stroke=css stroke-width=width /> }.into_any()
        }
        AnnotationShape::Figure { figure, start, end, width } => figure_view(figure, start, end, width, css),
        AnnotationShape::Picture { place, png } => {
            let added = png.map(|png| crate::browser::png_address(&png));
            let address = added.or_else(|| viewer.document.picture_address(&id?)).unwrap_or_default();
            view! { <PlacedPicture place address /> }.into_any()
        }
    }
}

/// The line under or through a line of words.
fn bar(style: MarkupStyle, line: Rect) -> Rect {
    let height = (line.height * 0.07).max(0.8);
    let y = if style == MarkupStyle::Underline { line.bottom() - height } else { line.y + line.height * 0.52 };
    Rect { y, height, ..line }
}

fn note(at: Point, color: InkColor, viewer: Viewer) -> impl IntoView {
    let paper = Rect { x: at.x + 1.0, y: at.y + 1.0, width: NOTE_SIZE - 2.0, height: NOTE_SIZE - 2.0 };
    let ink = if color == InkColor::Black { Rgba::WHITE } else { Rgba::rgb(0.15, 0.15, 0.18) };
    let lines = [(5.0, 10.0), (9.0, 10.0), (13.0, 6.0)].map(|(line, width)| {
        let bounds = Rect { x: at.x + 5.0, y: at.y + line, width, height: 1.4 };
        view! { <Area bounds class="" fill=viewer.shown(ink) /> }
    });
    view! { <Area bounds=paper class="" fill=viewer.shown_ink(color) /> {lines.collect_view()} }
}

/// The visible part of a picture, turned as it is on the page.
#[component]
pub fn PlacedPicture(place: Placement, address: String) -> impl IntoView {
    let Placement { rect, crop, .. } = place;
    // The inner drawing counts in shares of the whole picture.
    view! {
        <g transform=turned(place)>
            <svg
                x=rect.x
                y=rect.y
                width=rect.width
                height=rect.height
                viewBox=format!("{} {} {} {}", crop.x, crop.y, crop.width, crop.height)
                preserveAspectRatio="none"
            >
                <image width="1" height="1" preserveAspectRatio="none" href=address />
            </svg>
        </g>
    }
}

pub(super) fn turned(place: Placement) -> String {
    let middle = place.rect.center();
    format!("rotate({:.3} {:.3} {:.3})", place.turn, middle.x, middle.y)
}

fn figure_view(figure: Figure, start: Point, end: Point, width: f64, css: String) -> AnyView {
    let bounds = Rect::spanning(start, end);
    match figure {
        Figure::Rectangle => view! {
            <rect class="drawn-line sharp" x=bounds.x y=bounds.y width=bounds.width height=bounds.height stroke=css stroke-width=width />
        }
        .into_any(),
        Figure::Ellipse => view! {
            <ellipse
                class="drawn-line"
                cx=bounds.x + bounds.width / 2.0
                cy=bounds.y + bounds.height / 2.0
                rx=bounds.width / 2.0
                ry=bounds.height / 2.0
                stroke=css
                stroke-width=width
            />
        }
        .into_any(),
        Figure::Line | Figure::Arrow => {
            let mut lines = vec![vec![start, end]];
            if figure == Figure::Arrow {
                lines.push(arrow_head(start, end, width));
            }
            view! { <path class="drawn-line" d=path(&lines) stroke=css stroke-width=width /> }.into_any()
        }
    }
}

fn arrow_head(start: Point, end: Point, width: f64) -> Vec<Point> {
    let angle = (end.y - start.y).atan2(end.x - start.x);
    let length = (width * 4.0).clamp(8.0, 14.0);
    let side = |turn: f64| Point { x: end.x - length * (angle + turn).cos(), y: end.y - length * (angle + turn).sin() };
    vec![side(0.5), end, side(-0.5)]
}

fn path(strokes: &[Vec<Point>]) -> String {
    let mut path = String::new();
    for stroke in strokes {
        for (index, point) in stroke.iter().enumerate() {
            let command = if index == 0 { 'M' } else { 'L' };
            path.push_str(&format!("{command}{:.2} {:.2}", point.x, point.y));
        }
        // A dot is a line to itself, which round ends make visible.
        if let [only] = stroke[..] {
            path.push_str(&format!("L{:.2} {:.2}", only.x, only.y));
        }
    }
    path
}
