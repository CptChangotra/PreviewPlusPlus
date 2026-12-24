use crate::{
    state::use_app,
    widgets::{Glyph, MenuItem, SubMenu},
};
use leptos::prelude::*;
use model::document::StatusTag;

/// "Tag ▸" for a file.
#[component]
pub fn TagMenu(path: String) -> impl IntoView {
    let app = use_app();
    let path = StoredValue::new(path);
    view! {
        <SubMenu label="Tag" glyph=Glyph::Circle>
            {[None].into_iter().chain(StatusTag::ALL.map(Some)).map(|tag| {
                let is_set = move || path.with_value(|path| app.tag_of(path)) == tag;
                let choose = move |()| app.set_tag(path.get_value(), tag);
                let (label, glyph) = tag.map_or(("No Tag", Glyph::Circle), |tag| (tag.label(), Glyph::for_tag(tag)));
                view! { <MenuItem label glyph checked=Signal::derive(is_set) press=choose /> }
            }).collect_view()}
        </SubMenu>
    }
}
