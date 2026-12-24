//! The app's icons.
//!
//! They show the same things as the macOS app's icons but are drawn anew, because Apple's
//! symbols may only be shipped for Apple's systems.

mod drawings;

use leptos::prelude::*;
use model::{document::DocumentKind, document::StatusTag};

/// Named after what is on them.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Glyph {
    AlignCenter,
    AlignLeft,
    AlignRight,
    Arrow,
    AskBubble,
    Back,
    Bold,
    Book,
    Books,
    Braces,
    Brain,
    Check,
    CheckCircle,
    ChevronDown,
    ChevronRight,
    ChevronUp,
    ChevronsUpDown,
    CollapseSquare,
    Circle,
    Clipboard,
    Clock,
    Close,
    Code,
    Compose,
    Copy,
    Dash,
    DockBottom,
    DockRight,
    Document,
    Download,
    Ellipse,
    Eraser,
    Expand,
    ExpandSquare,
    Eye,
    FileBook,
    FileJson,
    FileMarkdown,
    FilePdf,
    FilePicture,
    FileText,
    Filter,
    Float,
    FloatBack,
    Folder,
    FolderPlus,
    Forward,
    Gear,
    Globe,
    Graph,
    Group,
    HalfCircle,
    HeightArrows,
    Highlight,
    Info,
    Italic,
    Keyboard,
    Laptop,
    Line,
    Link,
    List,
    ListIndent,
    Lock,
    Menu,
    Minus,
    Moon,
    NoteText,
    OpenSquare,
    Pages,
    PagesAdd,
    Palette,
    PenTip,
    Pencil,
    Picture,
    PictureAdd,
    Pin,
    PinFilled,
    Plus,
    Print,
    Question,
    Readable,
    Rectangle,
    RectangleDashed,
    Redact,
    Redo,
    RichDocument,
    RotateLeft,
    RotateRight,
    Scope,
    Search,
    Sidebar,
    SidebarRight,
    Signature,
    Split,
    Square,
    SquareSlash,
    Stack,
    Strike,
    Sum,
    Sun,
    Table,
    Terminal,
    Text,
    TextBox,
    TextCursor,
    TextLarger,
    TextLines,
    TextSearch,
    TextSmaller,
    TextStyle,
    Trash,
    Typeface,
    Underline,
    Undo,
    Update,
    ViewMode,
    Wand,
    Warning,
    WidthArrows,
    WindowPlus,
    ZoomIn,
    ZoomOut,
}

impl Glyph {
    pub const fn for_kind(kind: DocumentKind) -> Self {
        match kind {
            DocumentKind::Pdf => Self::FilePdf,
            DocumentKind::Markdown => Self::FileMarkdown,
            DocumentKind::Text => Self::FileText,
            DocumentKind::Rtf => Self::RichDocument,
            DocumentKind::Json => Self::FileJson,
            DocumentKind::Epub => Self::FileBook,
            DocumentKind::Image => Self::FilePicture,
            DocumentKind::Graph => Self::Graph,
        }
    }

    pub const fn for_tag(tag: StatusTag) -> Self {
        match tag {
            StatusTag::Todo => Self::Circle,
            StatusTag::Doing => Self::HalfCircle,
            StatusTag::Done => Self::CheckCircle,
        }
    }
}

#[component]
pub fn Icon(
    #[prop(into)] glyph: Signal<Glyph>,
    /// For arrows next to a word.
    #[prop(optional)]
    small: bool,
) -> impl IntoView {
    view! {
        <svg class="icon" class:small=small viewBox="0 0 24 24" aria-hidden="true">
            <path d=move || glyph.get().line() />
            <path class="solid" d=move || glyph.get().solid() />
        </svg>
    }
}
