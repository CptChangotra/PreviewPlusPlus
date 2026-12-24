//! Puts the pictures, fonts and styles of a chapter into the chapter itself.
//!
//! Swift: BookFiles in EPUBFilePreview.swift hands them over one by one.

use crate::{
    Result,
    archive::{Archive, resolve},
};
use base64::{Engine, engine::general_purpose::STANDARD};
use quick_xml::{
    Reader, Writer,
    events::{BytesEnd, BytesStart, BytesText, Event},
};
use std::collections::HashMap;

/// Pictures beyond this are left out, so that a preview stays quick.
const MOST_BYTES: usize = 32 * 1024 * 1024;

pub fn chapter(archive: &mut Archive, href: &str, style: &str) -> Result<Vec<u8>> {
    let bytes = archive.read(href)?;
    let text = String::from_utf8_lossy(&bytes);
    let mut parts = Parts { archive, known: HashMap::new(), left: MOST_BYTES };
    // A chapter that is no proper XML stays as it is, without its pictures.
    Ok(rewritten(&mut parts, text.trim_start_matches('\u{FEFF}'), href, style).unwrap_or_else(|| bytes.clone()))
}

fn rewritten(parts: &mut Parts<'_>, text: &str, base: &str, style: &str) -> Option<Vec<u8>> {
    let mut reader = Reader::from_str(text);
    reader.config_mut().allow_dangling_amp = true;
    let mut writer = Writer::new(Vec::with_capacity(text.len()));
    let mut style = Some(style);
    let mut in_script = 0usize;
    loop {
        let event = reader.read_event().ok()?;
        match event {
            Event::Eof => return Some(writer.into_inner()),
            Event::Start(tag) if is(&tag, "script") => in_script += 1,
            Event::End(tag) if tag.local_name().as_ref().eq_ignore_ascii_case("script") => {
                in_script = in_script.saturating_sub(1);
            }
            Event::Empty(tag) if is(&tag, "script") => {}
            _ if in_script > 0 => {}
            Event::Start(tag) => {
                // Without a head, it comes right before the text.
                if is(&tag, "body") {
                    add_style(&mut writer, &mut style)?;
                }
                writer.write_event(Event::Start(parts.with_files(&tag, base))).ok()?;
            }
            Event::Empty(tag) => match parts.style_of(&tag, base) {
                Some(css) => write_style(&mut writer, &css)?,
                None => writer.write_event(Event::Empty(parts.with_files(&tag, base))).ok()?,
            },
            Event::End(tag) => {
                if tag.local_name().as_ref().eq_ignore_ascii_case("head") {
                    add_style(&mut writer, &mut style)?;
                }
                writer.write_event(Event::End(tag)).ok()?;
            }
            other => writer.write_event(other).ok()?,
        }
    }
}

fn is(tag: &BytesStart<'_>, name: &str) -> bool {
    tag.local_name().as_ref().eq_ignore_ascii_case(name)
}

fn add_style(writer: &mut Writer<Vec<u8>>, style: &mut Option<&str>) -> Option<()> {
    style.take().map_or(Some(()), |style| write_style(writer, style))
}

fn write_style(writer: &mut Writer<Vec<u8>>, css: &str) -> Option<()> {
    writer.write_event(Event::Start(BytesStart::new("style"))).ok()?;
    writer.write_event(Event::Text(BytesText::new(css))).ok()?;
    writer.write_event(Event::End(BytesEnd::new("style"))).ok()
}

struct Parts<'a> {
    archive: &'a mut Archive,
    /// The same picture is often on a page many times.
    known: HashMap<String, String>,
    left: usize,
}

impl Parts<'_> {
    /// The content of a style sheet that `tag` links to.
    fn style_of(&mut self, tag: &BytesStart<'_>, base: &str) -> Option<String> {
        let get = |name: &str| tag.try_get_attribute(name).ok().flatten().map(|found| found.value.into_owned());
        if !is(tag, "link") || !get("rel")?.to_lowercase().split_whitespace().any(|rel| rel == "stylesheet") {
            return None;
        }
        let path = resolve(base, &get("href")?)?;
        let css = String::from_utf8_lossy(&self.archive.read(&path).ok()?).into_owned();
        Some(self.with_files_in_style(&css, &path))
    }

    fn with_files<'t>(&mut self, tag: &BytesStart<'t>, base: &str) -> BytesStart<'t> {
        if is(tag, "a") || is(tag, "area") {
            return without_way_out(tag, base);
        }
        // Only these are loaded.
        if !["img", "image", "source", "video", "audio"].iter().any(|name| is(tag, name)) {
            return tag.clone();
        }
        let mut new = BytesStart::new(tag.name().as_ref().to_owned());
        for attribute in tag.attributes().with_checks(false).flatten() {
            let key = attribute.key.as_ref();
            let is_address = matches!(key.rsplit(':').next(), Some("src" | "href" | "poster"));
            match is_address.then(|| self.address(base, &attribute.value)).flatten() {
                Some(address) => new.push_attribute((key, address.as_str())),
                None if key == "srcset" => {}
                None => new.push_attribute(attribute),
            }
        }
        new
    }

    /// `url(…)` in a style sheet, mostly for fonts.
    fn with_files_in_style(&mut self, css: &str, base: &str) -> String {
        let mut parts = css.split("url(");
        let mut new = parts.next().unwrap_or_default().to_owned();
        for part in parts {
            let (address, rest) = part.split_once(')').unwrap_or((part, ""));
            let plain = address.trim().trim_matches(['"', '\'']);
            let address = self.address(base, plain).unwrap_or_else(|| plain.to_owned());
            new.push_str(&format!("url(\"{address}\"){rest}"));
        }
        new
    }

    fn address(&mut self, base: &str, href: &str) -> Option<String> {
        if href.starts_with("data:") || href.contains("://") {
            return None;
        }
        let path = resolve(base, href)?;
        if let Some(known) = self.known.get(&path) {
            return Some(known.clone());
        }
        let bytes = self.archive.read(&path).ok().filter(|bytes| bytes.len() <= self.left)?;
        self.left -= bytes.len();
        let address = format!("data:{};base64,{}", content_type(&path), STANDARD.encode(bytes));
        self.known.insert(path, address.clone());
        Some(address)
    }
}

/// Links only lead to other places in the same chapter.
fn without_way_out<'t>(tag: &BytesStart<'t>, base: &str) -> BytesStart<'t> {
    let mut new = BytesStart::new(tag.name().as_ref().to_owned());
    for attribute in tag.attributes().with_checks(false).flatten() {
        if attribute.key.local_name().as_ref() != "href" {
            new.push_attribute(attribute);
            continue;
        }
        let place = attribute.value.split_once('#').filter(|(file, _)| {
            file.is_empty() || (!file.contains(':') && resolve(base, file).as_deref() == Some(base))
        });
        if let Some((_, place)) = place {
            new.push_attribute(("href", format!("#{place}").as_str()));
        }
    }
    new
}

fn content_type(path: &str) -> &'static str {
    match path.rsplit('.').next().unwrap_or_default().to_lowercase().as_str() {
        "jpg" | "jpeg" => "image/jpeg",
        "png" => "image/png",
        "gif" => "image/gif",
        "webp" => "image/webp",
        "svg" => "image/svg+xml",
        "ttf" => "font/ttf",
        "otf" => "font/otf",
        "woff" => "font/woff",
        "woff2" => "font/woff2",
        _ => "application/octet-stream",
    }
}
