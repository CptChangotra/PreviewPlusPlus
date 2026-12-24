//! The strip as it was when a drag began, with the place of each tab in pixels.

use super::TabDrag;
use leptos::prelude::*;
use model::session::Slot;
use uuid::Uuid;
use wasm_bindgen::JsCast;
use web_sys::Element;

/// Between the tabs, and between the names in a split view. As in 21-tabs.css.
pub const TAB_GAP: f64 = 1.0;

#[derive(Clone, Debug, PartialEq)]
pub struct Row {
    pub tabs: Vec<(Uuid, Slot)>,
    /// The panes of the split view that was pressed, if it was one.
    split: Option<(Uuid, Vec<Uuid>, Vec<Slot>)>,
}

impl Row {
    pub fn slot(&self, tab: Uuid) -> Option<Slot> {
        self.tabs.iter().find(|(id, _)| *id == tab).map(|(_, slot)| *slot)
    }

    pub fn width(&self, tab: Uuid) -> f64 {
        self.slot(tab).unwrap_or_default().width
    }

    pub fn panes_of(&self, tab: Uuid) -> Option<(&[Uuid], &[Slot])> {
        let (_, panes, slots) = self.split.as_ref().filter(|(id, ..)| *id == tab)?;
        Some((panes, slots))
    }
}

impl TabDrag {
    /// Where something is along the strip, however far that is scrolled.
    pub(super) fn along(self, x: f64) -> f64 {
        let strip = self.strip.get_untracked();
        strip.map_or(x, |strip| x - strip.get_bounding_client_rect().left() + f64::from(strip.scroll_left()))
    }

    /// Measures the strip. `split` is the split view whose panes matter.
    pub(super) fn measure(self, split: Option<Uuid>) -> Option<Row> {
        let strip: Element = self.strip.get_untracked()?.unchecked_into();
        let slots = |within: &Element, selector: &str, name: &str| {
            let found = within.query_selector_all(selector).ok();
            let elements = found.into_iter().flat_map(|found| (0..found.length()).filter_map(move |i| found.item(i)));
            let slot = |element: web_sys::Node| {
                let element: Element = element.unchecked_into();
                let bounds = element.get_bounding_client_rect();
                let id = element.get_attribute(name)?.parse::<Uuid>().ok()?;
                Some((id, Slot { left: self.along(bounds.left()), width: bounds.width() }))
            };
            elements.filter_map(slot).collect::<Vec<_>>()
        };
        let split = split.map(|tab| {
            let (panes, places) =
                slots(&strip, &format!("[data-tab='{tab}'] .tab-part"), "data-pane").into_iter().unzip();
            (tab, panes, places)
        });
        Some(Row { tabs: slots(&strip, ".tab", "data-tab"), split })
    }
}
