use super::{tools::Tool, viewer::Viewer};
use crate::{
    browser,
    widgets::{Glyph, IconButton, Menu, MenuItem, MenuLine, PopupAt},
};
use leptos::prelude::*;
use model::{
    pdf::InkColor,
    session::{PdfLayout, Zoom},
};
use wasm_bindgen::JsCast;

#[component]
pub fn Toolbar(viewer: Viewer) -> impl IntoView {
    let can_edit = Memo::new(move |_| !viewer.document.is_read_only());
    view! {
        <div class="toolbar" role="toolbar" aria-label="PDF tools">
            <PageNumber viewer />
            <ZoomButtons viewer />
            <Show when=move || can_edit.get()>
                <span class="toolbar-line"></span>
                {Tool::ALL[..Tool::IN_BAR].iter().map(|tool| view! { <ToolButton tool=*tool viewer /> }).collect_view()}
                <MoreTools viewer />
                <ColorButtons viewer />
                <span class="toolbar-line"></span>
                <History viewer />
            </Show>
            <span class="toolbar-space"></span>
            <IconButton glyph=Glyph::Search label="Find (Ctrl+F)" active=viewer.find.is_open press=move |_| viewer.find.is_open.update(|is_open| *is_open ^= true) />
            <ViewMenu viewer />
        </div>
    }
}

/// Opens a menu below the button that was pressed.
pub fn below(event: &web_sys::MouseEvent) -> Option<(f64, f64)> {
    let button = event.current_target()?.unchecked_into::<web_sys::Element>().get_bounding_client_rect();
    Some((button.left(), button.bottom() + 4.0))
}

#[component]
fn PageNumber(viewer: Viewer) -> impl IntoView {
    let page = Memo::new(move |_| viewer.view.with(|view| view.page) + 1);
    let go = move |event| {
        if let Ok(page) = event_target_value(&event).trim().parse::<usize>() {
            viewer.go_to(page.saturating_sub(1));
        }
    };
    view! {
        <label class="page-number">
            <input type="text" inputmode="numeric" aria-label="Page" size="3" prop:value=move || page.get().to_string() on:change=go />
            <span>{move || format!("of {}", viewer.document.page_count())}</span>
        </label>
    }
}

#[component]
fn ZoomButtons(viewer: Viewer) -> impl IntoView {
    let percent = move || format!("{:.0}%", viewer.zoom_factor() * 100.0);
    view! {
        <IconButton glyph=Glyph::Minus label="Zoom out (Ctrl+-)" press=move |_| viewer.zoom_by(-1.0) />
        <button type="button" class="zoom-level" title="Fit the width (Ctrl+0)" on:click=move |_| viewer.set_zoom(Zoom::FitWidth)>{percent}</button>
        <IconButton glyph=Glyph::Plus label="Zoom in (Ctrl++)" press=move |_| viewer.zoom_by(1.0) />
    }
}

#[component]
fn ToolButton(tool: Tool, viewer: Viewer) -> impl IntoView {
    let label = format!("{} ({})", tool.label(), tool.key().to_uppercase());
    view! {
        <IconButton glyph=tool.glyph() label active=Signal::derive(move || viewer.tool.get() == Some(tool)) press=move |_| viewer.choose(tool) />
    }
}

impl Viewer {
    /// Takes a tool, asking for a picture first if that is what it places.
    pub fn choose(self, tool: Tool) {
        self.toggle_tool(tool);
        if self.tool.get_untracked() == Some(Tool::Picture) {
            self.pick_picture();
        }
    }
}

