//! "Open on your phone": an optional second web server on the local network.
//!
//! Off by default. When it is on, a phone on the same Wi-Fi opens
//! http://<computer-ip>:<port>, types the 6-digit PIN shown in Settings, and can
//! play the music and videos in the DotBase folder or control playback on the computer.
//!
//! Security: every request except the login page needs a session cookie that is
//! only handed out for the right PIN; wrong PINs lock the address out for a minute
//! after five tries; files are only served from the library and DotBase's own folders.

use crate::{
    library,
    nowplaying::NowPlaying,
    server::{self, percent_decode},
    util::{err, random_hex, Res},
    Core,
};
use base64::Engine;
use serde_json::{json, Value};
use std::{
    collections::{HashMap, HashSet},
    io::{self, BufRead, BufReader, Read, Write},
    net::{IpAddr, SocketAddr, TcpListener, TcpStream, UdpSocket},
    path::PathBuf,
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, Mutex,
    },
    thread,
    time::{Duration, Instant},
};
use tauri::{AppHandle, Emitter, Manager};

const PAGE: &str = include_str!("remote.html");
const PLAYABLE: &[&str] = &[".mp4", ".m4v", ".webm", ".mov", ".mp3", ".m4a", ".aac", ".flac", ".wav", ".ogg", ".opus"];

#[derive(Default)]
pub struct Lan {
    stop: Mutex<Option<Arc<AtomicBool>>>,
    port: Mutex<u16>,
}

struct Shared {
    app: AppHandle,
    pin: String,
    sessions: Mutex<HashSet<String>>,
    failures: Mutex<HashMap<IpAddr, (u32, Instant)>>,
}

impl Lan {
    pub fn running(&self) -> Option<u16> {
        let on = self.stop.lock().ok()?.is_some();
        on.then(|| self.port.lock().map(|p| *p).unwrap_or(0))
    }

    pub fn stop(&self) {
        if let Ok(mut s) = self.stop.lock() {
            if let Some(flag) = s.take() {
                flag.store(true, Ordering::SeqCst);
            }
        }
    }

    pub fn start(&self, app: AppHandle, port: u16, pin: String) -> Res<()> {
        self.stop();
        let listener = TcpListener::bind(("0.0.0.0", port)).map_err(|e| {
            if e.kind() == io::ErrorKind::AddrInUse {
                format!("Port {port} is already in use. Pick another one.")
            } else {
                err(e)
            }
        })?;
        listener.set_nonblocking(true).map_err(err)?;
        let flag = Arc::new(AtomicBool::new(false));
        let shared = Arc::new(Shared {
            app,
            pin,
            sessions: Mutex::new(HashSet::new()),
            failures: Mutex::new(HashMap::new()),
        });
        let stop = Arc::clone(&flag);
        thread::Builder::new()
            .name("dotbase-lan".into())
            .spawn(move || {
                while !stop.load(Ordering::SeqCst) {
                    match listener.accept() {
                        Ok((stream, addr)) => {
                            let shared = Arc::clone(&shared);
                            thread::spawn(move || {
                                let _ = stream.set_nonblocking(false);
                                let _ = handle(stream, addr, &shared);
                            });
                        }
                        Err(e) if e.kind() == io::ErrorKind::WouldBlock => thread::sleep(Duration::from_millis(150)),
                        Err(_) => thread::sleep(Duration::from_millis(500)),
                    }
                }
            })
            .map_err(err)?;
        *self.stop.lock().map_err(err)? = Some(flag);
        *self.port.lock().map_err(err)? = port;
        Ok(())
    }
}

/// The address other devices on the network can reach. Connecting a UDP socket
/// sends nothing; it only makes the system pick the outgoing interface.
pub fn local_ip() -> String {
    UdpSocket::bind("0.0.0.0:0")
        .and_then(|s| {
            s.connect("192.168.1.1:9")?;
            s.local_addr()
        })
        .map(|a| a.ip().to_string())
        .unwrap_or_else(|_| "127.0.0.1".into())
}

pub fn qr_svg(text: &str) -> String {
    use qrcode::{render::svg, QrCode};
    QrCode::new(text.as_bytes())
        .map(|code| {
            code.render::<svg::Color>()
                .min_dimensions(180, 180)
                .dark_color(svg::Color("#0b0d14"))
                .light_color(svg::Color("#ffffff"))
                .build()
        })
        .unwrap_or_default()
}

pub fn new_pin() -> Res<String> {
    let hex = random_hex(8)?;
    let n = u64::from_str_radix(&hex, 16).map_err(err)? % 1_000_000;
    Ok(format!("{n:06}"))
}

struct Request {
    method: String,
    target: String,
    range: Option<String>,
    cookie: String,
    body: Vec<u8>,
}

