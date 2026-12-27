// ================= DotBase Remote =================
// Controls a Samsung (Tizen) TV over the local network, the same way the TV's own
// SmartThings remote does: a WebSocket on port 8002 (TLS, self-signed) for keys and
// text, the REST API on port 8001 for device info and launching apps, and a
// Wake-on-LAN packet to turn the TV on. The TV asks "Allow DotRemote?" once; the
// token it returns is saved so later connections are silent.

use crate::util::{err, Res};
use base64::Engine;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::{
    fs,
    net::{Ipv4Addr, SocketAddr, TcpStream, UdpSocket},
    path::PathBuf,
    sync::Mutex,
    time::{Duration, Instant},
};
use tauri::State;
use tungstenite::{Message, WebSocket};

type Ws = WebSocket<native_tls::TlsStream<TcpStream>>;
const NAME: &str = "DotRemote";

#[derive(Serialize, Deserialize, Clone, Default)]
pub struct Tv {
    pub ip: String,
    pub name: String,
    #[serde(default)]
    pub model: String,
    #[serde(default)]
    pub mac: String,
    #[serde(default)]
    pub token: String,
}

#[derive(Serialize, Deserialize, Default)]
struct Saved {
    tvs: Vec<Tv>,
    last: Option<String>,
    #[serde(default)]
    apps: Vec<Value>,
}

pub struct Remote {
    file: PathBuf,
    conn: Mutex<Option<(String, Ws)>>,
}

impl Remote {
    pub fn new(dir: PathBuf) -> Self {
        let _ = fs::create_dir_all(&dir);
        Remote { file: dir.join("tvs.json"), conn: Mutex::new(None) }
    }
    fn load(&self) -> Saved {
        fs::read_to_string(&self.file).ok().and_then(|s| serde_json::from_str(&s).ok()).unwrap_or_default()
    }
    fn store(&self, s: &Saved) -> Res<()> {
        fs::write(&self.file, serde_json::to_vec_pretty(s).map_err(err)?).map_err(err)
    }
    fn upsert(&self, tv: Tv) -> Res<()> {
        let mut s = self.load();
        match s.tvs.iter_mut().find(|t| t.ip == tv.ip) {
            Some(t) => {
                if !tv.name.is_empty() { t.name = tv.name; }
                if !tv.model.is_empty() { t.model = tv.model; }
                if !tv.mac.is_empty() { t.mac = tv.mac; }
                if !tv.token.is_empty() { t.token = tv.token; }
            }
            None => s.tvs.push(tv),
        }
        self.store(&s)
    }
}

/// GET http://ip:8001/api/v2/ — every Samsung TV since 2016 answers with its name, model and MAC.
fn probe(ip: &str, timeout: Duration) -> Option<Tv> {
    let agent = ureq::AgentBuilder::new().timeout_connect(timeout).timeout(timeout * 3).build();
    let v: Value = agent.get(&format!("http://{ip}:8001/api/v2/")).call().ok()?.into_string().ok().and_then(|s| serde_json::from_str(&s).ok())?;
    let d = &v["device"];
    let s = |k: &str| d[k].as_str().unwrap_or("").to_string();
    let name = v["name"].as_str().map(str::to_string).filter(|n| !n.is_empty()).unwrap_or_else(|| s("name"));
    Some(Tv { ip: ip.to_string(), name: html_unescape(&name), model: s("modelName"), mac: s("wifiMac"), token: String::new() })
}

fn html_unescape(s: &str) -> String {
    s.replace("&quot;", "\"").replace("&amp;", "&").replace("&#39;", "'")
}

fn local_v4() -> Option<Ipv4Addr> {
    let sock = UdpSocket::bind("0.0.0.0:0").ok()?;
    sock.connect("8.8.8.8:80").ok()?;
    match sock.local_addr().ok()?.ip() {
        std::net::IpAddr::V4(v) => Some(v),
        _ => None,
    }
}