/// Shapes, pictures and redaction. The button shows the one in use.
#[component]
fn MoreTools(viewer: Viewer) -> impl IntoView {
    let menu = PopupAt::new(None);
    let others = &Tool::ALL[Tool::IN_BAR..];
    let current = Memo::new(move |_| viewer.tool.get().filter(|tool| others.contains(tool)));
    let glyph = Signal::derive(move || current.get().map_or(Glyph::Rectangle, Tool::glyph));
    view! {
        <IconButton glyph label="Shapes, pictures and redaction" active=Signal::derive(move || current.get().is_some()) press=move |event| menu.set(below(&event)) />
        <Menu at=menu>
            {others.iter().map(|tool| {
                let tool = *tool;
                view! {
                    <MenuItem
                        label=tool.label()
                        glyph=tool.glyph()
                        hint=tool.key().to_uppercase()
                        checked=Signal::derive(move || current.get() == Some(tool))
                        press=move |()| viewer.choose(tool)
                    />
                }
            }).collect_view()}
        </Menu>
    }
}

#[component]
fn ColorButtons(viewer: Viewer) -> impl IntoView {
    view! {
        <div class="colors" role="group" aria-label="Colour">
            {InkColor::ALL.map(|color| view! {
                <button
                    type="button"
                    class="swatch"
                    class:active=move || viewer.color.get() == color
                    style:background=color.css()
                    title=color.label()
                    aria-label=color.label()
                    aria-pressed=move || (viewer.color.get() == color).to_string()
                    on:click=move |_| viewer.choose_color(color)
                ></button>
            }).collect_view()}
        </div>
    }
}

#[component]
fn History(viewer: Viewer) -> impl IntoView {
    let document = viewer.document;
    let cannot = move |test: fn(&model::pdf::PdfInfo) -> bool| {
        Signal::derive(move || !document.info.with(|info| info.as_ref().is_some_and(test)))
    };
    view! {
        <IconButton glyph=Glyph::Undo label="Undo (Ctrl+Z)" disabled=cannot(|info| info.can_undo) press=move |_| document.undo() />
        <IconButton glyph=Glyph::Redo label="Redo (Ctrl+Shift+Z)" disabled=cannot(|info| info.can_redo) press=move |_| document.redo() />
    }
}

#[component]
fn ViewMenu(viewer: Viewer) -> impl IntoView {
    let menu = PopupAt::new(None);
    let app = viewer.app;
    let document = viewer.document;
    let layouts = [
        (PdfLayout::Continuous, "Continuous", Glyph::Document),
        (PdfLayout::Single, "One page at a time", Glyph::Rectangle),
        (PdfLayout::TwoPages, "Two pages side by side", Glyph::Book),
    ];
    let is_native = move || app.capabilities.get().native_dialogs;
    let download =
        move |()| document.path.with_untracked(|path| browser::download(&document.project.download_url(path)));
    view! {
        <IconButton glyph=Glyph::More label="View and more" press=move |event| menu.set(below(&event)) />
        <Menu at=menu>
            {layouts.map(|(layout, label, glyph)| view! {
                <MenuItem
                    label
                    glyph
                    checked=Signal::derive(move || viewer.view.with(|view| view.pdf_layout == layout))
                    press=move |()| app.update_view(viewer.pane, |view| view.pdf_layout = layout)
                />
            }).collect_view()}
            <MenuItem label="Fit the width" glyph=Glyph::FitWidth press=move |()| viewer.set_zoom(Zoom::FitWidth) />
            <MenuItem label="Fit the whole page" glyph=Glyph::Pages press=move |()| viewer.set_zoom(Zoom::FitPage) />
            <MenuItem
                label="Dark pages"
                glyph=Glyph::Moon
                checked=Signal::derive(move || viewer.view.with(|view| view.dark_pages))
                press=move |()| app.update_view(viewer.pane, |view| view.dark_pages ^= true)
            />
            <MenuLine />
            <Show when=move || app.capabilities.get().ocr>
                <MenuItem label="Recognise text in scans" glyph=Glyph::Text press=move |()| viewer.recognize_text() />
            </Show>
            <Show when=move || !is_native()>
                <MenuItem label="Download" press=download />
            </Show>
        </Menu>
    }
}
