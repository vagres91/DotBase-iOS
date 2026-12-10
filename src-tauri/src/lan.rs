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

/// Commands from the computer for the iPhone app (play/pause/next/…/handoff). The phone
/// picks them up on its next /api/sync, about once a second.
static PHONE_CMDS: Mutex<Vec<String>> = Mutex::new(Vec::new());

pub fn queue_phone_cmd(cmd: String) {
    if let Ok(mut q) = PHONE_CMDS.lock() {
        // "seek:" replaces an older seek so dragging doesn't pile up.
        if cmd.starts_with("seek:") {
            q.retain(|c| !c.starts_with("seek:"));
        }
        q.push(cmd);
        let n = q.len();
        if n > 20 {
            q.drain(..n - 20);
        }
    }
}
/// TV pairing (DB Music on a Samsung TV): codes the user told DotBase to accept, in Settings or by
/// scanning the TV's QR code with the phone. A code works once, for 3 minutes.
static PAIRS: Mutex<Vec<(String, Instant)>> = Mutex::new(Vec::new());
const PAIR_ABC: &str = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";

pub fn pair_offer(code: &str) -> Res<String> {
    let mut c: String = code.trim().to_uppercase().chars().filter(|c| !c.is_whitespace()).collect();
    if c.len() == 8 && !c.contains('-') {
        c.insert(4, '-');
    }
    let ok = c.len() == 9 && c.chars().enumerate().all(|(i, ch)| if i == 4 { ch == '-' } else { PAIR_ABC.contains(ch) });
    if !ok {
        return Err("The TV shows a code like ABCD-EFGH".into());
    }
    let mut p = PAIRS.lock().map_err(err)?;
    p.retain(|(_, at)| at.elapsed() < Duration::from_secs(180));
    p.push((c.clone(), Instant::now()));
    Ok(c)
}

fn pair_take(code: &str) -> bool {
    let Ok(mut p) = PAIRS.lock() else { return false };
    p.retain(|(_, at)| at.elapsed() < Duration::from_secs(180));
    match p.iter().position(|(c, _)| same(c, code)) {
        Some(i) => {
            p.remove(i);
            true
        }
        None => false,
    }
}

const PLAYABLE: &[&str] = &[".mp4", ".m4v", ".webm", ".mov", ".mp3", ".m4a", ".aac", ".flac", ".wav", ".ogg", ".opus"];

#[derive(Default)]
pub struct Lan {
    stop: Mutex<Option<Arc<AtomicBool>>>,
    port: Mutex<u16>,
}

