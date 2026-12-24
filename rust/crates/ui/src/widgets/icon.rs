use leptos::prelude::*;

/// Drawn on a 24 by 24 grid with one stroke width, so that they look like one family.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Glyph {
    Arrow,
    Back,
    Book,
    Check,
    ChevronDown,
    ChevronRight,
    Close,
    Copy,
    Details,
    Document,
    Download,
    Ellipse,
    Eraser,
    FitWidth,
    Folder,
    Forward,
    Graph,
    Highlight,
    Link,
    Line,
    List,
    Minus,
    Moon,
    More,
    Note,
    Pages,
    Pen,
    Picture,
    Plus,
    Question,
    Redact,
    Rectangle,
    Redo,
    Search,
    Settings,
    Sidebar,
    Signature,
    Split,
    Strike,
    Text,
    TextBox,
    Trash,
    Underline,
    Undo,
}

impl Glyph {
    const fn path(self) -> &'static str {
        match self {
            Self::Arrow => "M5 19 19 5M10 5h9v9",
            Self::Back => "M15 5l-7 7 7 7",
            Self::Book => "M12 6c-2-1.5-5-2-8-2v14c3 0 6 .5 8 2 2-1.5 5-2 8-2V4c-3 0-6 .5-8 2zM12 6v14",
            Self::Check => "M5 12.5l4.5 4.5L19 7.5",
            Self::ChevronDown => "M7 10l5 5 5-5",
            Self::ChevronRight => "M10 7l5 5-5 5",
            Self::Close => "M6 6l12 12M18 6L6 18",
            Self::Copy => "M9 9h11v11H9zM15 9V4H4v11h5",
            Self::Details => "M4 5h16v14H4zM15 5v14",
            Self::Document => "M6 3h8l4 4v14H6zM14 3v4h4",
            Self::Download => "M12 4v11M7.500 10.500L12 15l4.500-4.500M5 20h14",
            Self::Ellipse => "M12 6c5 0 8.500 2.700 8.500 6s-3.500 6-8.500 6-8.500-2.700-8.500-6 3.500-6 8.500-6z",
            Self::Eraser => "M9 19l-5-5 9.500-9.500 6 6L11 19zM8.500 9.500l6 6M9 19h11",
            Self::FitWidth => "M3 5v14M21 5v14M7 12h10M10 9l-3 3 3 3M14 9l3 3-3 3",
            Self::Folder => "M3 6h6l2 2h10v11H3z",
            Self::Forward => "M9 5l7 7-7 7",
            Self::Graph => {
                "M6 8.500a2.500 2.500 0 1 0 0-5 2.500 2.500 0 0 0 0 5zM18 11a2.500 2.500 0 1 0 0-5 2.500 2.500 0 0 0 0 5zM9 20.500a2.500 2.500 0 1 0 0-5 2.500 2.500 0 0 0 0 5zM8.400 6.500l7.200 1.600M6.700 8.400l1.700 7.200M16.300 10.300l-5.600 6"
            }
            Self::Highlight => "M4 20h16M9 15l-2-2 8.500-9 4 4L11 16zM7 13l-2 4 4-2",
            Self::Link => {
                "M10 14a4 4 0 0 0 6 .5l3-3a4 4 0 0 0-5.700-5.700L12 7M14 10a4 4 0 0 0-6-.5l-3 3a4 4 0 0 0 5.700 5.700L12 17"
            }
            Self::Line => "M5 19L19 5",
            Self::List => "M9 6h11M9 12h11M9 18h11M4.500 6h.01M4.500 12h.01M4.500 18h.01",
            Self::Minus => "M5 12h14",
            Self::Moon => "M19.500 14.500A8 8 0 0 1 9.500 4.500a8 8 0 1 0 10 10z",
            Self::More => {
                "M5 12a1 1 0 1 0 2 0a1 1 0 1 0-2 0M11 12a1 1 0 1 0 2 0a1 1 0 1 0-2 0M17 12a1 1 0 1 0 2 0a1 1 0 1 0-2 0"
            }
            Self::Note => "M4 4h16v11l-5 5H4zM15 20v-5h5",
            Self::Pages => "M8 3h12v14H8zM8 7H4v14h12v-4",
            Self::Pen => "M4 20l1.500-5L16 4.500l3.500 3.500L9 18.500zM13.500 7l3.500 3.500",
            Self::Picture => "M4 5h16v14H4zM4 16l5-5 4 4 2.500-2.500L20 17M15 9h.01",
            Self::Plus => "M12 5v14M5 12h14",
            Self::Question => {
                "M9 9a3 3 0 1 1 4.500 2.600c-1 .6-1.500 1.200-1.500 2.400M12 17.500h.01M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18z"
            }
            Self::Redact => "M4 6h16M4 18h9M4 10h16v4H4zM6 12h12",
            Self::Rectangle => "M4 6h16v12H4z",
            Self::Redo => "M20 9H9.500a5.500 5.500 0 0 0 0 11H14M16 5l4 4-4 4",
            Self::Search => "M10.500 17a6.500 6.500 0 1 0 0-13 6.500 6.500 0 0 0 0 13zM15.500 15.500L20 20",
            Self::Settings => {
                "M4 7h9M17 7h3M4 17h3M11 17h9M15 9.500a2.500 2.500 0 1 0 0-5 2.500 2.500 0 0 0 0 5zM9 19.500a2.500 2.500 0 1 0 0-5 2.500 2.500 0 0 0 0 5z"
            }
            Self::Sidebar => "M4 5h16v14H4zM9 5v14",
            Self::Signature => "M3 17c4-9 6-12 7.500-11S8 17 9.500 17s2.500-5 4-5 0 5 1.500 5 2-2 6-2M3 21h18",
            Self::Split => "M4 5h16v14H4zM12 5v14",
            Self::Strike => {
                "M4 12h16M16.500 8c0-2-2-3.500-4.500-3.500S7.500 6 7.500 8c0 1.200.6 2 1.500 2.700M7.500 16c0 2 2 3.500 4.500 3.500s4.500-1.500 4.500-3.500c0-.8-.2-1.400-.6-2"
            }
            Self::Text => "M5 6V4h14v2M12 4v16M9 20h6",
            Self::TextBox => "M4 5h16v14H4zM8 10V9h8v1M12 9v6M10.500 15h3",
            Self::Trash => "M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13M10 11v5M14 11v5",
            Self::Underline => "M7 4v7a5 5 0 0 0 10 0V4M5 20h14",
            Self::Undo => "M4 9h10.500a5.500 5.500 0 0 1 0 11H10M8 5L4 9l4 4",
        }
    }
}

#[component]
pub fn Icon(#[prop(into)] glyph: Signal<Glyph>) -> impl IntoView {
    view! {
        <svg class="icon" viewBox="0 0 24 24" aria-hidden="true">
            <path d=move || glyph.get().path() />
        </svg>
    }
}
