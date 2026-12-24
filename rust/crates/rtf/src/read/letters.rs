//! Letters that are only given as numbers. Which ones they are depends on the font, and on the computer
//! that wrote the file.

/// The table of a font, by the number that the list of fonts has for it.
pub fn table_of(charset: i32, usual: i32) -> i32 {
    match charset {
        77 => 10000,
        128 => 932,
        129 => 949,
        134 => 936,
        136 => 950,
        161 => 1253,
        162 => 1254,
        163 => 1258,
        177 => 1255,
        178 => 1256,
        186 => 1257,
        204 => 1251,
        222 => 874,
        238 => 1250,
        0 => 1252,
        _ => usual,
    }
}

/// The name that browsers and `encoding_rs` have for a table.
const fn label(table: i32) -> &'static str {
    match table {
        874 => "windows-874",
        932 => "shift_jis",
        936 => "gbk",
        949 => "euc-kr",
        950 => "big5",
        1250 => "windows-1250",
        1251 => "windows-1251",
        1253 => "windows-1253",
        1254 => "windows-1254",
        1255 => "windows-1255",
        1256 => "windows-1256",
        1257 => "windows-1257",
        1258 => "windows-1258",
        10000 => "macintosh",
        65001 => "utf-8",
        _ => "windows-1252",
    }
}

#[cfg(not(target_arch = "wasm32"))]
pub fn decode(bytes: &[u8], table: i32) -> String {
    let encoding = encoding_rs::Encoding::for_label(label(table).as_bytes()).unwrap_or(encoding_rs::WINDOWS_1252);
    encoding.decode_without_bom_handling(bytes).0.into_owned()
}

#[cfg(target_arch = "wasm32")]
pub fn decode(bytes: &[u8], table: i32) -> String {
    let decoder = web_sys::TextDecoder::new_with_label(label(table));
    decoder.and_then(|decoder| decoder.decode_with_u8_array(bytes)).unwrap_or_default()
}

/// The signs in front of lists come from fonts that have pictures in place of letters.
pub fn picture(byte: u8, font: &str) -> Option<char> {
    let found = match (font, byte) {
        ("Symbol", 0xb7) => '•',
        ("Wingdings", 0x6c) => '●',
        ("Wingdings", 0x6e) => '■',
        ("Wingdings", 0x71) => '❑',
        ("Wingdings", 0x76) => '❖',
        ("Wingdings", 0x9f) => '•',
        ("Wingdings", 0xa7) => '▪',
        ("Wingdings", 0xa8) => '◻',
        ("Wingdings", 0xd8) => '➢',
        ("Wingdings", 0xe0) => '→',
        ("Wingdings", 0xfc) => '✓',
        _ => return None,
    };
    Some(found)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn numbers_mean_other_letters_in_other_tables() {
        assert_eq!(decode(b"\xe4\x80", 1252), "ä€");
        assert_eq!(decode(b"\x8a", 10000), "ä");
        assert_eq!(decode(b"\xcf\xf0", table_of(204, 1252)), "Пр");
        assert_eq!(decode(b"\x93\xfa\x96\x7b", table_of(128, 1252)), "日本");
        assert_eq!(table_of(1, 1250), 1250);
    }
}
