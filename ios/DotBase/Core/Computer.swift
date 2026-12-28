import Foundation
import Security
import SwiftUI

/// A song in the DotBase library on the computer.
struct RemoteSong: Identifiable, Hashable {
    let id: String
    let title: String
    let artist: String
    let album: String
    let duration: Double
    let cover: String?
    let file: String
    let size: Int64
    let lrc: String?
    let fav: Bool
    let playable: Bool

    var key: String { ComputerLink.matchKey(title, artist) }
}

struct RemotePlaylist: Identifiable, Hashable {
    let id: String
    let name: String
    let tracks: [String]
}

struct RemoteNow: Equatable {
    let title: String
    let artist: String
    let playing: Bool
    let position: Double
    let duration: Double
    let cover: String?
}

/// A TV that is on and signed in to the computer. The phone reaches it through the computer.
struct RemoteTV: Identifiable, Equatable {
    let id: String
    let name: String
    let active: Bool
    let playing: Bool
    let title: String
}

/// The account password lives in the Keychain, never in UserDefaults.
enum Keychain {
    private static let service = "app.dbmusic.account"

    static func get(_ key: String) -> String {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: key,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return "" }
        return String(data: d, encoding: .utf8) ?? ""
    }

    static func set(_ key: String, _ value: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: key]
        SecItemDelete(q as CFDictionary)
        guard !value.isEmpty else { return }
        var add = q
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// Talks to DotBase on the computer over Wi-Fi (Settings → Phone access on the computer).
/// No database: the phone signs in with the computer's own account (its profile name and
/// password), so only the same account on both sides can connect, sync and hand off music.
@MainActor
final class ComputerLink: ObservableObject {
    static let shared = ComputerLink()

    enum LinkState: Equatable { case off, connecting, on, failed(String) }

    struct Transfer: Equatable {
        var label: String
        var done: Int
        var total: Int
    }

    @Published var host: String { didSet { UserDefaults.standard.set(host, forKey: "pc.host") } }
    @Published var account: String { didSet { UserDefaults.standard.set(account, forKey: "pc.account") } }
    @Published var password: String { didSet { Keychain.set("password", password) } }
    @Published private(set) var state: LinkState = .off
    @Published private(set) var name = "Computer"
    @Published private(set) var songs: [RemoteSong] = [] { didSet { indexSongs() } }
    @Published private(set) var tvs: [RemoteTV] = []
    @Published private(set) var playlists: [RemotePlaylist] = []
    @Published private(set) var now: RemoteNow?
    @Published private(set) var transfer: Transfer?
    /// Set when the app is opened from the computer's QR code, so the Computer page shows up.
    @Published var openPage = false

