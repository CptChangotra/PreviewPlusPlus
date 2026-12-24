/// The default colour, one of the 256 palette entries, or 24-bit RGB.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
pub enum Color {
    #[default]
    Standard,
    Palette(u8),
    Rgb(u8, u8, u8),
}

impl Color {
    /// The RGB of a 24-bit colour, or of the fixed part (16 and up) of the 256-colour palette.
    pub const fn fixed_rgb(self) -> Option<(u8, u8, u8)> {
        match self {
            Self::Rgb(r, g, b) => Some((r, g, b)),
            Self::Palette(index @ 232..) => {
                let level = 8 + (index - 232) * 10;
                Some((level, level, level))
            }
            Self::Palette(index @ 16..) => {
                const STEPS: [u8; 6] = [0, 95, 135, 175, 215, 255];
                let cube = (index - 16) as usize;
                Some((STEPS[cube / 36], STEPS[cube / 6 % 6], STEPS[cube % 6]))
            }
            Self::Standard | Self::Palette(_) => None,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_fixed_part_of_the_palette() {
        assert_eq!(Color::Palette(1).fixed_rgb(), None, "the theme decides");
        assert_eq!(Color::Palette(16).fixed_rgb(), Some((0, 0, 0)));
        assert_eq!(Color::Palette(208).fixed_rgb(), Some((255, 135, 0)));
        assert_eq!(Color::Palette(255).fixed_rgb(), Some((238, 238, 238)));
    }
}
