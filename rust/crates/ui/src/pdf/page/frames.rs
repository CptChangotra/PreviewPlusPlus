//! Frames around what is selected, with the handles that change it, and lines that help to align
//! (Swift: PDFPageOverlayView.swift).

use super::{Area, drawings::turned};
use crate::{
    browser::prefers_contrast,
    pdf::{
        geometry::grips::BoxGrip,
        pointer::STEM,
        viewer::{Motion, Viewer},
    },
};
use leptos::prelude::*;
use model::pdf::{AnnotationShape, Grip, Placement, Point, Rect};

#[component]
pub fn Frames(index: usize, viewer: Viewer, scale: Memo<f64>) -> impl IntoView {
    let contrast = prefers_contrast();
    // What is selected on this page, where it is right now.
    let selected = Memo::new(move |_| {
        let here = viewer.selected_annotations().into_iter();
        let drafts = viewer.drafts.get();
        here.filter_map(|annotation| {
            let draft = drafts.iter().find(|draft| draft.id.as_ref() == Some(&annotation.id));
            let (page, shape) = draft.map_or((annotation.page, &annotation.shape), |draft| (draft.page, &draft.shape));
            (page == index).then(|| shape.clone())
        })
        .collect::<Vec<_>>()
    });
    let is_moving = move || viewer.motion.get() == Some(Motion::Move);
    let is_quiet = move || viewer.editing.with(Option::is_some) || viewer.cropping.with(Option::is_some) || is_moving();
    let frames = move || {
        let shapes = if is_quiet() { Vec::new() } else { selected.get() };
        let is_turning = viewer.motion.get() == Some(Motion::Turn);
        shapes.into_iter().map(|shape| frame(shape, scale.get(), contrast.get(), is_turning)).collect_view()
    };
    let moved = move || {
        let drafts = viewer.drafts.with(|drafts| if is_moving() { drafts.clone() } else { Vec::new() });
        let here = drafts.into_iter().filter(|draft| draft.page == index);
        here.map(|draft| {
            let bounds = draft.shape.bounds().expanded(2.0 / scale.get());
            view! { <rect class="moving-frame" x=bounds.x y=bounds.y width=bounds.width height=bounds.height rx=3.0 / scale.get() /> }
        })
        .collect_view()
    };
    let grips = move || {
        let draft = viewer.box_with_grips().filter(|draft| draft.page == index && !is_moving())?;
        let bounds = match viewer.drafts.with(|drafts| drafts.iter().find(|known| known.id == draft.id).cloned()) {
            Some(changed) => changed.shape.bounds(),
            None => draft.shape.bounds(),
        };
        let dot = |grip: BoxGrip| dot(grip.position(bounds), 4.0, scale.get(), "grip");
        Some(BoxGrip::ALL.map(dot).collect_view())
    };
    let guides = move || {
        let guides = viewer.guides.get().filter(|guides| guides.page == index)?;
        let (width, height) = viewer.document.page_size(index)?;
        let upright = guides.x.map(|x| view! { <line class="guide" x1=x x2=x y1="0" y2=height /> });
        let level = guides.y.map(|y| view! { <line class="guide" x1="0" x2=width y1=y y2=y /> });
        Some(view! { {upright} {level} })
    };
    let marks = move || {
        let marks = viewer.marks.get().into_iter().chain(viewer.mark_draft.get());
        let here = marks.filter(|mark| mark.page == index);
        here.map(|mark| view! { <Area bounds=mark.rect class="redaction" /> }).collect_view()
    };
    view! { {marks} {frames} {moved} {grips} {guides} }
}

fn frame(shape: AnnotationShape, scale: f64, has_contrast: bool, is_turning: bool) -> AnyView {
    let bounds = shape.bounds();
    match shape {
        AnnotationShape::Picture { place, .. } => {
            view! { <PictureFrame place scale has_contrast is_turning /> }.into_any()
        }
        AnnotationShape::TextBox { .. } => view! { <Area bounds class="box-frame" /> }.into_any(),
        AnnotationShape::Note { .. } => {
            let bounds = bounds.expanded(2.0 / scale);
            view! { <rect class="note-frame" x=bounds.x y=bounds.y width=bounds.width height=bounds.height rx=3.0 / scale /> }
                .into_any()
        }
        _ => {
            let end = match shape {
                AnnotationShape::Figure { end, .. } => Some(dot(end, 4.0, scale, "grip")),
                _ => None,
            };
            view! { <Area bounds=bounds.expanded(2.0) class="selected-frame" /> {end} }.into_any()
        }
    }
}

fn dot(at: Point, radius: f64, scale: f64, class: &'static str) -> impl IntoView {
    view! { <circle class=class cx=at.x cy=at.y r=radius / scale /> }
}

/// Eight handles and one that turns, on a stem.
#[component]
fn PictureFrame(place: Placement, scale: f64, has_contrast: bool, is_turning: bool) -> impl IntoView {
    let upright = Placement { turn: 0.0, ..place };
    let (top, end) = (upright.grip(Grip { x: 0, y: -1 }), upright.turning_grip(STEM / scale));
    let halo = has_contrast.then(|| view! { <Area bounds=place.rect class="picture-halo" /> });
    let angle = is_turning.then(|| {
        let at = place.turning_grip(STEM / scale);
        let text = format!("{}°", (place.turn.round() as i32).rem_euclid(360));
        let width = text.chars().count() as f64 * 6.8 + 14.0;
        view! {
            <g class="angle" transform=format!("translate({} {}) scale({})", at.x, at.y, 1.0 / scale)>
                <rect x=-width / 2.0 y="-34" width=width height="20" rx="6" />
                <text y="-20" text-anchor="middle">{text}</text>
            </g>
        }
    });
    view! {
        <g transform=turned(place)>
            {halo}
            <Area bounds=place.rect class="placed-frame" />
            <line class="placed-frame" x1=top.x y1=top.y x2=end.x y2=end.y />
            {dot(end, 5.5, scale, "handle")}
            <Handles place=upright scale class="handle" />
        </g>
        {angle}
    }
}

#[component]
pub fn Handles(place: Placement, scale: f64, class: &'static str) -> impl IntoView {
    let size = 8.0 / scale;
    let handle = |grip: Grip| {
        let square = Rect { x: 0.0, y: 0.0, width: size, height: size }.centered_at(place.grip(grip));
        view! { <rect class=class x=square.x y=square.y width=size height=size rx=1.5 / scale /> }
    };
    Grip::ALL.map(handle).collect_view()
}
