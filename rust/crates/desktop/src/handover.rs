//! There is one window per user. Starting the app again talks to it instead of opening another,
//! because two servers would overwrite each other's changes.

use serde::Serialize;
use server::instance::Instance;
use std::{
    path::{Path, PathBuf},
    time::Duration,
};

/// The app may have crashed and left its file behind, so there may be no answer.
const PATIENCE: Duration = Duration::from_secs(2);

#[derive(Serialize)]
struct Open<'a> {
    paths: &'a [PathBuf],
}

/// Whether an app was running and has taken over.
pub fn to_running_app(data: &Path, paths: &[PathBuf]) -> bool {
    let Some(Instance { port, token }) = Instance::find(data) else { return false };
    let agent: ureq::Agent = ureq::Agent::config_builder()
        .timeout_connect(Some(PATIENCE))
        // An answer that says no is still a sign of life. The window reports what went wrong.
        .http_status_as_error(false)
        // Never through a proxy: the token must not leave this computer.
        .proxy(None)
        .build()
        .into();
    let request =
        agent.post(format!("http://127.0.0.1:{port}/api/open")).header("Authorization", format!("Bearer {token}"));
    // Another program may have been given the port since. It would not know the token.
    request.send_json(Open { paths }).is_ok_and(|answer| answer.status() != 401 && answer.status() != 404)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{
        io::{Read, Write},
        net::TcpListener,
    };

    /// Answers one request and returns it.
    fn listen(status: &'static str) -> (u16, std::thread::JoinHandle<String>) {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let answer = std::thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let mut request = Vec::new();
            let mut buffer = [0; 1024];
            while !request.ends_with(b"}") && !request.ends_with(b"}\n") {
                let count = stream.read(&mut buffer).unwrap();
                request.extend_from_slice(&buffer[..count]);
            }
            write!(stream, "HTTP/1.1 {status}\r\ncontent-length: 0\r\n\r\n").unwrap();
            String::from_utf8(request).unwrap()
        });
        (port, answer)
    }

    #[test]
    fn a_running_app_gets_the_documents() {
        let data = tempfile::tempdir().unwrap();
        let (port, request) = listen("200 OK");
        Instance { port, token: "secret".into() }.publish(data.path()).unwrap();
        assert!(to_running_app(data.path(), &["/a/b.pdf".into()]));
        let request = request.join().unwrap();
        let (headers, body) = request.split_once("\r\n\r\n").unwrap();
        assert!(headers.contains("Bearer secret"), "{headers}");
        assert_eq!(serde_json::from_str::<serde_json::Value>(body).unwrap()["paths"][0], "/a/b.pdf");
    }

    #[test]
    fn a_stranger_on_the_port_does_not_count() {
        let data = tempfile::tempdir().unwrap();
        assert!(!to_running_app(data.path(), &[]), "nothing is running");
        let (port, _request) = listen("404 Not Found");
        Instance { port, token: "secret".into() }.publish(data.path()).unwrap();
        assert!(!to_running_app(data.path(), &[]));
        assert!(!to_running_app(data.path(), &[]), "nobody listens any more");
    }
}
