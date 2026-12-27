import Foundation

/// A copy of a song that somebody on Soulseek offers.
struct FoundSong: Identifiable, Equatable {
    let id: String
    let name: String
    let detail: String
    let place: String
}

/// A whole album folder that somebody on Soulseek offers.
struct FoundAlbum: Identifiable, Equatable {
    let id: String
    let name: String
    let detail: String
    let place: String
}

/// What the search looks for. Kept between launches.
enum FindKind: String, CaseIterable {
    case all, songs, albums
    var title: String { self == .all ? "All" : self == .songs ? "Songs" : "Albums" }
}

/// A download on the computer.
struct RemoteDownload: Identifiable, Equatable {
    let id: String
    /// The copy that was picked first; the computer moves on to another person when that one fails.
    let origin: String
    let name: String
    let status: String
    let size: Double
    let done: Double
    let speed: Double
    let queue: Int
    let others: Int
    /// The album folder that this song is downloaded into ("" = a single song).
    let album: String
    /// Id of the finished song in the computer's library.
    let song: String?

    var finished: Bool { status == "Finished" }
    var loading: Bool { status == "Transferring" }
    var problem: Bool { !finished && !loading && status != "Queued" && status != "Getting status" }
    var progress: Double { size > 0 ? min(1, done / size) : 0 }

    var text: String {
        switch status {
        case "Finished": return song == nil ? "Downloaded, then moved or deleted" : "On the computer"
        case "Transferring":
            let rate = speed > 0 ? " · " + SongFinder.bytes(speed) + "/s" : ""
            return "\(Int(progress * 100))% of " + SongFinder.bytes(size) + rate
        case "Getting status": return "Starting…"
        case "Queued": return queue > 0 ? "Waiting, number \(queue) in the sender's line" : "Waiting for the sender"
        default: return (Self.problems[status] ?? "The sender said: " + status) + (others > 0 ? ". Trying another person…" : "")
        }
    }

    private static let problems: [String: String] = [
        "User logged off": "The sender went offline",
        "Connection timeout": "Can't reach the sender",
        "Connection closed": "The connection to the sender was lost",
        "Banned": "The sender refused",
        "Cancelled": "The sender stopped it",
        "File not shared.": "The sender doesn't have this file any more",
        "File read error.": "The sender can't read this file",
        "Pending shutdown.": "The sender is closing their app",
        "Download folder error": "The computer can't save it. Is the disk full?",
        "Local file error": "The computer can't save it. Is the disk full?",
    ]
}

/// Songs that aren't on the phone: DotBase on the computer finds lossless copies and downloads
/// them; songs asked for here are then copied to the phone.
@MainActor
final class SongFinder: ObservableObject {
    static let shared = SongFinder()

    /// The search that was asked for ("" = none yet).
    @Published private(set) var query = ""
    @Published private(set) var found: [FoundSong] = []
    @Published private(set) var albums: [FoundAlbum] = []
    /// The computer thinks an album was asked for ("artist album"), so albums come first.
    @Published private(set) var albumFirst = false
    /// Albums whose list of songs the computer is still getting, and ones that may miss songs.
    @Published private(set) var listing: Set<String> = []
    @Published private(set) var partial: Set<String> = []
    /// The album that was just picked here, to show its progress under the search.
    @Published private(set) var picked = ""
    @Published var kind: FindKind = FindKind(rawValue: UserDefaults.standard.string(forKey: "find.kind") ?? "") ?? .all {
        didSet { UserDefaults.standard.set(kind.rawValue, forKey: "find.kind") }
    }
    /// MP3 and other smaller files too, not only lossless ones.
    @Published var everything = UserDefaults.standard.bool(forKey: "find.everything") {
        didSet {
            UserDefaults.standard.set(everything, forKey: "find.everything")
            fresh = true
            start()
        }
    }
    @Published private(set) var lossy = 0
    @Published private(set) var searched = false
    @Published private(set) var downloads: [RemoteDownload] = []
    /// signed_out, refused, connecting, online, offline, elsewhere ("" = not known yet)
    @Published private(set) var account = ""
    @Published private(set) var error = ""

    private var search: Int?
    private var fresh = false
    /// Picked on this phone and not copied over yet → how many times in a row the computer didn't list it.
    private var wanted: [String: Int] = [:]
    /// Albums picked on this phone: their songs come over as they finish.
    private var wantedAlbums: [String: Int] = [:]
    private var loop: Task<Void, Never>?
    /// Pages that show downloads right now.
    private var viewers = 0