fn read_request(stream: &TcpStream) -> io::Result<Request> {
    stream.set_read_timeout(Some(Duration::from_secs(15)))?;
    let mut reader = BufReader::new(stream.try_clone()?.take(24 * 1024));
    let mut line = String::new();
    reader.read_line(&mut line)?;
    let mut parts = line.split_whitespace();
    let method = parts.next().unwrap_or("").to_string();
    let target = parts.next().unwrap_or("").to_string();
    let (mut range, mut cookie, mut length) = (None, String::new(), 0usize);
    loop {
        let mut h = String::new();
        if reader.read_line(&mut h)? == 0 || h == "\r\n" || h == "\n" {
            break;
        }
        if let Some((k, v)) = h.split_once(':') {
            match k.trim().to_ascii_lowercase().as_str() {
                "range" => range = Some(v.trim().to_string()),
                "cookie" => cookie = v.trim().to_string(),
                "content-length" => length = v.trim().parse().unwrap_or(0),
                _ => {}
            }
        }
    }
    let mut body = vec![0u8; length.min(4096)];
    reader.read_exact(&mut body)?;
    Ok(Request { method, target, range, cookie, body })
}

fn send(out: &mut TcpStream, status: &str, kind: &str, body: &[u8], extra: &str) -> io::Result<()> {
    write!(
        out,
        "HTTP/1.1 {status}\r\nContent-Type: {kind}\r\nContent-Length: {}\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\n{extra}Connection: close\r\n\r\n",
        body.len()
    )?;
    out.write_all(body)
}

fn send_json(out: &mut TcpStream, value: &Value) -> io::Result<()> {
    send(out, "200 OK", "application/json", value.to_string().as_bytes(), "")
}

fn session_of(cookie: &str) -> Option<&str> {
    cookie
        .split(';')
        .filter_map(|c| c.trim().split_once('='))
        .find(|(k, _)| *k == "dbs")
        .map(|(_, v)| v)
}

/// Constant-time compare, so the PIN cannot be guessed from response timing.
fn same(a: &str, b: &str) -> bool {
    a.len() == b.len() && a.bytes().zip(b.bytes()).fold(0u8, |acc, (x, y)| acc | (x ^ y)) == 0
}

fn id_of(path: &str) -> String {
    base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(path.as_bytes())
}

fn path_of(id: &str) -> Option<PathBuf> {
    let bytes = base64::engine::general_purpose::URL_SAFE_NO_PAD.decode(id).ok()?;
    Some(PathBuf::from(String::from_utf8(bytes).ok()?))
}

fn handle(mut out: TcpStream, addr: SocketAddr, shared: &Shared) -> io::Result<()> {
    let req = read_request(&out)?;
    let path = req.target.split(['?', '#']).next().unwrap_or("").to_string();

    if req.method == "GET" && (path == "/" || path == "/index.html") {
        let csp = "Content-Security-Policy: default-src 'self'; img-src 'self' data:; media-src 'self'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; frame-ancestors 'none'\r\n";
        return send(&mut out, "200 OK", "text/html; charset=utf-8", PAGE.as_bytes(), csp);
    }
    if req.method == "POST" && path == "/api/login" {
        return login(&mut out, addr, shared, &req.body);
    }

    let authed = session_of(&req.cookie)
        .map(|s| shared.sessions.lock().map(|set| set.contains(s)).unwrap_or(false))
        .unwrap_or(false);
    if !authed {
        return send(&mut out, "401 Unauthorized", "application/json", b"{\"error\":\"login\"}", "");
    }

    match (req.method.as_str(), path.as_str()) {
        ("GET", "/api/lib") => send_json(&mut out, &library_json(&shared.app)),
        ("GET", "/api/now") => {
            let np = shared.app.state::<NowPlaying>();
            let now = np.last.lock().ok().and_then(|t| t.clone());
            let value = match now {
                Some(t) => json!({
                    "title": t.title, "artist": t.artist, "album": t.album, "kind": t.kind,
                    "playing": t.playing, "position": t.position, "duration": t.duration,
                    "cover": if t.cover.is_empty() { Value::Null } else { json!(id_of(&t.cover)) },
                }),
                None => Value::Null,
            };
            send_json(&mut out, &json!({ "now": value }))
        }
        ("POST", "/api/cmd") => {
            let body: Value = serde_json::from_slice(&req.body).unwrap_or(Value::Null);
            let cmd = body["cmd"].as_str().unwrap_or("");
            if matches!(cmd, "toggle" | "next" | "prev" | "play" | "pause") {
                let _ = shared.app.emit("media-key", cmd);
            }
            send_json(&mut out, &json!({ "ok": true }))
        }
        ("POST", "/api/logout") => {
            if let (Some(s), Ok(mut set)) = (session_of(&req.cookie), shared.sessions.lock()) {
                set.remove(s);
            }
            send(&mut out, "200 OK", "application/json", b"{}", "Set-Cookie: dbs=; Max-Age=0; Path=/\r\n")
        }
        ("GET" | "HEAD", p) if p.starts_with("/m/") => {
            let Some(file) = path_of(&percent_decode(&p[3..])) else {
                return server::simple(&mut out, "404 Not Found");
            };
            let roots = &shared.app.state::<Core>().roots;
            if !server::allowed(&file, roots) {
                return server::simple(&mut out, "403 Forbidden");
            }
            server::serve_file(&mut out, &file, req.range.as_deref(), req.method == "HEAD")
        }
        _ => server::simple(&mut out, "404 Not Found"),
    }
}