    /// Computer song id → phone song id, for songs this phone downloaded.
    private var map: [String: String] {
        didSet { UserDefaults.standard.set(map, forKey: "pc.map") }
    }
    private var songByID: [String: RemoteSong] = [:]
    private var songByKey: [String: RemoteSong] = [:]
    private var songsBySize: [Int64: [RemoteSong]] = [:]
    private var cancelled = false
    private var syncTask: Task<Void, Never>?
    private var syncFailures = 0
    /// Cover ids for computer-only songs shown while the computer plays ("pc:" tracks).
    private(set) var remoteCovers: [String: String] = [:]
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.httpCookieStorage = .shared
        c.httpShouldSetCookies = true
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 60 * 60
        return URLSession(configuration: c)
    }()

    private init() {
        let d = UserDefaults.standard
        host = d.string(forKey: "pc.host") ?? ""
        account = d.string(forKey: "pc.account") ?? ""
        password = Keychain.get("password")
        d.removeObject(forKey: "pc.pin")
        map = (d.dictionary(forKey: "pc.map") as? [String: String]) ?? [:]
    }

    var hasSaved: Bool { !host.isEmpty && !account.isEmpty && !password.isEmpty }

    nonisolated static func matchKey(_ title: String, _ artist: String) -> String {
        (title + "\u{1}" + artist).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespaces)
    }

    private func indexSongs() {
        songByID = Dictionary(songs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        songByKey = Dictionary(songs.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        songsBySize = Dictionary(grouping: songs.filter { $0.size > 0 }, by: \.size)
    }

    /// The very same file: same number of bytes, same type and (when both know it) same length.
    private static func sameFile(_ s: RemoteSong, _ t: Track) -> Bool {
        s.size > 0 && s.size == t.size
            && (s.file as NSString).pathExtension.lowercased() == (t.id as NSString).pathExtension.lowercased()
            && (s.duration <= 0 || t.duration <= 0 || abs(s.duration - t.duration) < 3)
    }

    /// The computer's copy of a phone song. Names alone are not enough: the computer sends its own
    /// edited titles and merged artists ("88rising" shown as "Joji"), so the file itself counts too.
    private func remoteSong(for t: Track) -> RemoteSong? {
        if let s = map.first(where: { $0.value == t.id && songByID[$0.key] != nil }).flatMap({ songByID[$0.key] }) { return s }
        if let s = songByKey[Self.matchKey(t.title, t.artist)] { return s }
        return songsBySize[t.size]?.first { Self.sameFile($0, t) }
    }

    private var base: URL? {
        var h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if h.hasPrefix("http://") { h = String(h.dropFirst(7)) }
        while h.hasSuffix("/") { h = String(h.dropLast()) }
        if h.isEmpty { return nil }
        if !h.contains(":") { h += ":8765" }
        return URL(string: "http://" + h)
    }

    func mediaURL(_ id: String) -> URL? {
        guard let b = base else { return nil }
        return URL(string: b.absoluteString + "/m/" + id)
    }

    // MARK: Connect

    /// dbmusic://connect?h=192.168.1.5:8765&a=Name — from the QR code on the computer.
    /// The password is typed once on the phone; if it is already saved, it connects at once.
    func handle(url: URL) {
        guard url.scheme?.lowercased() == "dbmusic",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return }
        if let h = items.first(where: { $0.name == "h" })?.value { host = h }
        if let a = items.first(where: { $0.name == "a" })?.value, !a.isEmpty {
            if a.lowercased() != account.lowercased() { password = "" }
            account = a
        }
        openPage = true
        if hasSaved { Task { await connect() } } else { state = .off }
    }

    /// Connects in the background when the app opens, so the iPhone and the computer see each other
    /// in Devices without opening the Computer page first.
    func connectIfSaved() async {
        guard hasSaved, state != .on, state != .connecting else { return }
        await connect(quiet: true)
    }

    func connect(quiet: Bool = false) async {
        guard base != nil else { state = .failed("Type the address shown on the computer."); return }
        guard !account.isEmpty, !password.isEmpty else { state = .failed("Sign in with the computer's account."); return }
        state = .connecting
        do {
            try await login()
            if let d = try? await get("/api/hello"),
               let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
               let n = j["name"] as? String, !n.isEmpty {
                name = n
            }
            try await loadLibrary()
            state = .on
            if !quiet { Haptic.success() }
            startSync()
            await syncStats()
        } catch {
            state = .failed(Self.describe(error))
        }
    }

    func disconnect() {
        syncTask?.cancel()
        syncTask = nil
        Player.shared.leaveRemote()
        state = .off
        songs = []
        playlists = []
        tvs = []
        now = nil
        if let b = base, let cookies = HTTPCookieStorage.shared.cookies(for: b) {
            cookies.forEach { HTTPCookieStorage.shared.deleteCookie($0) }
        }
    }

    /// Signs out of the account on this phone: forgets the password and disconnects.
    func signOut() {
        disconnect()
        password = ""
    }

    private struct LinkError: LocalizedError {
        let errorDescription: String?
        init(_ s: String) { errorDescription = s }
    }

    private static func describe(_ e: Error) -> String {
        if let l = e as? LinkError { return l.errorDescription ?? "Couldn't connect" }
        let ns = e as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorTimedOut, NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost, NSURLErrorNetworkConnectionLost:
                return "Can't reach the computer. Same Wi-Fi? Phone access turned on? Firewall?"
            case NSURLErrorNotConnectedToInternet:
                return "The iPhone isn't on Wi-Fi."
            default: break
            }
        }
        return e.localizedDescription
    }

    private func login() async throws {
        guard let b = base else { throw LinkError("No address") }
        var r = URLRequest(url: b.appendingPathComponent("api/login"))
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: [
            "account": account.trimmingCharacters(in: .whitespaces), "password": password,
        ])
        let (_, resp) = try await session.data(for: r)
        switch (resp as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: return
        case 403: throw LinkError("Wrong account name or password. Use the same account as on the computer.")
        case 409: throw LinkError("Set a profile name and password in DotBase on the computer first.")
        case 429: throw LinkError("Too many wrong tries. Wait a minute.")
        default: throw LinkError("This doesn't look like DotBase (or it needs the latest version).")
        }
    }

    /// GET with one automatic re-login (the computer forgets sessions when it restarts).
    private func get(_ path: String) async throws -> Data {
        guard let b = base, let u = URL(string: b.absoluteString + path) else { throw LinkError("No address") }
        for attempt in 0..<2 {
            let (d, resp) = try await session.data(from: u)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401 && attempt == 0 { try await login(); continue }
            guard code == 200 else { throw LinkError("The computer said \(code).") }
            return d
        }
        throw LinkError("Not signed in")
    }

    private func post(_ path: String, _ body: [String: Any]) async {
        guard let b = base, let u = URL(string: b.absoluteString + path) else { return }
        var r = URLRequest(url: u)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        if let res = try? await session.data(for: r), (res.1 as? HTTPURLResponse)?.statusCode == 401 {
            try? await login()
            _ = try? await session.data(for: r)
        }
    }

    // MARK: Downloads (SongFinder)

    /// One request to the downloader on the computer.
    func nicotine(_ request: [String: Any]) async throws -> Any {
        guard state == .on, let b = base, let u = URL(string: b.absoluteString + "/api/nicotine") else { throw LinkError("Connect to the computer first.") }
        var r = URLRequest(url: u)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.timeoutInterval = 60      // the first request also starts the downloader
        r.httpBody = try JSONSerialization.data(withJSONObject: request)
        for attempt in 0..<2 {
            let (d, resp) = try await session.data(for: r)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 && attempt == 0 { try await login(); continue }
            if status == 404 { throw LinkError("Update DotBase on the computer (4.4.0 or newer).") }
            guard status == 200, let j = try JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw LinkError("The computer said \(status).") }
            if let e = j["error"] as? String { throw LinkError(e) }
            return j["ok"] ?? NSNull()
        }
        throw LinkError("Not signed in.")
    }

    // MARK: TV

    /// "Connect a TV": the computer accepts the TV's code for 3 minutes, then DB Music on the TV signs
    /// in to the computer by itself with this profile. Returns nil when it worked, else what went wrong.
    func pairTV(_ raw: String) async -> String? {
        let code = Self.pairCode(raw)
        guard !code.isEmpty else { return "That isn't the TV's code. It looks like ABCD-EFGH." }
        guard state == .on, let b = base, let u = URL(string: b.absoluteString + "/api/pair/offer") else {
            return "Connect to the computer first."
        }
        var r = URLRequest(url: u)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["code": code])
        for attempt in 0..<2 {
            guard let (d, resp) = try? await session.data(for: r) else { return "Can't reach the computer." }
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 && attempt == 0 { try? await login(); continue }
            if status == 200 { Haptic.success(); return nil }
            if let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let m = j["message"] as? String { return m }
            return status == 404 ? "Update DotBase on the computer (3.7.1 or newer)." : "The computer said \(status)."
        }
        return "Not signed in."
    }

    /// "ABCD-EFGH" from what the TV shows or from its QR code (dotbase://pair?code=ABCD-EFGH).
    nonisolated static func pairCode(_ s: String) -> String {
        var text = s
        if let c = URLComponents(string: s)?.queryItems?.first(where: { $0.name == "code" })?.value { text = c }
        let allowed = Set("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        let chars = text.uppercased().filter { allowed.contains($0) }
        guard chars.count == 8 else { return "" }
        return String(chars.prefix(4)) + "-" + String(chars.suffix(4))
    }

    // MARK: Library

    func loadLibrary() async throws {
        let d = try await get("/api/lib")
        guard let j = try JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw LinkError("Bad answer") }
        let music = (j["music"] as? [[String: Any]]) ?? []
        songs = music.compactMap { (m: [String: Any]) -> RemoteSong? in
            guard let id = m["id"] as? String else { return nil }
            let title = (m["title"] as? String) ?? ""
            let file = (m["file"] as? String) ?? ""
            return RemoteSong(
                id: id,
                title: title.isEmpty ? (file as NSString).deletingPathExtension : title,
                artist: ((m["artist"] as? String).flatMap { $0.isEmpty ? nil : $0 }) ?? Library.unknownArtist,
                album: ((m["album"] as? String).flatMap { $0.isEmpty ? nil : $0 }) ?? Library.unknownAlbum,
                duration: (m["duration"] as? NSNumber)?.doubleValue ?? 0,
                cover: m["cover"] as? String,
                file: file,
                size: (m["size"] as? NSNumber)?.int64Value ?? 0,
                lrc: m["lrc"] as? String,
                fav: (m["fav"] as? Bool) ?? false,
                playable: Library.audioExts.contains((file as NSString).pathExtension.lowercased())
            )
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        let pls = (j["playlists"] as? [[String: Any]]) ?? []
        playlists = pls.compactMap { (p: [String: Any]) -> RemotePlaylist? in
            let id: String
            if let s = p["id"] as? String { id = s } else if let n = p["id"] as? NSNumber { id = n.stringValue } else { id = UUID().uuidString }
            return RemotePlaylist(id: id, name: (p["name"] as? String) ?? "Playlist", tracks: (p["tracks"] as? [String]) ?? [])
        }
    }

    // MARK: Live sync (about once a second)

    private func startSync() {
        syncTask?.cancel()
        syncFailures = 0
        syncTask = Task { [weak self] in
            var beats = 0
            while !Task.isCancelled {
                guard let self, self.state == .on else { return }
                await self.syncOnce()
                beats += 1
                // Play counts again every two minutes while connected (the first time is right after connecting).
                if beats % 120 == 0 { await self.syncStats() }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    // MARK: Play counts (phone + computer)

    /// This phone's own id for the computer, so it keeps one copy of our numbers and replaces it each time.
    private var statsDevice: String {
        let d = UserDefaults.standard
        if let s = d.string(forKey: "stats.device") { return s }
        let s = UUID().uuidString
        d.set(s, forKey: "stats.device")
        return s
    }

    /// Sends this phone's own numbers and gets the computer's (its own, its TVs', other phones').
    /// Each side keeps the other's last copy and adds it to its own, so nothing is counted twice
    /// however often they connect.
    func syncStats() async {
        guard state == .on, let b = base, let u = URL(string: b.absoluteString + "/api/stats") else { return }
        let lib = Library.shared
        var mine: [String: SongStat] = [:]
        var map: [String: String] = [:]
        for t in lib.tracks {
            guard let rid = remoteID(for: t) else { continue }
            map[rid] = t.id
            // Two phone copies of one computer song add up.
            if let st = lib.ownStats[t.id], !st.isEmpty { mine[rid] = (mine[rid] ?? SongStat()).plus(st) }
        }
        let body: [String: Any] = ["device": statsDevice, "name": UIDevice.current.name, "stats": mine.mapValues(\.json)]
        var r = URLRequest(url: u)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.timeoutInterval = 20
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (d, resp) = try? await session.data(for: r) else { return }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        // An older DotBase without /api/stats: keep the last numbers we had.
        guard code == 200, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let theirs = j["stats"] as? [String: Any] else { return }
        var out: [String: PCStat] = [:]
        for (rid, v) in theirs {
            guard let e = v as? [String: Any], let st = SongStat(json: e), !st.isEmpty else { continue }
            let song = songByID[rid]
            out[rid] = PCStat(title: song?.title ?? (e["title"] as? String) ?? "Unknown",
                              artist: song?.artist ?? ((e["artist"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? Library.unknownArtist),
                              album: song?.album ?? ((e["album"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? Library.unknownAlbum),
                              stat: st)
        }
        lib.setComputerStats(out, map: map)
    }

    /// Sends what the phone plays, gets what the computer plays and any commands for the phone.
    private func syncOnce() async {
        guard let b = base, let u = URL(string: b.absoluteString + "/api/sync") else { return }
        let p = Player.shared
        let cur = p.current
        var body: [String: Any] = [
            "active": p.remoteDevice == nil && cur != nil,
            "device": UIDevice.current.name,
            "playing": p.remoteDevice == nil && p.isPlaying,
            "position": p.remoteDevice == nil ? p.currentPosition : 0,
            "duration": p.clock.duration
        ]
        if let cur {
            body["title"] = cur.title
            body["artist"] = cur.artist
            body["album"] = cur.album
            if let rid = remoteID(for: cur) { body["pcId"] = rid }
        }
        var r = URLRequest(url: u)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.timeoutInterval = 4
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let res = try? await session.data(for: r) else {
            syncFailures += 1
            if syncFailures >= 5 && p.remoteDevice != nil {
                p.leaveRemote()
                Library.shared.toast = "Lost the computer"
            }
            return
        }
        let code = (res.1 as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { try? await login(); return }
        guard code == 200, let j = try? JSONSerialization.jsonObject(with: res.0) as? [String: Any] else { return }
        syncFailures = 0
        applyNow(j["now"] as? [String: Any])
        let seen = ((j["tvs"] as? [[String: Any]]) ?? []).compactMap { (t: [String: Any]) -> RemoteTV? in
            guard let id = t["id"] as? String else { return nil }
            return RemoteTV(id: id, name: (t["name"] as? String) ?? "TV", active: (t["active"] as? Bool) ?? false,
                            playing: (t["playing"] as? Bool) ?? false, title: (t["title"] as? String) ?? "")
        }
        if seen != tvs { tvs = seen }
        for c in (j["cmds"] as? [String]) ?? [] { await run(c) }
    }

    /// A command from the computer's player bar.
    private func run(_ c: String) async {
        let p = Player.shared
        if c == "handoff" { await playOnComputer(); return }
        // "Play on iPhone" pressed on the computer: takeover:<song id>:<seconds>
        if c.hasPrefix("takeover:") {
            let parts = c.split(separator: ":").map(String.init)
            if parts.count >= 3 { await takeOver(id: parts[1], at: Double(parts[2]) ?? 0) }
            return
        }
        if c == "follow" {
            // Music started on the computer itself: stop here and follow it.
            p.enterRemote(name)
            applyNow(nil, keep: true)
            return
        }
        guard p.remoteDevice == nil else { return }
        switch c {
        case "toggle": p.toggle()
        case "play": p.play()
        case "pause": p.pause()
        case "next": p.next()
        case "prev": p.previous()
        default:
            if c.hasPrefix("seek:"), let t = Double(c.dropFirst(5)) { p.seek(t) }
        }
    }

    private func applyNow(_ n: [String: Any]?, keep: Bool = false) {
        if keep { if let v = now { mirror(v) }; return }
        guard let n else { if now != nil { now = nil }; return }
        let v = RemoteNow(
            title: (n["title"] as? String) ?? "",
            artist: (n["artist"] as? String) ?? "",
            playing: (n["playing"] as? Bool) ?? false,
            position: (n["position"] as? NSNumber)?.doubleValue ?? 0,
            duration: (n["duration"] as? NSNumber)?.doubleValue ?? 0,
            cover: n["cover"] as? String
        )
        if v != now { now = v }
        mirror(v)
    }

    /// While the computer is the active device, show its song on the phone.
    private func mirror(_ v: RemoteNow) {
        let p = Player.shared
        guard p.remoteDevice != nil, !v.title.isEmpty else { return }
        let k = Self.matchKey(v.title, v.artist)
        var track: Track?
        if let rs = songByKey[k] {
            if let lid = localID(rs), let t = Library.shared.track(lid) {
                track = t
            } else {
                let id = "pc:" + rs.id
                if let c = rs.cover { remoteCovers[id] = c }
                track = Track(id: id, title: rs.title, artist: rs.artist, album: rs.album, albumArtist: nil,
                              genre: nil, year: nil, trackNo: nil, duration: rs.duration, hasArt: rs.cover != nil,
                              size: rs.size, mtime: 0, added: 0)
            }
        } else {
            let id = "pc:" + k
            if let c = v.cover { remoteCovers[id] = c }
            track = Track(id: id, title: v.title, artist: v.artist, album: "", albumArtist: nil, genre: nil, year: nil,
                          trackNo: nil, duration: v.duration, hasArt: v.cover != nil, size: 0, mtime: 0, added: 0)
        }
        guard let track else { return }
        p.applyRemote(title: v.title, track: track, playing: v.playing, position: v.position, duration: v.duration)
    }

    func refreshNow() async {
        await syncOnce()
    }

    /// Cover for a computer-only song shown on the phone.
    func coverImage(for trackID: String) async -> UIImage? {
        guard let cid = remoteCovers[trackID], let u = mediaURL(cid) else { return nil }
        guard let res = try? await session.data(from: u) else { return nil }
        return UIImage(data: res.0)?.preparingThumbnail(of: CGSize(width: 700, height: 700))
    }

    func command(_ c: String) {
        Haptic.tap(.medium)
        Task { await post("/api/cmd", ["cmd": c]) }
    }

    // MARK: What is where

    private var phoneKeys: Set<String> {
        Set(Library.shared.tracks.map { Self.matchKey($0.title, $0.artist) })
    }

    /// The phone's copy of a computer song, if it has one.
    func localID(_ s: RemoteSong) -> String? {
        if let l = map[s.id], Library.shared.track(l) != nil { return l }
        if let same = Library.shared.tracks.first(where: { Self.sameFile(s, $0) }) { return same.id }
        return Library.shared.tracks.first { Self.matchKey($0.title, $0.artist) == s.key }?.id
    }

    func onPhone(_ s: RemoteSong) -> Bool { localID(s) != nil }

    var missingOnPhone: [RemoteSong] {
        let keys = phoneKeys
        let bySize = Dictionary(grouping: Library.shared.tracks, by: \.size)
        return songs.filter { s in
            s.playable && map[s.id].flatMap { Library.shared.track($0) } == nil && !keys.contains(s.key)
                && !(bySize[s.size] ?? []).contains { Self.sameFile(s, $0) }
        }
    }

    var missingOnComputer: [Track] {
        Library.shared.tracks.filter { remoteSong(for: $0) == nil }
    }

    func cancel() { cancelled = true }

    // MARK: Computer → phone

    private static func safe(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        let t = s.components(separatedBy: bad).joined(separator: "_").trimmingCharacters(in: .whitespacesAndNewlines)
        let u = t.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return u.isEmpty ? "_" : String(u.prefix(120))
    }

    /// Downloads songs (and their .lrc lyrics) into Music/From Computer/Artist/Album/.
    /// Returns what went wrong with the last failed song, or nil when all were copied.
    @discardableResult
    func download(_ list: [RemoteSong]) async -> String? {
        let todo = list.filter { $0.playable && !onPhone($0) }
        guard !todo.isEmpty, transfer == nil else {
            if todo.isEmpty { Library.shared.toast = "Already on this iPhone" }
            return nil
        }
        var why: String?
        cancelled = false
        transfer = Transfer(label: "Copying to iPhone", done: 0, total: todo.count)
        let lib = Library.shared
        let fm = FileManager.default
        var failed = 0
        for s in todo {
            if cancelled { break }
            let dir = lib.importDir
                .appendingPathComponent("From Computer", isDirectory: true)
                .appendingPathComponent(Self.safe(s.artist), isDirectory: true)
                .appendingPathComponent(Self.safe(s.album), isDirectory: true)
            let fileName = Self.safe(s.file.isEmpty ? s.title + ".mp3" : s.file)
            let dest = dir.appendingPathComponent(fileName)
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                if !fm.fileExists(atPath: dest.path) {
                    try await fetch(s.id, to: dest)
                }
                if let l = s.lrc {
                    let lrcDest = dest.deletingPathExtension().appendingPathExtension("lrc")
                    if !fm.fileExists(atPath: lrcDest.path) { try? await fetch(l, to: lrcDest) }
                }
                map[s.id] = Self.relativeID(dest)
            } catch {
                failed += 1
                why = Self.describe(error)
            }
            transfer?.done += 1
        }
        await lib.refresh()
        let got = (transfer?.done ?? 0) - failed
        transfer = nil
        Haptic.success()
        lib.toast = failed > 0 ? "\(got) copied, \(failed) failed" : "\(got) song\(got == 1 ? "" : "s") copied"
        return why
    }

    private func fetch(_ id: String, to dest: URL) async throws {
        guard let u = mediaURL(id) else { throw LinkError("No address") }
        for attempt in 0..<2 {
            let (tmp, resp) = try await session.download(from: u)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401 && attempt == 0 { try? FileManager.default.removeItem(at: tmp); try await login(); continue }
            guard code == 200 else { try? FileManager.default.removeItem(at: tmp); throw LinkError("HTTP \(code)") }
            try FileManager.default.moveItem(at: tmp, to: dest)
            return
        }
    }

    /// Same id the library gives the file (path relative to Documents).
    private static func relativeID(_ u: URL) -> String {
        let root = Library.shared.docs.resolvingSymlinksInPath().path
        let p = u.resolvingSymlinksInPath().path
        return p.hasPrefix(root + "/") ? String(p.dropFirst(root.count + 1)) : u.lastPathComponent
    }

    /// Copies a computer playlist: downloads what's missing, then makes (or updates) the playlist here.
    func importPlaylist(_ p: RemotePlaylist) async {
        let byID = Dictionary(songs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let list = p.tracks.compactMap { byID[$0] }
        await download(list)
        let ids = list.compactMap { localID($0) }
        Library.shared.upsertPlaylist(named: p.name, ids: ids)
        Library.shared.toast = "“\(p.name)” · \(ids.count) songs"
    }

    func importFavorites() async {
        let favs = songs.filter(\.fav)
        await download(favs)
        let ids = favs.compactMap { localID($0) }
        Library.shared.addFavorites(ids)
        Library.shared.toast = "\(ids.count) favorites"
    }

    // MARK: Hand playback over

    func remoteID(for t: Track) -> String? {
        remoteSong(for: t)?.id
    }

    /// Makes sure the computer has this song and returns its id there. Sends the file when needed.
    /// On failure it says why and returns nil.
    private func ensureOnComputer(_ t: Track) async -> String? {
        if let id = remoteID(for: t) { return id }
        // Our copy of the list can be old: the song may have been added there since we connected.
        try? await loadLibrary()
        if let id = remoteID(for: t) { return id }
        guard transfer == nil else {
            Library.shared.toast = "Still copying songs. Try again when it's done."
            return nil
        }
        let why = await send([t])
        if let id = remoteID(for: t) { return id }
        Library.shared.toast = why ?? "The computer didn't add the song to its library"
        return nil
    }

    // MARK: TVs (through the computer)

    /// Plays the iPhone's song on a TV from the same second, then pauses here.
    func playOnTV(_ tv: RemoteTV) async {
        let p = Player.shared
        guard let cur = p.current else { Library.shared.toast = "Play a song first"; return }
        let id: String
        if cur.id.hasPrefix("pc:") {
            guard let s = songByKey[Self.matchKey(cur.title, cur.artist)] else {
                Library.shared.toast = "Couldn't find that song on the computer"
                return
            }
            id = s.id
        } else {
            guard let r = await ensureOnComputer(cur) else { return }
            id = r
        }
        let pos = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), max(0, p.currentPosition))
        guard await tvCommand(tv, "takeover:\(id):\(pos)") else { return }
        if p.remoteDevice != nil { await post("/api/cmd", ["cmd": "pause"]) } else { p.pause() }
        Haptic.success()
        Library.shared.toast = "Playing on \(tv.name)"
    }

    @discardableResult
    func tvCommand(_ tv: RemoteTV, _ cmd: String) async -> Bool {
        guard let b = base, let u = URL(string: b.absoluteString + "/api/tv/cmd") else { return false }
        var r = URLRequest(url: u)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["id": tv.id, "cmd": cmd])
        for attempt in 0..<2 {
            guard let res = try? await session.data(for: r) else { break }
            let code = (res.1 as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401 && attempt == 0 { try? await login(); continue }
            if code == 200 { return true }
            break
        }
        Library.shared.toast = "\(tv.name) doesn't answer"
        return false
    }

    /// Plays the iPhone's song (and its Up Next) on the computer from the same second, then pauses here.
    /// A song the computer doesn't have is sent first.
    func playOnComputer(_ list: [Track]? = nil, position: Double? = nil) async {
        if state != .on && hasSaved { await connect() }
        guard state == .on else { Library.shared.toast = "Connect to the computer first"; return }
        let p = Player.shared
        let tracks: [Track] = list ?? ((p.current.map { [$0] } ?? []) + p.upNext.map(\.track))
        guard let cur = tracks.first, !cur.id.hasPrefix("pc:") else { return }
        let pos = position ?? p.currentPosition
        guard let first = await ensureOnComputer(cur) else { return }
        guard let b = base, let u = URL(string: b.absoluteString + "/api/play") else { return }
        let ids = [first] + tracks.dropFirst().prefix(200).compactMap { remoteID(for: $0) }
        var r = URLRequest(url: u)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["ids": ids, "position": pos])
        var ok = false
        for attempt in 0..<2 {
            guard let res = try? await session.data(for: r) else { break }
            let code = (res.1 as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401 && attempt == 0 { try? await login(); continue }
            ok = code == 200
            break
        }
        if ok {
            p.enterRemote(name)
            Haptic.success()
            Library.shared.toast = "Playing on \(name)"
            await syncOnce()
        } else {
            Library.shared.toast = "The computer couldn't play it"
        }
    }

    /// The computer handed its song over (it already paused itself): play it here from `pos`.
    private func takeOver(id: String, at pos: Double) async {
        if songByID[id] == nil { try? await loadLibrary() }
        guard let rs = songByID[id] else {
            await post("/api/cmd", ["cmd": "play"])
            Library.shared.toast = "Couldn't find that song on the computer"
            return
        }
        guard let t = await ensureOnPhone(rs) else {
            await post("/api/cmd", ["cmd": "play"])     // it paused itself; go on there
            return
        }
        let p = Player.shared
        p.leaveRemote()
        p.play([t], start: 0, shuffled: false)
        if pos > 1 { p.seek(pos) }
        Haptic.success()
        Library.shared.toast = "Playing on iPhone"
    }

    /// The phone's copy of a computer song, downloaded first when needed. Says why when it can't.
    private func ensureOnPhone(_ s: RemoteSong) async -> Track? {
        if let t = localID(s).flatMap({ Library.shared.track($0) }) { return t }
        guard s.playable else {
            Library.shared.toast = "iPhone can't play .\((s.file as NSString).pathExtension.lowercased()) files"
            return nil
        }
        guard transfer == nil else {
            Library.shared.toast = "Still copying songs. Try again when it's done."
            return nil
        }
        let why = await download([s])
        if let t = localID(s).flatMap({ Library.shared.track($0) }) { return t }
        Library.shared.toast = why ?? "Couldn't copy the song to the iPhone"
        return nil
    }

    /// Takes the computer's song over: plays it here from the same second (copies it first if needed).
    func playHere() async {
        guard let n = now else { return }
        let k = Self.matchKey(n.title, n.artist)
        if songByKey[k] == nil { try? await loadLibrary() }
        guard let rs = songByKey[k] else {
            Library.shared.toast = "Couldn't find that song on the computer"
            return
        }
        guard let t = await ensureOnPhone(rs) else { return }
        let pos = (now?.position ?? n.position)
        await post("/api/cmd", ["cmd": "pause"])
        let p = Player.shared
        p.leaveRemote()
        p.play([t], start: 0, shuffled: false)
        if pos > 1 { p.seek(pos) }
        Haptic.success()
        Library.shared.toast = "Playing on iPhone"
        await refreshNow()
    }

    // MARK: Phone → computer

    private static func q(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    }

    /// Sends songs (and their .lrc lyrics) to the computer's Music/From iPhone/ folder.
    /// Returns what went wrong with the last failed song, or nil when all were sent.
    @discardableResult
    func send(_ tracks: [Track]) async -> String? {
        guard !tracks.isEmpty, transfer == nil else {
            if tracks.isEmpty { Library.shared.toast = "The computer already has them" }
            return nil
        }
        cancelled = false
        transfer = Transfer(label: "Sending to \(name)", done: 0, total: tracks.count)
        var failed = 0
        var why: String?
        // Signs in again if the computer forgot us, before a whole song is on its way.
        _ = try? await get("/api/hello")
        for t in tracks {
            if cancelled { break }
            let src = Library.shared.url(for: t)
            let dir = Self.safe(t.displayAlbumArtist) + "/" + Self.safe(t.album)
            do {
                if let id = try await upload(src, name: src.lastPathComponent, dir: dir) { map[id] = t.id }
                let lrc = src.deletingPathExtension().appendingPathExtension("lrc")
                if FileManager.default.fileExists(atPath: lrc.path) {
                    try? await upload(lrc, name: lrc.lastPathComponent, dir: dir)
                }
            } catch {
                failed += 1
                why = Self.describe(error)
            }
            transfer?.done += 1
        }
        let sent = (transfer?.done ?? 0) - failed
        transfer = nil
        try? await loadLibrary()
        Haptic.success()
        Library.shared.toast = failed > 0 ? "\(sent) sent, \(failed) failed" : "\(sent) song\(sent == 1 ? "" : "s") sent"
        return why
    }

    /// Returns the song's id on the computer (DotBase 4.2.1 and newer tell it).
    @discardableResult
    private func upload(_ file: URL, name: String, dir: String) async throws -> String? {
        guard let b = base,
              let u = URL(string: b.absoluteString + "/api/upload?name=\(Self.q(name))&dir=\(Self.q(dir))") else {
            throw LinkError("No address")
        }
        var r = URLRequest(url: u)
        r.httpMethod = "POST"
        r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        r.timeoutInterval = 600
        for attempt in 0..<2 {
            let (d, resp) = try await session.upload(for: r, fromFile: file)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401 && attempt == 0 { try await login(); continue }
            guard code == 200 else {
                throw LinkError(code == 400 ? "The computer doesn't take .\(file.pathExtension.lowercased()) files" : "The computer said \(code).")
            }
            return (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["id"] as? String
        }
        throw LinkError("Not signed in")
    }
}