fn connect(tv: &Tv) -> Res<(Ws, String)> {
    let name = base64::engine::general_purpose::STANDARD.encode(NAME);
    let mut url = format!("wss://{}:8002/api/v2/channels/samsung.remote.control?name={name}", tv.ip);
    if !tv.token.is_empty() { url.push_str(&format!("&token={}", tv.token)); }
    let addr: SocketAddr = format!("{}:8002", tv.ip).parse().map_err(err)?;
    let tcp = TcpStream::connect_timeout(&addr, Duration::from_secs(3)).map_err(|_| "The TV did not answer. Is it on and on the same Wi-Fi?".to_string())?;
    // The first time, the TV waits for "Allow" on screen: give the user time to press it.
    tcp.set_read_timeout(Some(Duration::from_secs(30))).map_err(err)?;
    tcp.set_nodelay(true).ok();
    let tls = native_tls::TlsConnector::builder()
        .danger_accept_invalid_certs(true)
        .danger_accept_invalid_hostnames(true)
        .build()
        .map_err(err)?;
    let stream = tls.connect(&tv.ip, tcp).map_err(err)?;
    let (mut ws, _) = tungstenite::client(url.as_str(), stream).map_err(err)?;
    let start = Instant::now();
    loop {
        if start.elapsed() > Duration::from_secs(35) { return Err("Timed out waiting for the TV.".into()); }
        let msg = ws.read().map_err(|e| format!("The TV closed the connection ({e}). Allow DotRemote on the TV and try again."))?;
        if let Message::Text(t) = msg {
            let v: Value = serde_json::from_str(&t).unwrap_or(Value::Null);
            match v["event"].as_str().unwrap_or("") {
                "ms.channel.connect" => {
                    let token = v["data"]["token"].as_str().unwrap_or(&tv.token).to_string();
                    ws.get_mut().get_mut().set_read_timeout(Some(Duration::from_millis(30))).ok();
                    return Ok((ws, token));
                }
                "ms.channel.unauthorized" => return Err("The TV refused. Allow DotRemote under Settings › General › External Device Manager › Device Connection Manager.".into()),
                "ms.channel.timeOut" => return Err("Nobody pressed Allow on the TV.".into()),
                _ => {}
            }
        }
    }
}

impl Remote {
    fn ensure(&self, ip: &str) -> Res<()> {
        let mut g = self.conn.lock().map_err(err)?;
        if matches!(&*g, Some((cur, _)) if cur == ip) { return Ok(()); }
        *g = None;
        let tv = self.load().tvs.into_iter().find(|t| t.ip == ip).unwrap_or(Tv { ip: ip.into(), ..Default::default() });
        let (ws, token) = connect(&tv)?;
        *g = Some((ip.to_string(), ws));
        drop(g);
        let mut s = self.load();
        s.last = Some(ip.to_string());
        self.store(&s)?;
        self.upsert(Tv { token, ..tv })
    }
    /// Sends one message; reconnects once if the socket died (TV slept, Wi-Fi blip).
    fn send(&self, ip: &str, payload: Value) -> Res<()> {
        for attempt in 0..2 {
            self.ensure(ip)?;
            let mut g = self.conn.lock().map_err(err)?;
            let Some((_, ws)) = g.as_mut() else { continue };
            // Drop whatever the TV sent meanwhile so the buffer never fills.
            while let Ok(m) = ws.read() { if matches!(m, Message::Close(_)) { break; } }
            match ws.send(Message::Text(payload.to_string().into())) {
                Ok(_) => return Ok(()),
                Err(e) => {
                    *g = None;
                    if attempt == 1 { return Err(err(e)); }
                }
            }
        }
        Err("Could not reach the TV.".into())
    }
}

#[tauri::command]
pub fn tvr_state(r: State<Remote>) -> Value {
    let s = r.load();
    let connected = r.conn.lock().ok().and_then(|g| g.as_ref().map(|(ip, _)| ip.clone()));
    let tvs: Vec<Value> = s.tvs.iter().map(|t| json!({ "ip": t.ip, "name": t.name, "model": t.model, "mac": t.mac, "paired": !t.token.is_empty() })).collect();
    json!({ "tvs": tvs, "last": s.last, "connected": connected, "apps": s.apps })
}

/// Looks at every address of the local /24 for a Samsung TV (about 2 seconds).
#[tauri::command]
pub async fn tvr_scan(r: State<'_, Remote>) -> Res<Vec<Tv>> {
    let me = local_v4().ok_or("Not on Wi-Fi.")?;
    let [a, b, c, _] = me.octets();
    let found = tauri::async_runtime::spawn_blocking(move || {
        let handles: Vec<_> = (1..=254u8)
            .filter(|d| *d != me.octets()[3])
            .map(|d| std::thread::spawn(move || probe(&format!("{a}.{b}.{c}.{d}"), Duration::from_millis(700))))
            .collect();
        handles.into_iter().filter_map(|h| h.join().ok().flatten()).collect::<Vec<_>>()
    })
    .await
    .map_err(err)?;
    for tv in &found { r.upsert(tv.clone())?; }
    Ok(found)
}

/// Adds a TV by IP (when the scan cannot see it) and connects.
#[tauri::command]
pub async fn tvr_connect(r: State<'_, Remote>, ip: String) -> Res<Value> {
    let ip = ip.trim().to_string();
    let ip2 = ip.clone();
    if let Some(tv) = tauri::async_runtime::spawn_blocking(move || probe(&ip2, Duration::from_secs(2))).await.map_err(err)? {
        r.upsert(tv)?;
    }
    r.ensure(&ip)?;
    Ok(tvr_state(r))
}

