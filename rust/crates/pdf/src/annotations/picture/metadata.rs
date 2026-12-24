//! How a picture is turned and cropped, in the same words as the macOS app writes it.

use crate::space::PageSpace;
use lopdf::{Dictionary, Document, Object};
use model::pdf::{Placement, Rect};
use serde::{Deserialize, Serialize};

const KEY: &[u8] = b"PPPImageMeta";
/// What the first versions of this app wrote instead. Those pictures were always upright and complete.
const OLD_KEY: &[u8] = b"PPPPicture";

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct Metadata {
    /// Origin and size as shares of the whole picture, from its lower left corner.
    crop_rect: [[f64; 2]; 2],
    /// Width and height of the visible part, before it is turned.
    display_size: [f64; 2],
    #[serde(rename = "isJPEG", default)]
    is_jpeg: bool,
    /// Counter-clockwise in the page's own coordinates, in degrees.
    rotation: f64,
    #[serde(default)]
    version: u32,
}

pub fn is_ours(dict: &Dictionary) -> bool {
    dict.has(KEY) || dict.has(OLD_KEY)
}

pub fn set_placement(dict: &mut Dictionary, space: &PageSpace, place: Placement, is_jpeg: bool) {
    let Rect { x, y, width, height } = place.crop;
    let metadata = Metadata {
        crop_rect: [[x, 1.0 - y - height], [width, height]],
        display_size: [place.rect.width, place.rect.height],
        is_jpeg,
        rotation: (space.turn() - place.turn).rem_euclid(360.0),
        version: 1,
    };
    let json = serde_json::to_string(&metadata).unwrap_or_default();
    dict.set(KEY, Object::string_literal(json));
}

/// `bounds` is what the annotation covers on the page.
pub fn placement(document: &Document, dict: &Dictionary, space: &PageSpace, bounds: Rect) -> Placement {
    let json = dict.get_deref(KEY, document).ok().and_then(|json| lopdf::decode_text_string(json).ok());
    let metadata = json.and_then(|json| serde_json::from_str::<Metadata>(&json).ok());
    let Some(Metadata { crop_rect: [[x, y], [width, height]], display_size, rotation, .. }) = metadata else {
        return Placement::upright(bounds);
    };
    let is_share = |share: f64| share > 0.0 && share <= 1.0 + 1e-6;
    if !is_share(width) || !is_share(height) || display_size.iter().any(|side| *side <= 0.0) {
        return Placement::upright(bounds);
    }
    let size = Rect { x: 0.0, y: 0.0, width: display_size[0], height: display_size[1] };
    Placement {
        rect: size.centered_at(bounds.center()),
        turn: (space.turn() - rotation).rem_euclid(360.0),
        crop: Rect { x, y: 1.0 - y - height, width, height },
    }
}
