//! Choosing the visible part of a picture. The rest is dimmed.

use super::{
    Area,
    drawings::{PlacedPicture, turned},
    frames::Handles,
};
use crate::pdf::viewer::Viewer;
use leptos::prelude::*;
use model::pdf::Placement;

#[component]
pub fn CropView(index: usize, viewer: Viewer, scale: Memo<f64>) -> impl IntoView {
    move || {
        let cropping = viewer.cropping.get().filter(|cropping| cropping.annotation.page == index)?;
        let (place, whole) = (cropping.place, cropping.place.whole());
        let address = viewer.document.picture_address(&cropping.annotation.id)?;
        // Both frames in the coordinates of the picture that has not been turned.
        let middle = whole.rect.center();
        let turn = |at: model::pdf::Point| {
            let (sin, cos) = (-place.turn).to_radians().sin_cos();
            let (x, y) = (at.x - middle.x, at.y - middle.y);
            model::pdf::Point { x: middle.x + x * cos - y * sin, y: middle.y + x * sin + y * cos }
        };
        let visible = place.rect.centered_at(turn(place.rect.center()));
        let area =
            |rect: model::pdf::Rect| format!("M{} {}h{}v{}h{}z", rect.x, rect.y, rect.width, rect.height, -rect.width);
        Some(view! {
            <PlacedPicture place=whole address />
            <g transform=turned(whole)>
                <path class="crop-shade" fill-rule="evenodd" d=format!("{}{}", area(whole.rect), area(visible)) />
                <Area bounds=visible class="crop-frame" />
                <Handles place=Placement::upright(visible) scale=scale.get() class="handle crop" />
            </g>
        })
    }
}
