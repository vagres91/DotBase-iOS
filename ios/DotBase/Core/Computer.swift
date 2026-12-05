import Foundation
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

/// Talks to DotBase on the computer over Wi-Fi (Settings → Phone access on the computer).
/// No database or account: the phone logs in with the computer's PIN and copies files directly.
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
    @Published var pin: String { didSet { UserDefaults.standard.set(pin, forKey: "pc.pin") } }
    @Published private(set) var state: LinkState = .off
    @Published private(set) var name = "Computer"
    @Published private(set) var songs: [RemoteSong] = []
    @Published private(set) var playlists: [RemotePlaylist] = []
    @Published private(set) var now: RemoteNow?
    @Published private(set) var transfer: Transfer?
    /// Set when the app is opened from the computer's QR code, so the Computer page shows up.
    @Published var openPage = false

    /// Computer song id → phone song id, for songs this phone downloaded.
    private var map: [String: String] {
        didSet { UserDefaults.standard.set(map, forKey: "pc.map") }
    }
    private var cancelled = false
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
        pin = d.string(forKey: "pc.pin") ?? ""
        map = (d.dictionary(forKey: "pc.map") as? [String: String]) ?? [:]
    }

    var hasSaved: Bool { !host.isEmpty && !pin.isEmpty }

    nonisolated static func matchKey(_ title: String, _ artist: String) -> String {
        (title + "\u{1}" + artist).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespaces)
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

    /// dbmusic://connect?h=192.168.1.5:8765&pin=123456 — from the QR code on the computer.
    func handle(url: URL) {
        guard url.scheme?.lowercased() == "dbmusic",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return }
        if let h = items.first(where: { $0.name == "h" })?.value { host = h }
        if let p = items.first(where: { $0.name == "pin" })?.value { pin = p }
        openPage = true
        Task { await connect() }
    }

    func connect() async {
        guard base != nil else { state = .failed("Type the address shown on the computer."); return }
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
            Haptic.success()
        } catch {
            state = .failed(Self.describe(error))
        }
    }

    func disconnect() {
        state = .off
        songs = []
        playlists = []
        now = nil
        if let b = base, let cookies = HTTPCookieStorage.shared.cookies(for: b) {
            cookies.forEach { HTTPCookieStorage.shared.deleteCookie($0) }
        }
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
        r.httpBody = try JSONSerialization.data(withJSONObject: ["pin": pin.trimmingCharacters(in: .whitespaces)])
        let (_, resp) = try await session.data(for: r)
        switch (resp as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: return
        case 403: throw LinkError("Wrong PIN.")
        case 429: throw LinkError("Too many wrong PINs. Wait a minute.")
        default: throw LinkError("This doesn't look like DotBase.")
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

    func refreshNow() async {
        guard state == .on, let d = try? await get("/api/now"),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
        guard let n = j["now"] as? [String: Any] else { if now != nil { now = nil }; return }
        let v = RemoteNow(
            title: (n["title"] as? String) ?? "",
            artist: (n["artist"] as? String) ?? "",
            playing: (n["playing"] as? Bool) ?? false,
            position: (n["position"] as? NSNumber)?.doubleValue ?? 0,
            duration: (n["duration"] as? NSNumber)?.doubleValue ?? 0,
            cover: n["cover"] as? String
        )
        if v != now { now = v }
    }

    func command(_ c: String) {
        Haptic.tap(.medium)
        Task {
            await post("/api/cmd", ["cmd": c])
            try? await Task.sleep(nanoseconds: 300_000_000)
            await refreshNow()
        }
    }

    // MARK: What is where

    private var phoneKeys: Set<String> {
        Set(Library.shared.tracks.map { Self.matchKey($0.title, $0.artist) })
    }

    /// The phone's copy of a computer song, if it has one.
    func localID(_ s: RemoteSong) -> String? {
        if let l = map[s.id], Library.shared.track(l) != nil { return l }
        return Library.shared.tracks.first { Self.matchKey($0.title, $0.artist) == s.key }?.id
    }

    func onPhone(_ s: RemoteSong) -> Bool { localID(s) != nil }

    var missingOnPhone: [RemoteSong] {
        let keys = phoneKeys
        return songs.filter { $0.playable && map[$0.id].flatMap { Library.shared.track($0) } == nil && !keys.contains($0.key) }
    }

    var missingOnComputer: [Track] {
        let keys = Set(songs.map(\.key))
        return Library.shared.tracks.filter { !keys.contains(Self.matchKey($0.title, $0.artist)) }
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
    func download(_ list: [RemoteSong]) async {
        let todo = list.filter { $0.playable && !onPhone($0) }
        guard !todo.isEmpty, transfer == nil else {
            if todo.isEmpty { Library.shared.toast = "Already on this iPhone" }
            return
        }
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
            }
            transfer?.done += 1
        }
        await lib.refresh()
        let got = (transfer?.done ?? 0) - failed
        transfer = nil
        Haptic.success()
        lib.toast = failed > 0 ? "\(got) copied, \(failed) failed" : "\(got) song\(got == 1 ? "" : "s") copied"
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
        let k = Self.matchKey(t.title, t.artist)
        return songs.first { $0.key == k }?.id
    }

    /// Plays the iPhone's song (and its Up Next) on the computer from the same second, then pauses here.
    /// A song the computer doesn't have is sent first.
    func playOnComputer() async {
        if state != .on && hasSaved { await connect() }
        guard state == .on else { Library.shared.toast = "Connect to the computer first"; return }
        let p = Player.shared
        guard let cur = p.current else { return }
        let pos = p.currentPosition
        if remoteID(for: cur) == nil { await send([cur]) }
        guard let first = remoteID(for: cur), let b = base, let u = URL(string: b.absoluteString + "/api/play") else {
            Library.shared.toast = "Couldn't send the song"
            return
        }
        let ids = [first] + p.upNext.prefix(200).compactMap { remoteID(for: $0.track) }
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
            p.pause()
            Haptic.success()
            Library.shared.toast = "Playing on \(name)"
            try? await Task.sleep(nanoseconds: 800_000_000)
            await refreshNow()
        } else {
            Library.shared.toast = "The computer couldn't play it"
        }
    }

    /// Takes the computer's song over: plays it here from the same second (copies it first if needed).
    func playHere() async {
        guard let n = now else { return }
        let k = Self.matchKey(n.title, n.artist)
        guard let rs = songs.first(where: { $0.key == k }) else {
            Library.shared.toast = "Couldn't find that song on the computer"
            return
        }
        if !onPhone(rs) { await download([rs]) }
        guard let lid = localID(rs), let t = Library.shared.track(lid) else { return }
        await post("/api/cmd", ["cmd": "pause"])
        let p = Player.shared
        p.play([t], start: 0, shuffled: false)
        if n.position > 1 { p.seek(n.position) }
        Haptic.success()
        Library.shared.toast = "Playing on iPhone"
        await refreshNow()
    }

    // MARK: Phone → computer

    private static func q(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    }

    /// Sends songs (and their .lrc lyrics) to the computer's Music/From iPhone/ folder.
    func send(_ tracks: [Track]) async {
        guard !tracks.isEmpty, transfer == nil else {
            if tracks.isEmpty { Library.shared.toast = "The computer already has them" }
            return
        }
        cancelled = false
        transfer = Transfer(label: "Sending to \(name)", done: 0, total: tracks.count)
        var failed = 0
        for t in tracks {
            if cancelled { break }
            let src = Library.shared.url(for: t)
            let dir = Self.safe(t.displayAlbumArtist) + "/" + Self.safe(t.album)
            do {
                try await upload(src, name: src.lastPathComponent, dir: dir)
                let lrc = src.deletingPathExtension().appendingPathExtension("lrc")
                if FileManager.default.fileExists(atPath: lrc.path) {
                    try? await upload(lrc, name: lrc.lastPathComponent, dir: dir)
                }
            } catch {
                failed += 1
            }
            transfer?.done += 1
        }
        let sent = (transfer?.done ?? 0) - failed
        transfer = nil
        try? await loadLibrary()
        Haptic.success()
        Library.shared.toast = failed > 0 ? "\(sent) sent, \(failed) failed" : "\(sent) song\(sent == 1 ? "" : "s") sent"
    }

    private func upload(_ file: URL, name: String, dir: String) async throws {
        guard let b = base,
              let u = URL(string: b.absoluteString + "/api/upload?name=\(Self.q(name))&dir=\(Self.q(dir))") else {
            throw LinkError("No address")
        }
        var r = URLRequest(url: u)
        r.httpMethod = "POST"
        r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        r.timeoutInterval = 600
        for attempt in 0..<2 {
            let (_, resp) = try await session.upload(for: r, fromFile: file)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401 && attempt == 0 { try await login(); continue }
            guard code == 200 else { throw LinkError("HTTP \(code)") }
            return
        }
    }
}