#[tauri::command]
pub fn tvr_disconnect(r: State<Remote>) {
    if let Ok(mut g) = r.conn.lock() { *g = None; }
}

#[tauri::command]
pub fn tvr_forget(r: State<Remote>, ip: String) -> Res<()> {
    if let Ok(mut g) = r.conn.lock() { *g = None; }
    let mut s = r.load();
    s.tvs.retain(|t| t.ip != ip);
    if s.last.as_deref() == Some(&ip) { s.last = None; }
    r.store(&s)
}

/// cmd: "Click" (tap), "Press" / "Release" (hold, e.g. for fast volume).
#[tauri::command]
pub async fn tvr_key(r: State<'_, Remote>, ip: String, key: String, cmd: Option<String>) -> Res<()> {
    r.send(&ip, json!({ "method": "ms.remote.control", "params": {
        "Cmd": cmd.unwrap_or_else(|| "Click".into()), "DataOfCmd": key, "Option": "false", "TypeOfRemote": "SendRemoteKey" } }))
}

/// Types into the text field that is open on the TV (search boxes, logins).
#[tauri::command]
pub async fn tvr_text(r: State<'_, Remote>, ip: String, text: String) -> Res<()> {
    let b64 = base64::engine::general_purpose::STANDARD.encode(text.as_bytes());
    r.send(&ip, json!({ "method": "ms.remote.control", "params": {
        "Cmd": b64, "DataOfCmd": "base64", "TypeOfRemote": "SendInputString" } }))?;
    r.send(&ip, json!({ "method": "ms.remote.control", "params": { "TypeOfRemote": "SendInputEnd" } }))
}

/// Moves the TV's pointer (works in the browser and some apps).
#[tauri::command]
pub async fn tvr_move(r: State<'_, Remote>, ip: String, x: i32, y: i32) -> Res<()> {
    r.send(&ip, json!({ "method": "ms.remote.control", "params": {
        "Cmd": "Move", "Position": { "x": x, "y": y, "Time": "0" }, "TypeOfRemote": "ProcessMouseDevice" } }))
}

/// Opens an app on the TV: store apps by REST, own web apps (.wgt, e.g. DB Music) over the socket.
#[tauri::command]
pub async fn tvr_launch(r: State<'_, Remote>, ip: String, app: String) -> Res<()> {
    let url = format!("http://{ip}:8001/api/v2/applications/{app}");
    let rest = tauri::async_runtime::spawn_blocking(move || {
        ureq::AgentBuilder::new().timeout(Duration::from_secs(4)).build().post(&url).call().is_ok()
    })
    .await
    .map_err(err)?;
    if rest { return Ok(()); }
    r.send(&ip, json!({ "method": "ms.channel.emit", "params": { "event": "ed.apps.launch", "to": "host",
        "data": { "appId": app, "action_type": if app.contains('.') { "DEEP_LINK" } else { "NATIVE_LAUNCH" } } } }))
}

/// Saves the user's own app shortcuts (name + Tizen app id).
#[tauri::command]
pub fn tvr_save_apps(r: State<Remote>, apps: Vec<Value>) -> Res<()> {
    let mut s = r.load();
    s.apps = apps;
    r.store(&s)
}

/// Wake-on-LAN. Works when the TV is in standby with "Power On with Mobile" enabled.
#[tauri::command]
pub fn tvr_wake(r: State<Remote>, ip: String) -> Res<()> {
    let tv = r.load().tvs.into_iter().find(|t| t.ip == ip).ok_or("Unknown TV")?;
    let mac: Vec<u8> = tv.mac.split([':', '-']).filter_map(|h| u8::from_str_radix(h, 16).ok()).collect();
    if mac.len() != 6 { return Err("The TV did not tell its MAC address. Turn it on once with its own remote.".into()); }
    let mut pkt = vec![0xffu8; 6];
    for _ in 0..16 { pkt.extend_from_slice(&mac); }
    let sock = UdpSocket::bind("0.0.0.0:0").map_err(err)?;
    sock.set_broadcast(true).map_err(err)?;
    let ipv4: Ipv4Addr = ip.parse().map_err(err)?;
    let o = ipv4.octets();
    for target in [format!("{}.{}.{}.255:9", o[0], o[1], o[2]), "255.255.255.255:9".into(), format!("{ip}:9")] {
        for _ in 0..3 { let _ = sock.send_to(&pkt, &target); }
    }
    Ok(())
}
