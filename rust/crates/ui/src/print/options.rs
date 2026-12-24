//! The left side of the print sheet (Swift: `optionsSidebar` in MarkdownPrintSheetView.swift).

use leptos::prelude::*;
use model::print::{MarginPreset, PaperSize, PrintOptions, PrintSize, PrintTheme, Sides, TitleSource};

type Options = RwSignal<PrintOptions>;

#[component]
pub fn OptionsForm(options: Options) -> impl IntoView {
    let is_custom = Memo::new(move |_| options.with(|options| options.margins == MarginPreset::Custom));
    let has_title = Memo::new(move |_| options.with(|options| options.include_title));
    let is_scaled = Memo::new(move |_| options.with(|options| !options.scale_tables));
    view! {
        <div class="print-options">
            <h2>"Print Markdown"</h2>
            <Part title="Page Setup">
                <Choice label="Paper size" all=&PaperSize::ALL options get=|options| options.paper set=|options, paper| options.paper = paper />
                <Switch
                    label="Orientation"
                    all=&[(false, "Portrait"), (true, "Landscape")]
                    options
                    get=|options| options.is_landscape
                    set=|options, is_landscape| options.is_landscape = is_landscape
                />
                <Choice label="Margins" all=&MarginPreset::ALL options get=|options| options.margins set=|options, margins| options.margins = margins />
                <Show when=move || is_custom.get()>
                    <div class="print-margins">
                        <Margin label="Top (in)" options side=|sides| &mut sides.top />
                        <Margin label="Bottom (in)" options side=|sides| &mut sides.bottom />
                        <Margin label="Left (in)" options side=|sides| &mut sides.left />
                        <Margin label="Right (in)" options side=|sides| &mut sides.right />
                    </div>
                </Show>
            </Part>
            <Part title="Title & Metadata">
                <Check label="Include title" options field=|options| &mut options.include_title />
                <Show when=move || has_title.get()>
                    <Choice label="Title source" all=&TitleSource::ALL options get=|options| options.title_source set=|options, source| options.title_source = source />
                </Show>
                <input
                    type="text"
                    placeholder="PDF Title (optional)"
                    aria-label="PDF Title"
                    autocomplete="off"
                    prop:value=move || options.with(|options| options.title.clone())
                    on:input=move |event| options.update(|options| options.title = event_target_value(&event))
                />
            </Part>
            <Part title="Layout & Typography">
                <Switch label="Font size" all=&PrintSize::ALL options get=|options| options.font_size set=|options, size| options.font_size = size />
                <Choice label="Theme" all=&PrintTheme::ALL options get=|options| options.theme set=|options, theme| options.theme = theme />
                <Check label="Scale tables to fit page width" options field=|options| &mut options.scale_tables />
                <Show when=move || is_scaled.get()>
                    <label class="print-scale">
                        <span>"Table scale"</span>
                        <span>{move || format!("{}%", options.with(|options| options.table_scale.round()))}</span>
                        <input
                            type="range"
                            min="50"
                            max="100"
                            step="5"
                            prop:value=move || options.with(|options| options.table_scale.to_string())
                            on:input=move |event| {
                                if let Ok(scale) = event_target_value(&event).parse() {
                                    options.update(|options| options.table_scale = scale);
                                }
                            }
                        />
                    </label>
                </Show>
                <Check label="Wrap long code lines" options field=|options| &mut options.wrap_code />
            </Part>
            <Part title="Page Chrome & Links">
                <Check label="Page numbers" options field=|options| &mut options.page_numbers />
                <Check label="Header with title" options field=|options| &mut options.header />
                <Check label="Show URLs as footnotes" options field=|options| &mut options.footnotes />
            </Part>
            <button type="button" class="small" on:click=move |_| options.set(PrintOptions::default())>"Reset to defaults"</button>
        </div>
    }
}

#[component]
fn Part(title: &'static str, children: Children) -> impl IntoView {
    view! {
        <section>
            <h3>{title}</h3>
            {children()}
        </section>
    }
}

/// One of several, from a menu.
#[component]
fn Choice<T: Copy + PartialEq + Send + Sync + 'static>(
    label: &'static str,
    all: &'static [(T, &'static str)],
    options: Options,
    get: fn(&PrintOptions) -> T,
    set: fn(&mut PrintOptions, T),
) -> impl IntoView {
    let current = Memo::new(move |_| {
        let value = options.with(get);
        all.iter().position(|(option, _)| *option == value).unwrap_or(0)
    });
    let choose = move |event| {
        if let Some((value, _)) = event_target_value(&event).parse::<usize>().ok().and_then(|index| all.get(index)) {
            options.update(|options| set(options, *value));
        }
    };
    view! {
        <label>
            <span>{label}</span>
            <select on:change=choose prop:value=move || current.get().to_string()>
                {all.iter().enumerate().map(|(index, (_, label))| view! {
                    <option value=index.to_string() selected=move || current.get() == index>{*label}</option>
                }).collect_view()}
            </select>
        </label>
    }
}

/// One of a few, side by side.
#[component]
fn Switch<T: Copy + PartialEq + Send + Sync + 'static>(
    label: &'static str,
    all: &'static [(T, &'static str)],
    options: Options,
    get: fn(&PrintOptions) -> T,
    set: fn(&mut PrintOptions, T),
) -> impl IntoView {
    view! {
        <div class="print-row">
            <span>{label}</span>
            <div class="segmented" role="group" aria-label=label>
                {all.iter().map(|(value, name)| {
                    let is_chosen = move || options.with(get) == *value;
                    view! {
                        <button
                            type="button"
                            class:active=is_chosen
                            aria-pressed=move || is_chosen().to_string()
                            on:click=move |_| options.update(|options| set(options, *value))
                        >
                            {*name}
                        </button>
                    }
                }).collect_view()}
            </div>
        </div>
    }
}

#[component]
fn Check(label: &'static str, options: Options, field: fn(&mut PrintOptions) -> &mut bool) -> impl IntoView {
    let is_on = move || *field(&mut options.get());
    view! {
        <label class="check-line">
            <input
                type="checkbox"
                prop:checked=is_on
                on:change=move |event| options.update(|options| *field(options) = event_target_checked(&event))
            />
            <span>{label}</span>
        </label>
    }
}

/// A margin in inches.
#[component]
fn Margin(label: &'static str, options: Options, side: fn(&mut Sides) -> &mut f64) -> impl IntoView {
    let inches = move || *side(&mut options.with(|options| options.custom_margins));
    view! {
        <label>
            <span>{label}</span>
            <input
                type="number"
                min="0.25"
                max="3"
                step="0.25"
                prop:value=move || inches().to_string()
                on:change=move |event| {
                    if let Ok(inches) = event_target_value(&event).parse() {
                        options.update(|options| *side(&mut options.custom_margins) = inches);
                    }
                }
            />
        </label>
    }
}