struct Shared {
    port: u16,
    app: AppHandle,
    pin: String,
    /// token -> the account's password hash at sign-in (empty for a PIN session). When the
    /// password changes on the computer, the old account sessions stop working.
    sessions: Mutex<HashMap<String, String>>,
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
            port,
            sessions: Mutex::new(HashMap::new()),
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

/// The computer's Tailscale address (100.x.y.z) when Tailscale is installed and connected.
/// Asked at most once every 30 seconds.
pub fn tailscale_ip() -> Option<String> {
    static CACHE: Mutex<Option<(Instant, Option<String>)>> = Mutex::new(None);
    if let Ok(c) = CACHE.lock() {
        if let Some((at, ip)) = c.as_ref() {
            if at.elapsed() < Duration::from_secs(30) {
                return ip.clone();
            }
        }
    }
    let ip = std::process::Command::new("tailscale")
        .args(["ip", "-4"])
        .output()
        .ok()
        .filter(|o| o.status.success())
        .and_then(|o| String::from_utf8_lossy(&o.stdout).lines().next().map(|l| l.trim().to_string()))
        .filter(|ip| ip.starts_with("100.") && ip.parse::<IpAddr>().is_ok());
    if let Ok(mut c) = CACHE.lock() {
        *c = Some((Instant::now(), ip.clone()));
    }
    ip
}

/// "192.168.1.20:8765" and, with Tailscale, "100.101.102.103:8765".
pub fn addresses(port: u16) -> Vec<String> {
    let mut list = vec![format!("{}:{port}", local_ip())];
    if let Some(ts) = tailscale_ip() {
        list.push(format!("{ts}:{port}"));
    }
    list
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
    /// Content-Length. Small JSON bodies are read into `body`; uploads are streamed from `reader`.
    length: u64,
    reader: BufReader<TcpStream>,
}

/// Largest song the phone may send (2 GB).
const MAX_UPLOAD: u64 = 2 * 1024 * 1024 * 1024;

fn read_request(stream: &TcpStream) -> io::Result<Request> {
    stream.set_read_timeout(Some(Duration::from_secs(15)))?;
    let mut reader = BufReader::new(stream.try_clone()?);
    let mut header_bytes = 0usize;
    let mut line = String::new();
    header_bytes += (&mut reader).take(8 * 1024).read_line(&mut line)?;
    let mut parts = line.split_whitespace();
    let method = parts.next().unwrap_or("").to_string();
    let target = parts.next().unwrap_or("").to_string();
    let (mut range, mut cookie, mut length) = (None, String::new(), 0u64);
    let mut token = String::new();
    loop {
        let mut h = String::new();
        let n = (&mut reader).take(8 * 1024).read_line(&mut h)?;
        header_bytes += n;
        if header_bytes > 24 * 1024 {
            return Err(io::Error::new(io::ErrorKind::InvalidData, "headers too large"));
        }
        if n == 0 || h == "\r\n" || h == "\n" {
            break;
        }
        if let Some((k, v)) = h.split_once(':') {
            match k.trim().to_ascii_lowercase().as_str() {
                "range" => range = Some(v.trim().to_string()),
                "cookie" => cookie = v.trim().to_string(),
                "content-length" => length = v.trim().parse().unwrap_or(0),
                "x-dbs" => token = v.trim().to_string(),
                _ => {}
            }
        }
    }
    // The Samsung TV app runs from a local file, so the browser engine never sends the
    // SameSite cookie. It sends the same session token in an `X-DBS` header instead, or as
    // `?s=` on song and cover addresses (an <audio> tag cannot set headers).
    if token.is_empty() {
        token = query_param(&target, "s").unwrap_or_default();
    }
    if session_of(&cookie).is_none() && !token.is_empty() && token.bytes().all(|b| b.is_ascii_hexdigit()) {
        cookie = format!("dbs={token}");
    }
    let path = target.split(['?', '#']).next().unwrap_or("");
    let mut body = Vec::new();
    if !(method == "POST" && path == "/api/upload") {
        body = vec![0u8; (length as usize).min(256 * 1024)];
        reader.read_exact(&mut body)?;
    }
    Ok(Request { method, target, range, cookie, body, length, reader })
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
    let mut req = read_request(&out)?;
    let path = req.target.split(['?', '#']).next().unwrap_or("").to_string();

    if req.method == "GET" && (path == "/" || path == "/index.html") {
        let csp = "Content-Security-Policy: default-src 'self'; img-src 'self' data:; media-src 'self'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; frame-ancestors 'none'\r\n";
        return send(&mut out, "200 OK", "text/html; charset=utf-8", PAGE.as_bytes(), csp);
    }
    if req.method == "POST" && path == "/api/login" {
        return login(&mut out, addr, shared, &req.body);
    }
    // A TV asks for the code it shows; only a code the user accepted here gets a session.
    if req.method == "GET" && path == "/api/pair" {
        let code = query_param(&req.target, "code").unwrap_or_default();
        if code.is_empty() || !pair_take(&code) {
            return send(&mut out, "404 Not Found", "application/json", b"{\"error\":\"pair\"}", "");
        }
        let (account, hash) = shared.app.state::<Core>().store.account().unwrap_or_default();
        if hash.is_empty() {
            return send(&mut out, "409 Conflict", "application/json", b"{\"error\":\"nopassword\"}", "");
        }
        let token = random_hex(24).unwrap_or_default();
        if token.is_empty() {
            return server::simple(&mut out, "500 Internal Server Error");
        }
        if let Ok(mut s) = shared.sessions.lock() {
            s.insert(token.clone(), hash);
        }
        let _ = shared.app.emit("tv-paired", json!({ "ip": addr.ip().to_string() }));
        return send_json(&mut out, &json!({ "ok": true, "token": token, "account": account, "name": host_name(),
            "version": env!("CARGO_PKG_VERSION"), "addrs": addresses(shared.port) }));
    }

    let session: Option<String> = session_of(&req.cookie)
        .and_then(|s| shared.sessions.lock().ok().and_then(|set| set.get(s).cloned()));
    let Some(session) = session else {
        return send(&mut out, "401 Unauthorized", "application/json", b"{\"error\":\"login\"}", "");
    };
    // Connecting another device (sync, handoff, upload) needs the same account on both sides;
    // the PIN only opens the browser remote page.
    let account_only = matches!(path.as_str(), "/api/hello" | "/api/sync" | "/api/upload" | "/api/play" | "/api/iptv" | "/api/pair/offer");
    if account_only {
        let current = shared.app.state::<Core>().store.account().map(|a| a.1).unwrap_or_default();
        if session.is_empty() || current.is_empty() || !same(&session, &current) {
            return send(&mut out, "401 Unauthorized", "application/json", b"{\"error\":\"account\"}", "");
        }
    }

    match (req.method.as_str(), path.as_str()) {
        ("GET", "/api/lib") => send_json(&mut out, &library_json(&shared.app)),
        // DotBase on the iPhone copies the IPTV channel lists.
        ("GET", "/api/iptv") => {
            let lists: Vec<Value> = shared
                .app
                .state::<crate::iptv::Iptv>()
                .export_lists()
                .into_iter()
                .map(|(name, m3u)| json!({ "name": name, "m3u": m3u }))
                .collect();
            send_json(&mut out, &json!({ "lists": lists }))
        }
        // Used by the DB Music iPhone app to check the connection and show the computer's name.
        ("GET", "/api/hello") => send_json(
            &mut out,
            &json!({ "app": "DotBase", "version": env!("CARGO_PKG_VERSION"), "name": host_name(), "upload": true,
                "account": shared.app.state::<Core>().store.account().map(|a| a.0).unwrap_or_default(),
                // Every address the phone can use: home Wi-Fi first, then Tailscale (from anywhere).
                "addrs": addresses(shared.port) }),
        ),
        ("POST", "/api/upload") => upload(&mut out, &mut req, &shared.app),
        // "Play on computer" from the iPhone: these songs (first one plays), from `position` seconds.
        ("POST", "/api/play") => {
            let body: Value = serde_json::from_slice(&req.body).unwrap_or(Value::Null);
            let roots = &shared.app.state::<Core>().roots;
            let paths: Vec<String> = body["ids"]
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(Value::as_str)
                .filter_map(path_of)
                .filter(|p| server::allowed(p, roots))
                .map(|p| p.to_string_lossy().to_string())
                .take(500)
                .collect();
            if paths.is_empty() {
                return send(&mut out, "404 Not Found", "application/json", b"{\"error\":\"song\"}", "");
            }
            let position = body["position"].as_f64().unwrap_or(0.0).max(0.0);
            let _ = shared.app.emit("remote-play", json!({ "paths": paths, "position": position }));
            send_json(&mut out, &json!({ "ok": true }))
        }
        // DB Music on the iPhone scanned a TV's code: accept it for this account (3 minutes, once).
        ("POST", "/api/pair/offer") => {
            let body: Value = serde_json::from_slice(&req.body).unwrap_or(Value::Null);
            match pair_offer(body["code"].as_str().unwrap_or("")) {
                Ok(code) => send_json(&mut out, &json!({ "ok": true, "code": code })),
                Err(e) => send(&mut out, "400 Bad Request", "application/json", json!({ "error": "code", "message": e }).to_string().as_bytes(), ""),
            }
        }
        ("GET", "/api/now") => send_json(&mut out, &json!({ "now": now_json(&shared.app) })),
        // The iPhone app, about once a second: it sends what it is playing (shown in the
        // computer's player bar) and gets back what the computer plays plus queued commands.
        ("POST", "/api/sync") => {
            let phone: Value = serde_json::from_slice(&req.body).unwrap_or(Value::Null);
            if phone.is_object() {
                let _ = shared.app.emit("phone-state", phone);
            }
            let cmds: Vec<String> = PHONE_CMDS.lock().map(|mut q| q.drain(..).collect()).unwrap_or_default();
            send_json(&mut out, &json!({ "now": now_json(&shared.app), "cmds": cmds }))
        }
        ("POST", "/api/cmd") => {
            let body: Value = serde_json::from_slice(&req.body).unwrap_or(Value::Null);
            let cmd = body["cmd"].as_str().unwrap_or("");
            let seek_ok = cmd.strip_prefix("seek:").map(|t| t.parse::<f64>().is_ok()).unwrap_or(false);
            if seek_ok || matches!(cmd, "toggle" | "next" | "prev" | "play" | "pause") {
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

/// Last reported (song, position) and when it arrived, so the position can be moved on
/// between reports (the window only reports on play / pause / seek and every few seconds).
static LAST_POS: Mutex<Option<(String, f64, Instant)>> = Mutex::new(None);

fn now_json(app: &AppHandle) -> Value {
    let np = app.state::<NowPlaying>();
    let now = np.last.lock().ok().and_then(|t| t.clone());
    match now {
        Some(t) => {
            let key = format!("{}\u{1}{}", t.title, t.artist);
            let mut pos = t.position;
            if let Ok(mut last) = LAST_POS.lock() {
                let same = matches!(&*last, Some((k, p, _)) if *k == key && (*p - t.position).abs() < 0.001);
                if !same {
                    *last = Some((key, t.position, Instant::now()));
                } else if t.playing {
                    if let Some((_, p, at)) = &*last {
                        pos = p + at.elapsed().as_secs_f64();
                    }
                }
            }
            if t.duration > 0.0 {
                pos = pos.min(t.duration);
            }
            json!({
            "title": t.title, "artist": t.artist, "album": t.album, "kind": t.kind,
            "playing": t.playing, "position": pos, "duration": t.duration,
            "cover": if t.cover.is_empty() { Value::Null } else { json!(id_of(&t.cover)) },
            })
        }
        None => Value::Null,
    }
}

fn host_name() -> String {
    std::env::var("HOSTNAME")
        .ok()
        .or_else(|| std::env::var("COMPUTERNAME").ok())
        .or_else(|| std::fs::read_to_string("/etc/hostname").ok())
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "Computer".into())
}

fn query_param(target: &str, key: &str) -> Option<String> {
    let q = target.split_once('?')?.1;
    q.split('&')
        .filter_map(|kv| kv.split_once('='))
        .find(|(k, _)| *k == key)
        .map(|(_, v)| percent_decode(&v.replace('+', " ")))
}

/// Keeps a file or folder name safe: no path separators, no "..", no control characters.
fn clean_name(s: &str) -> String {
    let t: String = s
        .chars()
        .map(|c| if c.is_control() || matches!(c, '/' | '\\' | ':' | '*' | '?' | '"' | '<' | '>' | '|') { '_' } else { c })
        .collect();
    let t = t.trim().trim_matches('.').trim().to_string();
    t.chars().take(150).collect()
}

/// POST /api/upload?name=Song.mp3[&dir=Artist/Album] — a song sent from the phone.
/// Saved under <library>/Music/From iPhone/…; an existing file is never overwritten.
fn upload(out: &mut TcpStream, req: &mut Request, app: &AppHandle) -> io::Result<()> {
    let name = clean_name(&query_param(&req.target, "name").unwrap_or_default());
    let ext = std::path::Path::new(&name)
        .extension()
        .and_then(|e| e.to_str())
        .map(|e| format!(".{}", e.to_ascii_lowercase()))
        .unwrap_or_default();
    let allowed_ext = [".mp3", ".m4a", ".aac", ".flac", ".wav", ".ogg", ".opus", ".aif", ".aiff", ".alac", ".lrc", ".txt", ".jpg", ".png"];
    if name.is_empty() || !allowed_ext.contains(&ext.as_str()) {
        return send(out, "400 Bad Request", "application/json", b"{\"error\":\"type\"}", "");
    }
    if req.length == 0 || req.length > MAX_UPLOAD {
        return send(out, "413 Payload Too Large", "application/json", b"{\"error\":\"size\"}", "");
    }
    let core = app.state::<Core>();
    let Ok(root) = core.store.root() else { return server::simple(out, "500 Internal Server Error") };
    if root.as_os_str().is_empty() {
        return server::simple(out, "500 Internal Server Error");
    }
    let mut dir = root.join("Music").join("From iPhone");
    if let Some(sub) = query_param(&req.target, "dir") {
        for part in sub.split('/').map(clean_name).filter(|p| !p.is_empty()).take(3) {
            dir.push(part);
        }
    }
    let dest = dir.join(&name);
    if dest.exists() {
        // Already there: drain nothing more, just say so.
        return send_json(out, &json!({ "ok": true, "exists": true }));
    }
    std::fs::create_dir_all(&dir)?;
    let part = dir.join(format!(".{name}.part"));
    let _ = req.reader.get_ref().set_read_timeout(Some(Duration::from_secs(60)));
    let result = (|| -> io::Result<u64> {
        let mut f = std::fs::File::create(&part)?;
        let n = io::copy(&mut (&mut req.reader).take(req.length), &mut f)?;
        f.sync_all()?;
        Ok(n)
    })();
    match result {
        Ok(n) if n == req.length => {
            std::fs::rename(&part, &dest)?;
            send_json(out, &json!({ "ok": true }))
        }
        _ => {
            let _ = std::fs::remove_file(&part);
            send(out, "400 Bad Request", "application/json", b"{\"error\":\"incomplete\"}", "")
        }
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
    // Either the computer's account (DB Music app) or the PIN (browser remote page).
    let mut account_hash = String::new();
    let ok = if let Some(name) = body["account"].as_str() {
        let (acc, hash) = shared.app.state::<Core>().store.account().unwrap_or_default();
        if hash.is_empty() {
            return send(out, "409 Conflict", "application/json", b"{\"error\":\"nopassword\"}", "");
        }
        let pass = body["password"].as_str().unwrap_or("");
        let good = name.trim().to_lowercase() == acc.to_lowercase() && verify_password(pass, &hash);
        if good {
            account_hash = hash;
        }
        good
    } else {
        same(body["pin"].as_str().unwrap_or("").trim(), &shared.pin)
    };
    if !ok {
        if let Ok(mut f) = shared.failures.lock() {
            let e = f.entry(ip).or_insert((0, Instant::now()));
            if e.1.elapsed() > Duration::from_secs(60) {
                *e = (0, Instant::now());
            }
            e.0 += 1;
            e.1 = Instant::now();
        }
        let what: &[u8] = if body["account"].is_string() { b"{\"error\":\"account\"}" } else { b"{\"error\":\"pin\"}" };
        return send(out, "403 Forbidden", "application/json", what, "");
    }
    if let Ok(mut f) = shared.failures.lock() {
        f.remove(&ip);
    }
    let token = random_hex(24).unwrap_or_default();
    if token.is_empty() {
        return server::simple(out, "500 Internal Server Error");
    }
    if let Ok(mut s) = shared.sessions.lock() {
        s.insert(token.clone(), account_hash);
    }
    let cookie = format!("Set-Cookie: dbs={token}; HttpOnly; SameSite=Strict; Path=/; Max-Age=2592000\r\n");
    // Only the TV app asks for the token in the body; the browser page keeps the HttpOnly cookie.
    let reply = if body["token"].as_bool() == Some(true) { json!({ "ok": true, "token": token }) } else { json!({ "ok": true }) };
    send(out, "200 OK", "application/json", reply.to_string().as_bytes(), &cookie)
}

/// Checks a password against the profile's `pbkdf2-sha256$rounds$salt$hex` hash.
fn verify_password(password: &str, stored: &str) -> bool {
    let parts: Vec<&str> = stored.split('$').collect();
    let [kind, rounds, salt, hex] = parts[..] else { return false };
    let Ok(rounds) = rounds.parse::<u32>() else { return false };
    if kind != "pbkdf2-sha256" || rounds == 0 || rounds > 5_000_000 {
        return false;
    }
    let mut out = [0u8; 32];
    pbkdf2::pbkdf2_hmac::<sha2::Sha256>(password.as_bytes(), salt.as_bytes(), rounds, &mut out);
    same(&crate::util::to_hex(&out), hex)
}

fn library_json(app: &AppHandle) -> Value {
    let core = app.state::<Core>();
    let Ok(root) = core.store.root() else { return json!({}) };
    let covers = core.cache.join("covers");
    let settings = core.store.public_state().map(|s| s["settings"].clone()).unwrap_or(Value::Null);
    let aliases = &settings["artistAliases"];
    let favs: HashSet<&str> = settings["favorites"].as_array().into_iter().flatten().filter_map(Value::as_str).collect();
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
            let file = std::path::Path::new(&p);
            // Sidecar lyrics (same name, .lrc) so the phone can download them too.
            let lrc = ["lrc", "LRC"].iter().map(|x| file.with_extension(x)).find(|f| f.is_file());
            let size = std::fs::metadata(file).map(|m| m.len()).unwrap_or(0);
            json!({
                "id": id_of(&p),
                "title": e["title"].as_str().or(t["title"].as_str()).unwrap_or(""),
                "artist": artist,
                "album": e["album"].as_str().or(t["album"].as_str()).unwrap_or(""),
                "duration": t["duration"],
                "cover": t["cover"].as_str().map(id_of),
                "ok": PLAYABLE.contains(&t["ext"].as_str().unwrap_or("")),
                "file": file.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_default(),
                "size": size,
                "lrc": lrc.map(|f| id_of(&f.to_string_lossy())),
                "fav": favs.contains(p.as_str()),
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
            let vp = v["path"].as_str().unwrap_or("");
            videos.push(json!({
                "id": id_of(vp),
                "name": v["name"],
                "cat": cat,
                "group": group,
                "ok": PLAYABLE.contains(&v["ext"].as_str().unwrap_or("")),
                "ext": v["ext"],
                "size": v["size"],
                "file": std::path::Path::new(vp).file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_default(),
            }));
        }
    }
    // Playlists as lists of song ids, so the phone can rebuild them.
    let state = core.store.public_state().unwrap_or(Value::Null);
    let playlists: Vec<Value> = state["playlists"]
        .as_array()
        .into_iter()
        .flatten()
        .map(|p| {
            let tracks: Vec<String> = p["tracks"].as_array().into_iter().flatten().filter_map(Value::as_str).map(id_of).collect();
            json!({ "id": p["id"], "name": p["name"], "tracks": tracks })
        })
        .collect();
    // Photos and videos of Media, for DotBase on the iPhone.
    let photos: Vec<Value> = library::scan(&root, "photos", &covers, &core.tags)
        .into_iter()
        .map(|p| {
            let pp = p["path"].as_str().unwrap_or("");
            json!({
                "id": id_of(pp),
                "name": p["name"],
                "type": p["type"],
                "ext": p["ext"],
                "size": p["size"],
                "file": std::path::Path::new(pp).file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_default(),
            })
        })
        .collect();
    json!({ "music": music, "videos": videos, "photos": photos, "playlists": playlists })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn helpers() {
        assert_eq!(session_of("a=1; dbs=xyz; b=2"), Some("xyz"));
        assert_eq!(session_of("a=1"), None);
        assert_eq!(query_param("/m/abc?s=f00d&x=1", "s").as_deref(), Some("f00d"));
        assert_eq!(query_param("/m/abc?x=1#s=2", "s"), None);
        assert_eq!(query_param("/m/abc", "s"), None);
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
