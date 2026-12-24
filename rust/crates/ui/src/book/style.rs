//! The style sheet that lies over the book's own (Swift: configurationScript in EPUBPaginationScript.swift).

use model::book::BookLook;

/// Free space above and below a chapter, in pixels.
const EDGE: f64 = 28.0;

/// `inset` is what the controls above the page cover.
pub fn style(look: &BookLook, zoom: f64, inset: f64, is_dark: bool) -> String {
    let palette = look.theme.palette(is_dark);
    let mut css = format!(
        ":root {{
            color-scheme: {scheme};
            --pp-background: {background};
            --pp-text: {text};
            --pp-link: {link};
        }}
        :where(html) {{ background-color: var(--pp-background); }}
        ::selection {{ background: {selection} !important; }}",
        scheme = if palette.is_dark { "dark" } else { "light" },
        background = palette.background,
        text = palette.text,
        link = palette.link,
        selection = palette.selection,
    );
    css += MARKS;
    css += &format!(
        "body {{
            max-width: 720px !important;
            margin: {top}px auto {EDGE}px !important;
            padding: 0 {side}px !important;
            box-sizing: border-box !important;
            font-size: {size}px !important;
        }}",
        top = EDGE + inset,
        side = look.margins.width(),
        size = look.font_pixels(zoom),
    );
    if !look.uses_own_styles {
        let font = look.font_family(is_dark).map(|font| format!("font-family: {font} !important;")).unwrap_or_default();
        let align = if look.is_justified { "text-align: justify !important;" } else { "" };
        let hyphens = if look.hyphenates { "auto" } else { "none" };
        css += &format!(
            "html, body {{
                background-color: var(--pp-background) !important;
                color: var(--pp-text) !important;
            }}
            body, p, div, span, li, blockquote, dd, dt, td, th {{
                color: var(--pp-text) !important;
                {font}
                line-height: {spacing:.2} !important;
                {align}
                -webkit-hyphens: {hyphens} !important;
                hyphens: {hyphens} !important;
            }}
            a, a:visited {{ color: var(--pp-link) !important; }}",
            spacing = look.line_spacing,
        );
    }
    if palette.is_bold {
        css += BOLD;
    }
    if palette.is_dimmed {
        css += DIMMED;
    }
    css
}

/// Everything that decides where lines break.
pub fn layout(look: &BookLook, zoom: f64, inset: f64) -> String {
    format!(
        "{}|{:?}|{:?}|{}|{}|{}|{}|{inset}",
        look.font_pixels(zoom),
        look.margins,
        look.font,
        look.line_spacing,
        look.is_justified,
        look.hyphenates,
        look.uses_own_styles
    )
}

const MARKS: &str = "
    mark.pp-mark {
        padding: 1px 0;
        border-radius: 3px;
        background: var(--pp-mark) !important;
        color: inherit !important;
        cursor: pointer;
        transition: outline 160ms ease;
    }
    mark.pp-mark[data-kind='underline'],
    mark.pp-mark[data-kind='strikethrough'] {
        padding: 0;
        border-radius: 0;
        background: transparent !important;
        text-decoration: underline 2px currentColor !important;
        text-underline-offset: 2px !important;
    }
    mark.pp-mark[data-kind='strikethrough'] { text-decoration-line: line-through !important; }
    mark.pp-mark[data-kind='note'] { border-bottom: 2px dotted var(--pp-mark-line) !important; }
    mark.pp-mark[data-flash] {
        outline: 2px solid var(--pp-mark-line) !important;
        outline-offset: 1px;
    }
    img, svg, video { max-width: 100% !important; height: auto !important; }
    table { max-width: 100% !important; }
    ::-webkit-scrollbar { width: 9px; height: 9px; background: transparent; }
    ::-webkit-scrollbar-track, ::-webkit-scrollbar-corner { background: transparent; }
    ::-webkit-scrollbar-thumb {
        border: 2px solid transparent;
        border-radius: 5px;
        background: rgb(128 128 128 / 50%);
        background-clip: padding-box;
    }
    ::-webkit-scrollbar-thumb:hover { background-color: rgb(128 128 128 / 75%); }
";

const BOLD: &str = "
    body, p, li, div, span { font-weight: 500 !important; }
    h1, h2, h3, h4, h5, h6 { font-weight: 800 !important; }
";

const DIMMED: &str = "
    p, li, blockquote { opacity: 0.68; transition: opacity 120ms ease; }
    p:hover, li:hover, blockquote:hover, p:focus-within { opacity: 1 !important; }
";

#[cfg(test)]
mod tests {
    use super::*;
    use model::book::Theme;

    #[test]
    fn the_books_own_design_stays_if_it_is_wanted() {
        let mut look = BookLook::default();
        assert!(style(&look, 1.0, 40.0, false).contains("line-height: 1.60 !important"));
        look.choose_theme(Theme::Original);
        let own = style(&look, 1.0, 40.0, false);
        assert!(!own.contains("line-height") && own.contains("margin: 68px auto 28px"), "{own}");
    }

    #[test]
    fn themes_bring_their_own_rules() {
        let with = |theme: Theme| {
            let mut look = BookLook::default();
            look.choose_theme(theme);
            style(&look, 1.0, 0.0, true)
        };
        assert!(with(Theme::Bold).contains("font-weight: 800"));
        assert!(with(Theme::Focus).contains("opacity: 0.68"));
        assert!(with(Theme::Auto).contains("color-scheme: dark"));
        assert!(with(Theme::Paper).contains("color-scheme: light"));
    }

    #[test]
    fn colours_do_not_move_the_lines() {
        let look = BookLook::default();
        let mut other = look.clone();
        other.choose_theme(Theme::Night);
        assert_eq!(layout(&look, 1.0, 40.0), layout(&other, 1.0, 40.0));
        assert_ne!(layout(&look, 1.0, 40.0), layout(&look, 1.1, 40.0));
    }
}
