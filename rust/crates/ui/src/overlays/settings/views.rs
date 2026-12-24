//! "Panels & Views"

use super::{
    form::{Caption, Pick, Section, Toggle},
    text_boxes::TextBoxDefaults,
};
use crate::state::use_app;
use leptos::prelude::*;
use model::{
    ask::AskSite,
    session::{MarkdownMode, PdfLayout, SidebarPanel},
    settings::{Listed, OpenZoom, PageAppearance, Theme},
};
use std::time::Duration;

type Kind = (&'static str, fn(&mut Listed) -> &mut bool);

const LISTED: [Kind; 6] = [
    ("Highlights and Text Markup", |listed| &mut listed.highlights),
    ("Sticky Notes", |listed| &mut listed.notes),
    ("Text Boxes", |listed| &mut listed.text_boxes),
    ("Document Links", |listed| &mut listed.links),
    ("External Hyperlinks", |listed| &mut listed.hyperlinks),
    ("Other Annotations", |listed| &mut listed.other),
];

#[component]
pub fn Views() -> impl IntoView {
    let app = use_app();
    let spaces = move || {
        app.settings.with(|settings| {
            let visible = SidebarPanel::ALL.into_iter().filter(|space| settings.views.is_visible(*space));
            visible.map(|space| (space, space.label())).collect::<Vec<_>>()
        })
    };
    let zooms = OpenZoom::ALL.map(|zoom| (zoom, zoom.label()));
    let shows_text_boxes = RwSignal::new(false);
    view! {
        <Section title="Annotations">
            <div class="form-row">
                <button type="button" on:click=move |_| shows_text_boxes.set(true)>"Text Box Defaults…"</button>
            </div>
        </Section>
        <Show when=move || shows_text_boxes.get()>
            <TextBoxDefaults close=move |()| shows_text_boxes.set(false) />
        </Show>
        <Section title="Left Pane Contents">
            {LISTED.map(|(label, part)| view! {
                <Toggle
                    label
                    get=move |settings| *part(&mut settings.views.listed.clone())
                    set=move |settings, is_on| *part(&mut settings.views.listed) = is_on
                />
            }).collect_view()}
        </Section>
        <Section title="Default Pane Visibility">
            <Toggle label="Show Left Pane by Default" get=|s| s.views.show_left set=|s, on| s.views.show_left = on />
            <Toggle label="Show Right Tools Inspector by Default" get=|s| s.views.show_right set=|s, on| s.views.show_right = on />
            <Toggle
                label="Show PDF Page Thumbnails Rail by Default"
                get=|s| s.views.show_thumbnails
                set=|s, on| s.views.show_thumbnails = on
            />
        </Section>
        <Section title="Left Pane">
            {SidebarPanel::ALL.map(|space| view! {
                <Toggle
                    label=space.label()
                    get=move |settings| settings.views.is_visible(space)
                    set=move |settings, is_on| settings.views.set_visible(space, is_on)
                />
            }).collect_view()}
        </Section>
        {move || (!spaces().is_empty()).then(|| view! {
            <Section title="Default Left Pane Space">
                <Pick label="Workspaces" options=spaces() get=|s| s.views.space set=|s, space| s.views.space = space />
                <Pick label="Solo Windows" options=spaces() get=|s| s.views.solo_space set=|s, space| s.views.solo_space = space />
            </Section>
        })}
        <Section title="Default Document Views">
            <Pick
                label="Markdown View Mode"
                options=MarkdownMode::ALL.map(|mode| (mode, mode.label()))
                get=|s| s.views.markdown_mode
                set=|s, mode| s.views.markdown_mode = mode
            />
            <Pick
                label="PDF Page Layout"
                options=PdfLayout::ALL.map(|layout| (layout, layout.label()))
                get=|s| s.views.pdf_layout
                set=|s, layout| s.views.pdf_layout = layout
            />
        </Section>
        <Section title="Appearance">
            <Pick label="App Appearance" options=Theme::ALL.map(|theme| (theme, theme.label())) get=|s| s.theme set=|s, theme| s.theme = theme />
            <Pick
                label="Default PDF Page Appearance"
                options=PageAppearance::ALL.map(|pages| (pages, pages.label()))
                get=|s| s.views.pdf_pages
                set=|s, pages| s.views.pdf_pages = pages
            />
        </Section>
        <Section title="Default PDF Open Zoom">
            <Pick label="Portrait" options=zooms get=|s| s.views.portrait_zoom set=|s, zoom| s.views.portrait_zoom = zoom />
            <Pick label="Landscape" options=zooms get=|s| s.views.landscape_zoom set=|s, zoom| s.views.landscape_zoom = zoom />
            <Caption text="Original Size estimates the page’s physical size on this display." />
        </Section>
        <Section title="AI Features">
            <Toggle label="Enable AI Features" get=|s| s.ask_enabled set=|s, on| s.enable_ask(on) />
            <Show when=move || app.settings.with(|settings| settings.ask_enabled)>
                <Pick
                    label="Ask opens"
                    options=AskSite::ALL.map(|site| (site, site.label()))
                    get=|s| s.ask_site.unwrap_or_default()
                    set=|s, site| s.choose_ask_site(site)
                />
            </Show>
            <Caption text="Ask copies your document, or the chapter if it is long, together with the text you selected, and opens the site in your browser. Nothing is sent until you paste it." />
        </Section>
        <ApplyDefaults />
    }
}

#[component]
fn ApplyDefaults() -> impl IntoView {
    let app = use_app();
    let is_applied = RwSignal::new(false);
    let apply = move |_| {
        app.apply_defaults();
        is_applied.set(true);
        set_timeout(
            move || {
                let _ = is_applied.try_set(false);
            },
            Duration::from_secs(2),
        );
    };
    view! {
        <div class="form-buttons">
            <button type="button" on:click=apply>"Apply Defaults to Open Windows"</button>
            <Show when=move || is_applied.get()><small role="status">"Applied"</small></Show>
        </div>
    }
}