fn login(out: &mut TcpStream, addr: SocketAddr, shared: &Shared, body: &[u8]) -> io::Result<()> {
    let ip = addr.ip();
    if let Ok(f) = shared.failures.lock() {
        if let Some((n, at)) = f.get(&ip) {
            if *n >= 5 && at.elapsed() < Duration::from_secs(60) {
                return send(out, "429 Too Many Requests", "application/json", b"{\"error\":\"wait\"}", "");
            }
        }
    }
    let body: Value = serde_json::from_slice(body).unwrap_or(Value::Null);
    let pin = body["pin"].as_str().unwrap_or("").trim();
    if !same(pin, &shared.pin) {
        if let Ok(mut f) = shared.failures.lock() {
            let e = f.entry(ip).or_insert((0, Instant::now()));
            if e.1.elapsed() > Duration::from_secs(60) {
                *e = (0, Instant::now());
            }
            e.0 += 1;
            e.1 = Instant::now();
        }
        return send(out, "403 Forbidden", "application/json", b"{\"error\":\"pin\"}", "");
    }
    if let Ok(mut f) = shared.failures.lock() {
        f.remove(&ip);
    }
    let token = random_hex(24).unwrap_or_default();
    if token.is_empty() {
        return server::simple(out, "500 Internal Server Error");
    }
    if let Ok(mut s) = shared.sessions.lock() {
        s.insert(token.clone());
    }
    let cookie = format!("Set-Cookie: dbs={token}; HttpOnly; SameSite=Strict; Path=/; Max-Age=2592000\r\n");
    send(out, "200 OK", "application/json", b"{\"ok\":true}", &cookie)
}

fn library_json(app: &AppHandle) -> Value {
    let core = app.state::<Core>();
    let Ok(root) = core.store.root() else { return json!({}) };
    let covers = core.cache.join("covers");
    let settings = core.store.public_state().map(|s| s["settings"].clone()).unwrap_or(Value::Null);
    let aliases = &settings["artistAliases"];
    let edits = &settings["trackEdits"];

    let music: Vec<Value> = library::scan(&root, "music", &covers, &core.tags)
        .into_iter()
        .map(|t| {
            let p = t["path"].as_str().unwrap_or("").to_string();
            let e = &edits[&p];
            let mut artist = e["artist"].as_str().or(t["artist"].as_str()).unwrap_or("").to_string();
            for _ in 0..10 {
                match aliases[&artist].as_str() {
                    Some(to) => artist = to.to_string(),
                    None => break,
                }
            }
            json!({
                "id": id_of(&p),
                "title": e["title"].as_str().or(t["title"].as_str()).unwrap_or(""),
                "artist": artist,
                "album": e["album"].as_str().or(t["album"].as_str()).unwrap_or(""),
                "duration": t["duration"],
                "cover": t["cover"].as_str().map(id_of),
                "ok": PLAYABLE.contains(&t["ext"].as_str().unwrap_or("")),
            })
        })
        .collect();
    let mut videos = Vec::new();
    for cat in ["tv", "edu"] {
        for v in library::scan(&root, cat, &covers, &core.tags) {
            if v["type"] != "video" {
                continue;
            }
            let parts: Vec<&str> = v["parts"].as_array().into_iter().flatten().filter_map(Value::as_str).collect();
            let group = match (cat, parts.first().copied()) {
                ("tv", Some("Series")) => parts.get(1).copied().unwrap_or("Series").to_string(),
                ("tv", Some(s)) => s.to_string(),
                ("tv", None) => "Movies".to_string(),
                _ => parts.first().copied().unwrap_or("Edu").to_string(),
            };
            videos.push(json!({
                "id": id_of(v["path"].as_str().unwrap_or("")),
                "name": v["name"],
                "cat": cat,
                "group": group,
                "ok": PLAYABLE.contains(&v["ext"].as_str().unwrap_or("")),
            }));
        }
    }
    json!({ "music": music, "videos": videos })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn helpers() {
        assert_eq!(session_of("a=1; dbs=xyz; b=2"), Some("xyz"));
        assert_eq!(session_of("a=1"), None);
        assert!(same("123456", "123456"));
        assert!(!same("123456", "123457"));
        assert!(!same("12345", "123456"));
        let p = "/home/ü/Müzik/şarkı.mp3";
        assert_eq!(path_of(&id_of(p)).unwrap(), PathBuf::from(p));
        let pin = new_pin().unwrap();
        assert!(pin.len() == 6 && pin.chars().all(|c| c.is_ascii_digit()));
        assert!(qr_svg("http://192.168.1.5:8765").contains("<svg"));
    }
}
