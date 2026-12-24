//! The lists of fonts and colours.

use crate::{Color, Font};

/// `{\f0\fswiss\fcharset0 Helvetica;}`
#[derive(Default)]
pub struct FontTable {
    number: Option<i32>,
    class: String,
    charset: i32,
    name: String,
}

impl FontTable {
    pub fn word(&mut self, name: &str, number: Option<i32>) {
        match (name, number) {
            ("f", Some(number)) => *self = Self { number: Some(number), ..Self::default() },
            ("fnil" | "froman" | "fswiss" | "fmodern" | "fscript" | "fdecor" | "ftech" | "fbidi", _) => {
                name.clone_into(&mut self.class);
            }
            ("fcharset", Some(number)) => self.charset = number,
            _ => {}
        }
    }

    pub fn name(&mut self, letters: &str, fonts: &mut Vec<Font>) {
        for (index, part) in letters.split(';').enumerate() {
            if index > 0 {
                self.end(fonts);
            }
            self.name.push_str(part);
        }
    }

    /// The font is complete.
    pub fn end(&mut self, fonts: &mut Vec<Font>) {
        let Self { number, class, charset, name } = std::mem::take(self);
        let name = name.trim();
        if let Some(number) = number.filter(|_| !name.is_empty()) {
            let class = if class.is_empty() { "fnil".to_owned() } else { class };
            fonts.push(Font { number, class, charset, name: name.to_owned() });
        }
    }
}

/// `\red255\green0\blue0;`
#[derive(Default)]
pub struct ColorTable {
    parts: [Option<u8>; 3],
}

impl ColorTable {
    pub fn word(&mut self, name: &str, number: Option<i32>) {
        let part = match name {
            "red" => 0,
            "green" => 1,
            "blue" => 2,
            _ => return,
        };
        self.parts[part] = Some(number.unwrap_or(0).clamp(0, 255) as u8);
    }

    pub fn text(&mut self, letters: &str, colors: &mut Vec<Option<Color>>) {
        for _ in letters.matches(';') {
            let parts = std::mem::take(&mut self.parts);
            let color = Color(parts[0].unwrap_or(0), parts[1].unwrap_or(0), parts[2].unwrap_or(0));
            colors.push(parts.iter().any(Option::is_some).then_some(color));
        }
    }
}
