//! A one-shot OAuth redirect listener on `127.0.0.1` (RFC 8252 §7.3).
//!
//! Providers that only accept a loopback redirect (OpenAI's Sign in with
//! ChatGPT) send the browser to `http://127.0.0.1:<port><path>?code=…`. This
//! module binds that port, answers the first request on `path` with a small
//! "return to Kore" page, and hands the raw query string back. What the query
//! means (state check, code exchange) is policy in `@kore/core`.
//!
//! On iPhone the listener only runs while Kore is in the foreground, which is
//! why the sign-in page opens in an in-app browser sheet there.

use std::collections::HashMap;
use std::io::{BufRead, BufReader, ErrorKind, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::mpsc::{self, Receiver, RecvTimeoutError};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

use crate::error::{AppError, AppResult};

/// How long a listener waits for the browser before giving up.
const WAIT_TIMEOUT: Duration = Duration::from_secs(300);

/// How often the non-blocking listener checks for a connection.
const POLL_INTERVAL: Duration = Duration::from_millis(50);

/// Per-connection read timeout, so a stalled client can't wedge the listener.
const READ_TIMEOUT: Duration = Duration::from_secs(10);

const DONE_PAGE: &str = "<!doctype html><meta charset=utf-8><meta name=viewport \
content=\"width=device-width\"><title>Kore T</title><body style=\"font:16px -apple-system,\
system-ui,sans-serif;display:grid;place-items:center;height:90vh;margin:0\">\
<p>Signed in. You can return to Kore T.</p></body>";

fn pending() -> &'static Mutex<HashMap<u16, Receiver<String>>> {
    static PENDING: OnceLock<Mutex<HashMap<u16, Receiver<String>>>> = OnceLock::new();
    PENDING.get_or_init(|| Mutex::new(HashMap::new()))
}

/// The request target of an HTTP request line (`GET /auth/callback?x HTTP/1.1`).
fn request_target(request_line: &str) -> Option<&str> {
    let mut parts = request_line.split_whitespace();
    (parts.next()? == "GET").then_some(())?;
    parts.next()
}

/// The query string when `target` is `path` (with or without a query).
fn callback_query<'a>(target: &'a str, path: &str) -> Option<&'a str> {
    match target.split_once('?') {
        Some((target_path, query)) if target_path == path => Some(query),
        None if target == path => Some(""),
        _ => None,
    }
}

fn respond(stream: &mut TcpStream, status: &str, body: &str) {
    let response = format!(
        "HTTP/1.1 {status}\r\nContent-Type: text/html; charset=utf-8\r\n\
         Content-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n{body}",
        body.len()
    );
    let _ = stream.write_all(response.as_bytes());
}

/// Serve until one request hits `path` or [`WAIT_TIMEOUT`] passes; every
/// other request (a favicon, a stray probe) gets a 404 and the listener keeps
/// waiting. The listener is non-blocking so an abandoned sign-in frees its
/// port and thread instead of holding them forever.
fn serve(listener: &TcpListener, path: &str) -> Option<String> {
    let deadline = Instant::now() + WAIT_TIMEOUT;
    listener.set_nonblocking(true).ok()?;
    while Instant::now() < deadline {
        let mut stream = match listener.accept() {
            Ok((stream, _)) => stream,
            Err(err) if err.kind() == ErrorKind::WouldBlock => {
                std::thread::sleep(POLL_INTERVAL);
                continue;
            }
            Err(_) => continue,
        };
        let _ = stream.set_nonblocking(false);
        let _ = stream.set_read_timeout(Some(READ_TIMEOUT));
        let mut request_line = String::new();
        if BufReader::new(&stream)
            .read_line(&mut request_line)
            .is_err()
        {
            continue;
        }
        match request_target(&request_line).and_then(|target| callback_query(target, path)) {
            Some(query) => {
                respond(&mut stream, "200 OK", DONE_PAGE);
                return Some(query.to_owned());
            }
            None => respond(&mut stream, "404 Not Found", ""),
        }
    }
    None
}

/// Bind `127.0.0.1:<preferred_port>`, falling back to any free port, and
/// start waiting for the redirect on `path`. Returns the bound port, which
/// the caller puts into its `redirect_uri`.
fn start(preferred_port: u16, path: String) -> AppResult<u16> {
    let listener = TcpListener::bind(("127.0.0.1", preferred_port))
        .or_else(|_| TcpListener::bind(("127.0.0.1", 0)))
        .map_err(|err| AppError::io(format!("could not open the sign-in listener: {err}")))?;
    let port = listener.local_addr()?.port();
    let (sender, receiver) = mpsc::channel();
    pending()
        .lock()
        .map_err(|_| AppError::io("sign-in listener state poisoned"))?
        .insert(port, receiver);
    std::thread::spawn(move || {
        if let Some(query) = serve(&listener, &path) {
            let _ = sender.send(query);
        }
    });
    Ok(port)
}

/// Block until the listener on `port` receives its redirect.
fn wait(port: u16) -> AppResult<String> {
    let receiver = pending()
        .lock()
        .map_err(|_| AppError::io("sign-in listener state poisoned"))?
        .remove(&port)
        .ok_or_else(|| AppError::io(format!("no sign-in listener on port {port}")))?;
    match receiver.recv_timeout(WAIT_TIMEOUT + READ_TIMEOUT) {
        Ok(query) => Ok(query),
        Err(RecvTimeoutError::Timeout) => Err(AppError::io("sign-in timed out")),
        Err(RecvTimeoutError::Disconnected) => Err(AppError::io("sign-in listener stopped")),
    }
}

/// Command: open a one-shot loopback listener for an OAuth redirect.
#[tauri::command]
pub async fn oauth_loopback_start(preferred_port: u16, path: String) -> AppResult<u16> {
    start(preferred_port, path)
}

/// Command: the redirect's raw query string, once the browser lands on it.
#[tauri::command]
pub async fn oauth_loopback_wait(port: u16) -> AppResult<String> {
    tauri::async_runtime::spawn_blocking(move || wait(port))
        .await
        .map_err(|err| AppError::io(err.to_string()))?
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Read;

    fn get(port: u16, target: &str) -> String {
        let mut stream = TcpStream::connect(("127.0.0.1", port)).unwrap();
        write!(stream, "GET {target} HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n").unwrap();
        let mut response = String::new();
        stream.read_to_string(&mut response).unwrap();
        response
    }

    #[test]
    fn hands_back_the_callback_query_and_ignores_other_paths() {
        let port = start(0, "/auth/callback".into()).unwrap();
        assert!(get(port, "/favicon.ico").starts_with("HTTP/1.1 404"));
        let page = get(port, "/auth/callback?code=abc&state=xyz");
        assert!(page.starts_with("HTTP/1.1 200"));
        assert_eq!(wait(port).unwrap(), "code=abc&state=xyz");
    }

    #[test]
    fn parses_only_get_request_lines() {
        assert_eq!(request_target("GET /a?b HTTP/1.1\r\n"), Some("/a?b"));
        assert_eq!(request_target("POST /a HTTP/1.1"), None);
        assert_eq!(callback_query("/auth/callback", "/auth/callback"), Some(""));
        assert_eq!(callback_query("/auth/callbackx?a", "/auth/callback"), None);
    }
}
