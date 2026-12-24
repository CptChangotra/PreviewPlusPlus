//! Lists that only have rows: a key marks one of them, and another one presses it.
//!
//! Swift: SidebarKeyList in WorkspaceWindowComponents.swift

use super::{ListKey, use_list};
use crate::{browser::children, state::App};
use leptos::{html, prelude::*};
use wasm_bindgen::JsCast;
use web_sys::{Element, HtmlElement};

/// The row that the keys are on.
const MARK: &str = "steered-to";

/// Every element right inside of `list` is a row.
pub fn use_rows(app: App, list: NodeRef<html::Div>) {
    let cursor = StoredValue::new(None::<usize>);
    use_list(app.steering, move |key| {
        let Some(list) = list.get_untracked() else { return };
        let rows = children(&list);
        let current = cursor.get_value().filter(|row| *row < rows.len());
        if let Some(next) = key.step(current, rows.len()) {
            for (index, row) in rows.iter().enumerate() {
                let _ = row.class_list().toggle_with_force(MARK, index == next);
            }
            cursor.set_value(Some(next));
            show_row(&rows[next]);
        } else if key != ListKey::Collapse
            && let Some(row) = current
        {
            press(&rows[row]);
            app.enter_document(None);
        }
    });
}

/// Scrolls only as far as needed.
pub fn show_row(row: &Element) {
    let options = web_sys::ScrollIntoViewOptions::new();
    options.set_block(web_sys::ScrollLogicalPosition::Nearest);
    row.scroll_into_view_with_scroll_into_view_options(&options);
}

fn press(row: &Element) {
    let button =
        if row.tag_name() == "BUTTON" { Some(row.clone()) } else { row.query_selector("button").ok().flatten() };
    if let Some(button) = button.and_then(|button| button.dyn_into::<HtmlElement>().ok()) {
        button.click();
    }
}
