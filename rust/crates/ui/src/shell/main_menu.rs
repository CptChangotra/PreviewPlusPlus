//! The app's menus. Linux has no menu bar at the top of the screen, so they hang below a button.

use crate::{
    browser,
    commands::{CommandItem, MENUS, MenuEntry},
    state::use_app,
    widgets::{Glyph, IconButton, Menu, MenuLine, PopupAt, SubMenu},
};
use leptos::prelude::*;

#[component]
pub fn MainMenu() -> impl IntoView {
    let app = use_app();
    let at = PopupAt::new(None);
    view! {
        <IconButton glyph=Glyph::Menu label="Menu" menu=at press=move |event| at.set(browser::below(&event)) />
        <Menu at>
            {MENUS.iter().filter(|menu| untrack(|| menu.is_offered(app))).map(|menu| view! {
                <SubMenu label=menu.title>
                    {menu.entries.iter().map(|entry| match entry {
                        MenuEntry::Do(command) if !untrack(|| command.is_offered(app)) => ().into_any(),
                        MenuEntry::Do(command) => view! { <CommandItem command=*command /> }.into_any(),
                        MenuEntry::Choose(_, commands) if !untrack(|| commands[0].is_offered(app)) => ().into_any(),
                        MenuEntry::Choose(title, commands) => view! {
                            <SubMenu label=*title>
                                {commands.iter().map(|command| view! { <CommandItem command=*command /> }).collect_view()}
                            </SubMenu>
                        }.into_any(),
                        MenuEntry::Line => view! { <MenuLine /> }.into_any(),
                    }).collect_view()}
                </SubMenu>
            }).collect_view()}
        </Menu>
    }
}
