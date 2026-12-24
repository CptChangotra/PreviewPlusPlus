//! What windows show, and what others can ask for.

use serde::{Deserialize, Serialize};
use uuid::Uuid;

/// What a new window begins with. It is told in the address of the page.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Start {
    /// Offers the workspaces, and opens the last one after a few seconds. The settings can switch that off.
    #[default]
    Welcome,
    /// An empty window without a workspace.
    Solo,
    /// An empty window that offers the tour.
    Tour,
    /// A workspace, a group or a Solo window.
    Place(Uuid),
    /// The files of this Solo window also belong to a workspace, so the user may want that instead.
    Choose(Uuid),
    /// A document in a small window of its own (Picture in Picture).
    Floating(Uuid),
}

impl Start {
    /// The part of the address after the question mark, empty for the usual start.
    pub fn query(self) -> String {
        match self {
            Self::Welcome => String::new(),
            Self::Solo => "solo".into(),
            Self::Tour => "tour".into(),
            Self::Place(id) => format!("place={id}"),
            Self::Choose(id) => format!("choose={id}"),
            Self::Floating(id) => format!("floating={id}"),
        }
    }

    pub fn parse(query: &str) -> Self {
        let id = |value: &str| value.parse().ok();
        let mut starts = query.trim_start_matches('?').split('&').filter_map(|part| match part.split_once('=') {
            None if part == "solo" => Some(Self::Solo),
            None if part == "tour" => Some(Self::Tour),
            Some(("place", value)) => id(value).map(Self::Place),
            Some(("choose", value)) => id(value).map(Self::Choose),
            Some(("floating", value)) => id(value).map(Self::Floating),
            _ => None,
        });
        starts.next_back().unwrap_or_default()
    }

    pub const fn place(self) -> Option<Uuid> {
        match self {
            Self::Place(id) | Self::Choose(id) => Some(id),
            Self::Welcome | Self::Solo | Self::Tour | Self::Floating(_) => None,
        }
    }
}

/// What the command line, a file manager or a link asks for (Swift: CLICommand, DeepLinkTarget).
/// All paths are absolute.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "wish", rename_all = "snake_case")]
pub enum Wish {
    /// One more window, as if the app had just been started.
    Window,
    Files {
        paths: Vec<String>,
    },
    Folder {
        path: String,
        /// Leaves no workspace behind.
        #[serde(default)]
        temporary: bool,
    },
    /// A workspace or group that exists already.
    Place {
        id: Uuid,
        /// Even if a window shows it.
        #[serde(default)]
        new_window: bool,
    },
    /// Makes a group.
    Group {
        files: Vec<String>,
        /// The name of the workspace it belongs to.
        workspace: Option<String>,
        #[serde(default)]
        temporary: bool,
    },
    /// Asks what the new PDF should look like.
    NewPdf {
        folder: String,
        name: String,
    },
}

impl Wish {
    /// `previewplusplus://open-workspace?id=…&newWindow=1`, or the same with `open-group`.
    pub fn from_link(link: &str) -> Option<Self> {
        let (scheme, rest) = link.split_once(':')?;
        let (route, query) = rest.split_once('?')?;
        let route = route.trim_matches('/').to_lowercase();
        let is_known = ["open-workspace", "workspace", "open-group", "group"].contains(&route.as_str());
        if !scheme.eq_ignore_ascii_case(LINK_SCHEME) || !is_known {
            return None;
        }
        let value = |name| query.split('&').filter_map(|pair| pair.split_once('=')).find(|(key, _)| *key == name);
        let new_window =
            value("newWindow").is_some_and(|(_, value)| value == "1" || value.eq_ignore_ascii_case("true"));
        Some(Self::Place { id: value("id")?.1.parse().ok()?, new_window })
    }
}

/// The macOS app listens to the same links.
pub const LINK_SCHEME: &str = "previewplusplus";

/// What "Reopen Closed Window" brings back.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ClosedWindow {
    pub place: Uuid,
    pub title: String,
    /// In seconds since 1970.
    pub closed: i64,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn addresses_can_be_read_back() {
        let id = Uuid::new_v4();
        for start in
            [Start::Welcome, Start::Solo, Start::Tour, Start::Place(id), Start::Choose(id), Start::Floating(id)]
        {
            assert_eq!(Start::parse(&format!("?window=x&{}", start.query())), start);
        }
        assert_eq!(Start::parse("?place=nonsense"), Start::Welcome);
    }

    #[test]
    fn links_lead_to_workspaces_and_groups() {
        let id = Uuid::new_v4();
        let link = |rest: &str| Wish::from_link(&format!("previewplusplus:{rest}"));
        assert_eq!(link(&format!("//open-workspace?id={id}")), Some(Wish::Place { id, new_window: false }));
        assert_eq!(link(&format!("///group/?newWindow=true&id={id}")), Some(Wish::Place { id, new_window: true }));
        for wrong in ["//open-workspace", "//open-workspace?id=7", "//delete?id="] {
            assert_eq!(link(wrong), None, "{wrong}");
        }
        assert_eq!(Wish::from_link(&format!("https://open-group?id={id}")), None);
    }
}
