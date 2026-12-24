use graph::Node;
use model::document::DocumentKind;

type Rgb = (u8, u8, u8);

/// The colours of the original, for a light and a dark page.
pub struct Colors {
    pub is_dark: bool,
    /// The page behind the graph.
    pub paper: String,
    pub dot: Rgb,
    /// The current note, the one under the pointer, and what was found.
    pub accent: Rgb,
    /// Pictures, PDFs and books.
    pub attachment: Rgb,
    pub link: Rgb,
    pub name: Rgb,
}

impl Colors {
    pub fn new(is_dark: bool, paper: String) -> Self {
        if is_dark {
            Self {
                is_dark,
                paper,
                dot: (139, 143, 232),
                accent: (212, 175, 55),
                attachment: (196, 139, 99),
                link: (124, 128, 166),
                name: (255, 255, 255),
            }
        } else {
            Self {
                is_dark,
                paper,
                dot: (78, 82, 163),
                accent: (184, 146, 30),
                attachment: (154, 99, 60),
                link: (118, 122, 153),
                name: (31, 31, 41),
            }
        }
    }

    pub fn of(&self, node: &Node) -> Rgb {
        if node.is_missing || node.kind == DocumentKind::Markdown { self.dot } else { self.attachment }
    }
}

pub fn css((red, green, blue): Rgb) -> String {
    format!("rgb({red} {green} {blue})")
}

/// `share` of the way from one colour to another.
pub fn between(from: Rgb, to: Rgb, share: f64) -> Rgb {
    let mix = |from: u8, to: u8| (f64::from(from) + (f64::from(to) - f64::from(from)) * share).round() as u8;
    (mix(from.0, to.0), mix(from.1, to.1), mix(from.2, to.2))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn colours_blend() {
        assert_eq!(between((0, 100, 200), (100, 0, 200), 0.5), (50, 50, 200));
        assert_eq!(css((1, 2, 3)), "rgb(1 2 3)");
    }
}