    nonisolated static func bytes(_ n: Double) -> String {
        n >= 1e9 ? String(format: "%.1f GB", n / 1e9) : n >= 1e6 ? String(format: "%.0f MB", n / 1e6) : String(format: "%.0f KB", n / 1e3)
    }

    /// The download that belongs to what was found.
    var current: RemoteDownload? {
        downloads.last { d in d.album.isEmpty && found.contains { $0.id == d.origin || $0.id == d.id } }
    }

    /// The songs of the album that was just picked under the search.
    var currentAlbum: [RemoteDownload] { picked.isEmpty ? [] : downloads.filter { $0.album == picked } }

    /// The list as the page shows it: a single song, or all songs of one album, newest first.
    var groups: [[RemoteDownload]] {
        var order: [String] = []
        var by: [String: [RemoteDownload]] = [:]
        for d in downloads {
            let k = d.album.isEmpty ? "s:" + d.id : "a:" + d.album
            if by[k] == nil { order.append(k) }
            by[k, default: []].append(d)
        }
        return order.reversed().compactMap { by[$0] }
    }

    func appear() {
        viewers += 1
        start()
    }

    func disappear() { viewers = max(0, viewers - 1) }

    func find(_ text: String) {
        query = text
        found = []
        albums = []
        picked = ""
        lossy = 0
        searched = false
        search = nil
        error = ""
        start()
    }

    func download(_ f: FoundSong) {
        guard let search else { return }
        wanted[f.id] = 0
        run(["op": "download", "search": search, "id": f.id])
    }

    /// The whole folder that this song is in.
    func downloadWhole(_ f: FoundSong) {
        guard let search else { return }
        run(["op": "download", "search": search, "id": f.id, "whole": true], album: true)
    }

    func download(_ a: FoundAlbum) {
        guard let search else { return }
        run(["op": "download", "search": search, "album": a.id], album: true)
    }

    func retry(album: String) { run(["op": "retry", "album": album]) }

    func remove(album: String) {
        wantedAlbums[album] = nil
        run(["op": "remove", "album": album])
    }

    func retry(_ d: RemoteDownload) {
        wanted[d.origin] = 0
        run(["op": "retry", "id": d.id])
    }

    func remove(_ d: RemoteDownload) {
        wanted[d.origin] = nil
        run(["op": "remove", "id": d.id])
    }

    func reconnect() { run(["op": "connect"]) }

    private func run(_ request: [String: Any], album: Bool = false) {
        Haptic.tap(.medium)
        Task {
            do {
                let answer = try await ComputerLink.shared.nicotine(request)
                if album, let name = answer as? String, !name.isEmpty {
                    picked = name
                    wantedAlbums[name] = 0
                }
            } catch {
                Library.shared.toast = error.localizedDescription
            }
            start()
        }
    }

