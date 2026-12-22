//! Where a request comes from, judged by its headers.

use axum::http::{HeaderMap, HeaderName, header};

/// Whether the server was addressed by a name that always means "this computer".
pub fn is_local(headers: &HeaderMap) -> bool {
    let Some(host) = text(headers, header::HOST) else { return false };
    let name = match host.rsplit_once(':') {
        Some((name, port)) if port.chars().all(|c| c.is_ascii_digit()) => name,
        _ => host,
    };
    matches!(name, "localhost" | "127.0.0.1" | "[::1]")
}

/// Whether a page of this very server made the request. Programs send no `Origin` and are not browsers.
pub fn is_same_site(headers: &HeaderMap) -> bool {
    match text(headers, header::ORIGIN) {
        None => !headers.contains_key(header::ORIGIN),
        Some(origin) => {
            let origin_host = origin.split_once("://").map(|(_, host)| host);
            origin_host.is_some() && origin_host == text(headers, header::HOST)
        }
    }
}

fn text(headers: &HeaderMap, name: HeaderName) -> Option<&str> {
    headers.get(name)?.to_str().ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn headers(pairs: &[(HeaderName, &str)]) -> HeaderMap {
        pairs.iter().map(|(name, value)| (name.clone(), value.parse().unwrap())).collect()
    }

    #[test]
    fn recognises_local_names() {
        for host in ["localhost", "localhost:8080", "127.0.0.1:1", "[::1]:8080"] {
            assert!(is_local(&headers(&[(header::HOST, host)])), "{host}");
        }
        for host in ["evil.example", "localhost.evil.example", "192.168.0.4:8080", "127.0.0.1.evil.example"] {
            assert!(!is_local(&headers(&[(header::HOST, host)])), "{host}");
        }
    }

    #[test]
    fn recognises_other_websites() {
        let from = |origin| headers(&[(header::HOST, "localhost:8080"), (header::ORIGIN, origin)]);
        assert!(is_same_site(&from("http://localhost:8080")));
        assert!(!is_same_site(&from("http://localhost:3000")));
        assert!(!is_same_site(&from("null")));
        assert!(is_same_site(&headers(&[(header::HOST, "localhost:8080")])));
    }
}
