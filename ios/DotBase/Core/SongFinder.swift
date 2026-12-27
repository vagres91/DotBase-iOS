import Foundation

/// A lossless copy of a song that somebody on Soulseek offers.
struct FoundSong: Identifiable, Equatable {
    let id: String
    let name: String
    let detail: String
    let place: String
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
    @Published private(set) var lossy = 0
    @Published private(set) var searched = false
    @Published private(set) var downloads: [RemoteDownload] = []
    /// signed_out, refused, connecting, online, offline, elsewhere ("" = not known yet)
    @Published private(set) var account = ""
    @Published private(set) var error = ""

    private var search: Int?
    /// Picked on this phone and not copied over yet → how many times in a row the computer didn't list it.
    private var wanted: [String: Int] = [:]
    private var loop: Task<Void, Never>?
    /// Pages that show downloads right now.
    private var viewers = 0

    nonisolated static func bytes(_ n: Double) -> String {
        n >= 1e9 ? String(format: "%.1f GB", n / 1e9) : n >= 1e6 ? String(format: "%.0f MB", n / 1e6) : String(format: "%.0f KB", n / 1e3)
    }

    /// The download that belongs to what was found.
    var current: RemoteDownload? {
        downloads.last { d in found.contains { $0.id == d.origin || $0.id == d.id } }
    }

    func appear() {
        viewers += 1
        start()
    }

    func disappear() { viewers = max(0, viewers - 1) }

    func find(_ text: String) {
        query = text
        found = []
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

    func retry(_ d: RemoteDownload) {
        wanted[d.origin] = 0
        run(["op": "retry", "id": d.id])
    }

    func remove(_ d: RemoteDownload) {
        wanted[d.origin] = nil
        run(["op": "remove", "id": d.id])
    }

    func reconnect() { run(["op": "connect"]) }

    private func run(_ request: [String: Any]) {
        Haptic.tap(.medium)
        Task {
            do {
                _ = try await ComputerLink.shared.nicotine(request)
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
            while let self, self.viewers > 0 || !self.wanted.isEmpty {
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
            if account == "online", !query.isEmpty, !searched { try await look(link) }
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
        guard let r = try await link.nicotine(["op": "results", "search": search]) as? [String: Any], q == query else { return }
        found = ((r["found"] as? [[String: Any]]) ?? []).compactMap(Self.parseSong)
        lossy = (r["lossy"] as? Int) ?? 0
        searched = (r["done"] as? Bool) ?? false
    }

    /// Finished songs that were asked for on this phone come over by themselves.
    private func copyFinished(_ link: ComputerLink) async {
        let listed = Set(downloads.map(\.origin))
        for (id, missed) in wanted { wanted[id] = listed.contains(id) ? 0 : missed < 5 ? missed + 1 : nil }
        let ready = downloads.filter { $0.finished && wanted[$0.origin] != nil }
        guard !ready.isEmpty, link.transfer == nil else { return }
        try? await link.loadLibrary()
        for d in ready {
            guard let id = d.song else { wanted[d.origin] = nil; continue }
            // The computer needs a moment to add the new file to its library.
            guard let s = link.songs.first(where: { $0.id == id }) else { continue }
            wanted[d.origin] = nil
            await link.download([s])
        }
    }

    private static func number(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }

    private static func clean(_ s: String) -> String {
        let t = s.replacingOccurrences(of: "^\\d{1,3}\\s*[-._ ]\\s*", with: "", options: .regularExpression)
        return t.isEmpty ? s : t
    }

    private static func parseSong(_ j: [String: Any]) -> FoundSong? {
        guard let id = j["id"] as? String, let name = j["name"] as? String else { return nil }
        var detail = [((j["ext"] as? String) ?? "").uppercased()]
        let bits = Int(number(j["bits"])), rate = number(j["rate"]) / 1000
        if rate > 0 {
            let khz = String(format: "%g kHz", (rate * 10).rounded() / 10)
            detail.append(bits > 0 ? "\(bits)-bit / " + khz : khz)
        }
        detail.append(bytes(number(j["size"])))
        if number(j["duration"]) > 0 { detail.append(fmtTime(number(j["duration"]))) }
        let queue = Int(number(j["queue"]))
        let wait = (j["free"] as? Bool) == true ? "Ready to send" : queue > 0 ? "\(queue) waiting" : "Busy"
        let folder = (j["folder"] as? String) ?? ""
        return FoundSong(id: id, name: clean(name), detail: detail.joined(separator: " · "),
                         place: folder.isEmpty ? wait : wait + " · " + folder)
    }

    private static func parseDownload(_ j: [String: Any]) -> RemoteDownload? {
        guard let id = j["id"] as? String, let name = j["name"] as? String else { return nil }
        return RemoteDownload(
            id: id, origin: (j["origin"] as? String) ?? id, name: clean((name as NSString).deletingPathExtension),
            status: (j["status"] as? String) ?? "Queued", size: number(j["size"]), done: number(j["done"]),
            speed: number(j["speed"]), queue: Int(number(j["queue"])), others: Int(number(j["others"])),
            song: j["song"] as? String
        )
    }
}