    /// Asks the computer about once a second while something is shown or on its way to the phone.
    private func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while let self, self.viewers > 0 || !self.wanted.isEmpty || !self.wantedAlbums.isEmpty {
                guard ComputerLink.shared.state == .on else { break }
                await self.step()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            self?.loop = nil
        }
    }

    private func step() async {
        let link = ComputerLink.shared
        do {
            guard let s = try await link.nicotine(["op": "state"]) as? [String: Any] else { return }
            account = (s["state"] as? String) ?? ""
            downloads = ((s["downloads"] as? [[String: Any]]) ?? []).compactMap(Self.parseDownload)
            listing = Set((s["listing"] as? [String]) ?? [])
            partial = Set((s["partial"] as? [String]) ?? [])
            if account == "online", !query.isEmpty, !searched || fresh { try await look(link) }
            error = ""
        } catch {
            self.error = error.localizedDescription
        }
        await copyFinished(link)
    }

    private func look(_ link: ComputerLink) async throws {
        let q = query
        guard let search else {
            let id = try await link.nicotine(["op": "search", "text": q]) as? Int
            if q == query { self.search = id }
            return
        }
        let all = everything
        fresh = false
        guard let r = try await link.nicotine(["op": "results", "search": search, "everything": all]) as? [String: Any],
              q == query, all == everything else { return }
        found = ((r["found"] as? [[String: Any]]) ?? []).compactMap(Self.parseSong)
        albums = ((r["albums"] as? [[String: Any]]) ?? []).compactMap(Self.parseAlbum)
        albumFirst = (r["first"] as? String) == "album"
        lossy = (r["lossy"] as? Int) ?? 0
        searched = (r["done"] as? Bool) ?? false
    }

    /// Finished songs that were asked for on this phone come over by themselves.
    private func copyFinished(_ link: ComputerLink) async {
        let listed = Set(downloads.map(\.origin))
        for (id, missed) in wanted { wanted[id] = listed.contains(id) ? 0 : missed < 5 ? missed + 1 : nil }
        let albumsHere = Set(downloads.map(\.album))
        for (name, missed) in wantedAlbums {
            wantedAlbums[name] = albumsHere.contains(name) || listing.contains(name) ? 0 : missed < 5 ? missed + 1 : nil
        }
        let albumSongs = downloads.filter { $0.finished && !$0.album.isEmpty && wantedAlbums[$0.album] != nil }
        let ready = downloads.filter { $0.finished && wanted[$0.origin] != nil }
        guard !ready.isEmpty || !albumSongs.isEmpty, link.transfer == nil else { return }
        try? await link.loadLibrary()
        for d in ready {
            guard let id = d.song else { wanted[d.origin] = nil; continue }
            // The computer needs a moment to add the new file to its library.
            guard let s = link.songs.first(where: { $0.id == id }) else { continue }
            wanted[d.origin] = nil
            await link.download([s])
        }
        // Album songs: the ones that are done, each time; the album stops being watched once it is all here.
        let songs = albumSongs.compactMap { d in link.songs.first { $0.id == d.song } }.filter { !link.onPhone($0) }
        if !songs.isEmpty { await link.download(songs) }
        for name in Set(albumSongs.map(\.album)) {
            let all = downloads.filter { $0.album == name }
            let here = all.allSatisfy { d in d.finished && link.songs.first { $0.id == d.song }.map { link.onPhone($0) } == true }
            if here && !listing.contains(name) { wantedAlbums[name] = nil }
        }
    }

    private static func number(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }

    private static func clean(_ s: String) -> String {
        let t = s.replacingOccurrences(of: "^\\d{1,3}\\s*[-._ ]\\s*", with: "", options: .regularExpression)
        return t.isEmpty ? s : t
    }

    /// "FLAC · 16-bit / 44.1 kHz" or "MP3 · 320 kbps"
    private static func quality(_ j: [String: Any]) -> [String] {
        var detail = [((j["ext"] as? String) ?? "").uppercased()]
        let bits = Int(number(j["bits"])), rate = number(j["rate"]) / 1000, kbps = Int(number(j["bitrate"]))
        if (j["lossless"] as? Bool) == false {
            if kbps > 0 { detail.append("\(kbps) kbps") }
        } else if rate > 0 {
            let khz = String(format: "%g kHz", (rate * 10).rounded() / 10)
            detail.append(bits > 0 ? "\(bits)-bit / " + khz : khz)
        }
        return detail
    }

    private static func wait(_ j: [String: Any]) -> String {
        let queue = Int(number(j["queue"]))
        return (j["free"] as? Bool) == true ? "Ready to send" : queue > 0 ? "\(queue) waiting" : "Busy"
    }

    private static func parseAlbum(_ j: [String: Any]) -> FoundAlbum? {
        guard let id = j["id"] as? String, let name = j["name"] as? String else { return nil }
        let songs = Int(number(j["songs"]))
        var detail = ["\(songs) songs"] + quality(j)
        detail.append(bytes(number(j["size"])))
        if number(j["duration"]) > 0 { detail.append(fmtTime(number(j["duration"]))) }
        let folder = (j["folder"] as? String) ?? ""
        return FoundAlbum(id: id, name: name, detail: detail.joined(separator: " · "),
                          place: folder.isEmpty ? wait(j) : wait(j) + " · " + folder)
    }

    private static func parseSong(_ j: [String: Any]) -> FoundSong? {
        guard let id = j["id"] as? String, let name = j["name"] as? String else { return nil }
        var detail = quality(j)
        detail.append(bytes(number(j["size"])))
        if number(j["duration"]) > 0 { detail.append(fmtTime(number(j["duration"]))) }
        let folder = (j["folder"] as? String) ?? ""
        return FoundSong(id: id, name: clean(name), detail: detail.joined(separator: " · "),
                         place: folder.isEmpty ? wait(j) : wait(j) + " · " + folder)
    }

    private static func parseDownload(_ j: [String: Any]) -> RemoteDownload? {
        guard let id = j["id"] as? String, let name = j["name"] as? String else { return nil }
        return RemoteDownload(
            id: id, origin: (j["origin"] as? String) ?? id, name: clean((name as NSString).deletingPathExtension),
            status: (j["status"] as? String) ?? "Queued", size: number(j["size"]), done: number(j["done"]),
            speed: number(j["speed"]), queue: Int(number(j["queue"])), others: Int(number(j["others"])),
            album: (j["album"] as? String) ?? "", song: j["song"] as? String
        )
    }
}
