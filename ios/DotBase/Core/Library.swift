import Foundation
import AVFoundation
import UIKit
import SwiftUI

@MainActor
final class Library: ObservableObject {
    static let shared = Library()
    nonisolated static let audioExts: Set<String> = ["mp3", "m4a", "m4b", "aac", "flac", "wav", "aif", "aiff", "caf", "alac"]
    nonisolated static let unknownArtist = "Unknown Artist"
    nonisolated static let unknownAlbum = "Unknown Album"

    @Published private(set) var tracks: [Track] = [] { didSet { rebuildGroups() } }
    @Published private(set) var albums: [Album] = []
    @Published private(set) var artists: [Artist] = []
    @Published private(set) var playlists: [Playlist] = []
    /// Plays per song as every screen shows them: this phone's own plus the computer's (see Stats.swift).
    @Published private(set) var plays: [String: Int] = [:]
    /// This phone's own numbers per song (stats.json). Sent to the computer, never mixed with its numbers.
    private(set) var own: [String: SongStat] = [:]
    /// The computer's numbers (its own, its TVs', other phones'), as it last sent them: computer id → numbers.
    @Published private(set) var pcStats: [String: PCStat] = [:]
    /// Computer id → phone song id, for the computer songs this phone also has.
    private var pcToPhone: [String: String] = [:]
    private var statsDirty = false
    private var statsSaveAt = Date.distantPast
    @Published private(set) var favorites: Set<String> = []
    @Published private(set) var scanning = false
    /// The same song stored more than once, best copy first (see Duplicates.swift).
    @Published private(set) var dupes: [DupeGroup] = []
    private var dupeIgnore: Set<String> = []
    @Published var toast: String?

    let docs: URL
    let importDir: URL
    private let dataDir: URL
    let artDir: URL
    private var byID: [String: Track] = [:]

    private init() {
        let fm = FileManager.default
        docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        importDir = docs.appendingPathComponent("Music", isDirectory: true)
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DotBase", isDirectory: true)
        dataDir = support
        artDir = support.appendingPathComponent("art", isDirectory: true)
        try? fm.createDirectory(at: importDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: artDir, withIntermediateDirectories: true)

        tracks = read([Track].self, "library.json") ?? []
        dupeIgnore = Set(read([String].self, "dupe-ignore.json") ?? [])
        rebuildGroups()
        byID = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        playlists = read([Playlist].self, "playlists.json") ?? []
        loadStats()
        favorites = Set(read([String].self, "favorites.json") ?? [])
        try? fm.createDirectory(at: support.appendingPathComponent("covers", isDirectory: true), withIntermediateDirectories: true)
        Task { await refresh() }
    }

    // MARK: Lookup

    func url(for t: Track) -> URL { docs.appendingPathComponent(t.id) }
    func track(_ id: String) -> Track? { byID[id] }
    func artURL(_ t: Track) -> URL? {
        t.hasArt && !t.id.hasPrefix("pc:") ? artDir.appendingPathComponent(Library.artName(t.id)) : nil
    }

    nonisolated static func artName(_ id: String) -> String {
        var h: UInt64 = 1469598103934665603
        for b in id.utf8 { h ^= UInt64(b); h = h &* 1099511628211 }
        return String(h, radix: 16) + ".jpg"
    }

    private func rebuildGroups() {
        albums = Library.makeAlbums(tracks)
        artists = Library.makeArtists(tracks)
        let before = Set(dupes.map(\.id))
        dupes = Dupes.find(tracks, ignore: dupeIgnore)
        let fresh = dupes.filter { !before.contains($0.id) }
        // Warn when a scan finds new duplicates (not on every launch: Home shows the banner).
        if !before.isEmpty || scannedOnce, !fresh.isEmpty {
            let n = fresh.reduce(0) { $0 + $1.copies.count - 1 }
            toast = n == 1 ? "A song is in your library twice" : "\(n) songs are in your library twice"
        }
    }
    private var scannedOnce = false

    var dupeExtra: Int { dupes.reduce(0) { $0 + $1.copies.count - 1 } }

    /// "Not duplicates": this group is never shown again.
    func ignoreDupes(_ g: DupeGroup) {
        dupeIgnore.insert(g.id)
        write(Array(dupeIgnore), "dupe-ignore.json")
        dupes.removeAll { $0.id == g.id }
    }

    /// Deletes the copies in `remove` (song id → id of the copy that stays). Favorites,
    /// playlists and play counts move to the copy that stays. iPhone has no trash: the UI asks first.
    func removeDuplicates(_ remove: [String: String]) {
        let fm = FileManager.default
        for (from, to) in remove {
            guard let t = byID[from], byID[to] != nil, from != to else { continue }
            let u = url(for: t)
            try? fm.removeItem(at: u)
            try? fm.removeItem(at: u.deletingPathExtension().appendingPathExtension("lrc"))
            if let a = artURL(t) { try? fm.removeItem(at: a) }
            if favorites.remove(from) != nil { favorites.insert(to) }
            if let st = own.removeValue(forKey: from) { own[to] = (own[to] ?? SongStat()).plus(st) }
            for i in playlists.indices {
                var next: [String] = []
                for id in playlists[i].trackIDs {
                    let y = id == from ? to : id
                    if !next.contains(y) { next.append(y) }
                }
                playlists[i].trackIDs = next
            }
            byID[from] = nil
            Player.shared.removeEverywhere(from)
        }
        tracks.removeAll { remove[$0.id] != nil && byID[$0.id] == nil }
        write(tracks, "library.json")
        write(Array(favorites), "favorites.json")
        saveStats()
        rebuildPlays()
        savePlaylists()
        Haptic.success()
        toast = remove.count == 1 ? "1 duplicate removed" : "\(remove.count) duplicates removed"
    }

    private static func makeAlbums(_ tracks: [Track]) -> [Album] {
        let groups = Dictionary(grouping: tracks) { $0.displayAlbumArtist + "\u{1}" + $0.album }
        return groups.map { key, list in
            let sorted = list.sorted { ($0.trackNo ?? 999, $0.title) < ($1.trackNo ?? 999, $1.title) }
            return Album(id: key, title: list[0].album, artist: list[0].displayAlbumArtist, tracks: sorted)
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private static func makeArtists(_ tracks: [Track]) -> [Artist] {
        Dictionary(grouping: tracks, by: \.artist)
            .map { Artist(name: $0.key, tracks: $0.value.sorted { $0.album == $1.album ? ($0.trackNo ?? 999) < ($1.trackNo ?? 999) : $0.album < $1.album }) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: Scan

    func refresh() async {
        // A song that just arrived must be in the list when this returns: wait for a running scan, then look again.
        while scanning { try? await Task.sleep(nanoseconds: 100_000_000) }
        scanning = true
        defer { scanning = false }
        let root = docs
        let found = await Task.detached(priority: .utility) { Library.listAudio(root) }.value
        var next: [Track] = []
        var changed = found.count != tracks.count
        for f in found {
            if let old = byID[f.id], old.size == f.size, old.mtime == f.mtime { next.append(old); continue }
            let art = artDir.appendingPathComponent(Library.artName(f.id))
            var t = await Library.readMeta(f, artFile: art)
            if let old = byID[f.id] { t.added = old.added }
            next.append(t)
            changed = true
        }
        defer { scannedOnce = true }
        guard changed else { return }
        tracks = next.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        byID = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        write(tracks, "library.json")
    }

    nonisolated static func listAudio(_ root: URL) -> [FoundFile] {
        let fm = FileManager.default
        let rootPath = root.resolvingSymlinksInPath().path
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let en = fm.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [] }
        var out: [FoundFile] = []
        for case let u as URL in en {
            guard audioExts.contains(u.pathExtension.lowercased()) else { continue }
            let v = try? u.resourceValues(forKeys: Set(keys))
            guard v?.isRegularFile == true else { continue }
            let p = u.resolvingSymlinksInPath().path
            guard p.hasPrefix(rootPath + "/") else { continue }
            out.append(FoundFile(id: String(p.dropFirst(rootPath.count + 1)), url: u,
                                 size: Int64(v?.fileSize ?? 0),
                                 mtime: v?.contentModificationDate?.timeIntervalSince1970 ?? 0))
        }
        return out
    }

    nonisolated static func readMeta(_ f: FoundFile, artFile: URL) async -> Track {
        let asset = AVURLAsset(url: f.url)
        var title = f.url.deletingPathExtension().lastPathComponent
        var artist = unknownArtist
        var album = unknownAlbum
        var albumArtist: String?
        var genre: String?
        var year: String?
        var trackNo: Int?
        var hasArt = false
        var duration = 0.0
        var gotTitle = false

        if let d = try? await asset.load(.duration), d.seconds.isFinite { duration = d.seconds }
        var items: [AVMetadataItem] = []
        if let c = try? await asset.load(.commonMetadata) { items += c }
        if let formats = try? await asset.load(.availableMetadataFormats) {
            for fmt in formats {
                if let m = try? await asset.loadMetadata(for: fmt) { items += m }
            }
        }
        for item in items {
            let key = item.commonKey
            let ident = item.identifier
            if key == .commonKeyArtwork {
                if !hasArt, let data = try? await item.load(.dataValue) { hasArt = saveArt(data, to: artFile) }
                continue
            }
            guard let s = try? await item.load(.stringValue) else {
                if ident == .iTunesMetadataTrackNumber, let d = try? await item.load(.dataValue), d.count >= 4 {
                    let n = Int(d[d.startIndex + 2]) << 8 | Int(d[d.startIndex + 3])
                    if n > 0 { trackNo = n }
                }
                continue
            }
            let v = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if v.isEmpty { continue }
            if key == .commonKeyTitle { title = v; gotTitle = true }
            else if key == .commonKeyArtist { artist = v }
            else if key == .commonKeyAlbumName { album = v }
            else if key == .commonKeyType { genre = v }
            else if key == .commonKeyCreationDate { year = String(v.prefix(4)) }
            if ident == .iTunesMetadataAlbumArtist || ident == .id3MetadataBand { albumArtist = v }
            if ident == .id3MetadataTrackNumber, let n = Int(v.split(separator: "/").first ?? "") { trackNo = n }
            if ident == .id3MetadataYear || ident == .id3MetadataRecordingTime || ident == .iTunesMetadataReleaseDate {
                year = String(v.prefix(4))
            }
        }
        // No tags (common with FLAC): use "Artist - Title" from the file name.
        if !gotTitle && artist == unknownArtist {
            let parts = title.components(separatedBy: " - ")
            if parts.count >= 2 {
                artist = parts[0].trimmingCharacters(in: .whitespaces)
                title = parts.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespaces)
            }
        }
        // No embedded cover: look for cover.jpg / folder.jpg next to the song.
        if !hasArt {
            let dir = f.url.deletingLastPathComponent()
            for name in ["cover.jpg", "cover.png", "folder.jpg", "folder.png", "front.jpg", "Cover.jpg", "Folder.jpg", "AlbumArt.jpg"] {
                if let d = try? Data(contentsOf: dir.appendingPathComponent(name)), saveArt(d, to: artFile) { hasArt = true; break }
            }
        }
        return Track(id: f.id, title: title, artist: artist, album: album, albumArtist: albumArtist,
                     genre: genre, year: year, trackNo: trackNo, duration: duration, hasArt: hasArt,
                     size: f.size, mtime: f.mtime, added: Date().timeIntervalSince1970)
    }

    nonisolated static func saveArt(_ data: Data, to file: URL) -> Bool {
        guard let img = UIImage(data: data), img.size.width > 0 else { return false }
        let s: CGFloat = min(CGFloat(1), CGFloat(700) / max(img.size.width, img.size.height))
        let size = CGSize(width: (img.size.width * s).rounded(), height: (img.size.height * s).rounded())
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        let out = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            img.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let jpg = out.jpegData(compressionQuality: 0.85) else { return false }
        return (try? jpg.write(to: file, options: .atomic)) != nil
    }

    // MARK: Import / delete

    func importFiles(_ urls: [URL]) async {
        let dest = importDir
        let docsPath = docs.resolvingSymlinksInPath().path
        let n = await Task.detached(priority: .userInitiated) { Library.copyIn(urls, to: dest, docsPath: docsPath) }.value
        await refresh()
        Haptic.success()
        toast = n > 0 ? "\(n) song\(n == 1 ? "" : "s") added" : "No new songs"
    }

    nonisolated static func copyIn(_ urls: [URL], to dest: URL, docsPath: String) -> Int {
        let fm = FileManager.default
        let keep = audioExts.union(["lrc", "txt", "jpg", "jpeg", "png"])
        var count = 0
        func copy(_ src: URL, _ dst: URL) {
            guard !fm.fileExists(atPath: dst.path) else { return }
            try? fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? fm.copyItem(at: src, to: dst)) != nil, audioExts.contains(src.pathExtension.lowercased()) { count += 1 }
        }
        for u in urls {
            let scoped = u.startAccessingSecurityScopedResource()
            defer { if scoped { u.stopAccessingSecurityScopedResource() } }
            let p = u.resolvingSymlinksInPath().path
            if p.hasPrefix(docsPath + "/") {
                // Already ours. Files handed over with "Open in…" land in Documents/Inbox: move them into Music.
                if p.contains("/Inbox/") {
                    let dst = dest.appendingPathComponent(u.lastPathComponent)
                    if !fm.fileExists(atPath: dst.path), (try? fm.moveItem(at: u, to: dst)) != nil { count += 1 }
                }
                continue
            }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let base = dest.appendingPathComponent(u.lastPathComponent, isDirectory: true)
                let basePath = u.resolvingSymlinksInPath().path
                guard let en = fm.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
                for case let f as URL in en where keep.contains(f.pathExtension.lowercased()) {
                    let fp = f.resolvingSymlinksInPath().path
                    guard fp.hasPrefix(basePath + "/") else { continue }
                    copy(f, base.appendingPathComponent(String(fp.dropFirst(basePath.count + 1))))
                }
            } else if keep.contains(u.pathExtension.lowercased()) {
                copy(u, dest.appendingPathComponent(u.lastPathComponent))
            }
        }
        return count
    }

    func delete(_ t: Track) {
        let fm = FileManager.default
        let u = url(for: t)
        try? fm.removeItem(at: u)
        try? fm.removeItem(at: u.deletingPathExtension().appendingPathExtension("lrc"))
        if let a = artURL(t) { try? fm.removeItem(at: a) }
        tracks.removeAll { $0.id == t.id }
        byID[t.id] = nil
        for i in playlists.indices { playlists[i].trackIDs.removeAll { $0 == t.id } }
        if favorites.remove(t.id) != nil { write(Array(favorites), "favorites.json") }
        write(tracks, "library.json")
        savePlaylists()
        Player.shared.removeEverywhere(t.id)
        toast = "Deleted"
    }

    // MARK: Favorites

    func isFavorite(_ id: String) -> Bool { favorites.contains(id) }

    func toggleFavorite(_ id: String) {
        if favorites.contains(id) { favorites.remove(id) } else { favorites.insert(id) }
        write(Array(favorites), "favorites.json")
    }

    var favoriteTracks: [Track] { tracks.filter { favorites.contains($0.id) } }

    // MARK: Playlist photos

    func coverURL(_ p: Playlist) -> URL { dataDir.appendingPathComponent("covers/\(p.id.uuidString).jpg") }

    func hasCover(_ p: Playlist) -> Bool { p.coverRev != nil && FileManager.default.fileExists(atPath: coverURL(p).path) }

    func setCover(_ data: Data, for pid: UUID) async {
        guard let i = playlists.firstIndex(where: { $0.id == pid }) else { return }
        let file = coverURL(playlists[i])
        let ok = await Task.detached(priority: .userInitiated) { Library.saveArt(data, to: file) }.value
        guard ok, let j = playlists.firstIndex(where: { $0.id == pid }) else { toast = "Couldn't use that photo"; return }
        playlists[j].coverRev = (playlists[j].coverRev ?? 0) + 1
        savePlaylists()
        Haptic.success()
    }

    func removeCover(for pid: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == pid }) else { return }
        try? FileManager.default.removeItem(at: coverURL(playlists[i]))
        playlists[i].coverRev = nil
        savePlaylists()
    }

    // MARK: Play counts

    private func loadStats() {
        if let s = read([String: SongStat].self, "stats.json") {
            own = s
        } else {
            // Before 4.3.0 only play counts were kept (plays.json). They carry over as all-time plays;
            // plays.json itself is left alone as a backup.
            let old = read([String: Int].self, "plays.json") ?? [:]
            own = old.filter { $0.value > 0 }.mapValues { SongStat(n: $0) }
            if !own.isEmpty { write(own, "stats.json") }
        }
        pcStats = read([String: PCStat].self, "pcstats.json") ?? [:]
        pcToPhone = read([String: String].self, "pcmap.json") ?? [:]
        rebuildPlays()
    }

    private func rebuildPlays() {
        var p: [String: Int] = [:]
        for (id, st) in own where st.n > 0 { p[id] = st.n }
        for (rid, pid) in pcToPhone { if let n = pcStats[rid]?.stat.n, n > 0 { p[pid, default: 0] += n } }
        if p != plays { plays = p }
    }

    private func saveStats() {
        statsDirty = false
        statsSaveAt = Date()
        write(own, "stats.json")
    }

    private func touch(_ id: String, _ f: (inout SongStat) -> Void) {
        var st = own[id] ?? SongStat()
        f(&st)
        own[id] = st
        statsDirty = true
        if Date().timeIntervalSince(statsSaveAt) > 10 { saveStats() }
    }

    /// Writes listening time that is still only in memory (the app is going to the background).
    func flushStats() { if statsDirty { saveStats() } }

    func countPlay(_ id: String) {
        let k = StatPeriod.monthKey()
        touch(id) { st in
            st.n += 1
            st.l = Date().timeIntervalSince1970 * 1000
            var m = st.m[k] ?? [0, 0]
            m[0] += 1
            st.m[k] = m
        }
        saveStats()
        rebuildPlays()
    }

    /// Seconds of actual listening, a quarter second at a time while a song plays here.
    func addListen(_ id: String, _ secs: Double) {
        guard secs > 0, secs < 5 else { return }
        let k = StatPeriod.monthKey()
        touch(id) { st in
            st.s += secs
            var m = st.m[k] ?? [0, 0]
            m[1] += secs
            st.m[k] = m
        }
    }

    /// Everything this phone counted itself, for the computer.
    var ownStats: [String: SongStat] { own }

    /// The computer's numbers just came in. They replace the last ones (never added twice).
    func setComputerStats(_ s: [String: PCStat], map: [String: String]) {
        pcStats = s
        pcToPhone = map.filter { s[$0.key] != nil && byID[$0.value] != nil }
        write(pcStats, "pcstats.json")
        write(pcToPhone, "pcmap.json")
        rebuildPlays()
        Recap.shared.checkDue()
    }

    /// A song's numbers on every device together.
    func stat(_ id: String) -> SongStat {
        var st = own[id] ?? SongStat()
        for (rid, pid) in pcToPhone where pid == id { st.add(pcStats[rid]?.stat ?? SongStat()) }
        return st
    }

    /// Every song with numbers, phone and computer together, for Top and the summaries.
    func statItems() -> [StatItem] {
        var out: [StatItem] = []
        var phoneFromPC: [String: SongStat] = [:]
        for (rid, pid) in pcToPhone { if let st = pcStats[rid]?.stat { phoneFromPC[pid] = (phoneFromPC[pid] ?? SongStat()).plus(st) } }
        let ids = Set(own.keys).union(phoneFromPC.keys)
        var seen = Set<String>()
        for id in ids {
            let st = (own[id] ?? SongStat()).plus(phoneFromPC[id])
            if st.isEmpty { continue }
            if let t = byID[id] {
                out.append(StatItem(id: id, title: t.title, artist: t.artist, album: t.album, track: t, stat: st))
                seen.insert(ComputerLink.matchKey(t.title, t.artist))
            }
        }
        let mapped = Set(pcToPhone.keys)
        for (rid, p) in pcStats where !mapped.contains(rid) && !p.stat.isEmpty {
            // A song only the computer has (or that this phone deleted): counted with its own name.
            let key = ComputerLink.matchKey(p.title, p.artist)
            if seen.contains(key), let i = out.firstIndex(where: { ComputerLink.matchKey($0.title, $0.artist) == key }) {
                let o = out[i]
                out[i] = StatItem(id: o.id, title: o.title, artist: o.artist, album: o.album, track: o.track, stat: o.stat.plus(p.stat))
                continue
            }
            out.append(StatItem(id: "pc:" + rid, title: p.title, artist: p.artist, album: p.album, track: nil, stat: p.stat))
        }
        return out
    }

    // MARK: Playlists

    @discardableResult
    func createPlaylist(_ name: String) -> Playlist {
        let p = Playlist(name: name)
        playlists.append(p)
        savePlaylists()
        return p
    }

    func add(_ ids: [String], to pid: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == pid }) else { return }
        playlists[i].trackIDs += ids
        savePlaylists()
    }

    func removeFromPlaylist(_ pid: UUID, at offsets: IndexSet) {
        guard let i = playlists.firstIndex(where: { $0.id == pid }) else { return }
        playlists[i].trackIDs.remove(atOffsets: offsets)
        savePlaylists()
    }

    func movePlaylist(_ pid: UUID, from: IndexSet, to: Int) {
        guard let i = playlists.firstIndex(where: { $0.id == pid }) else { return }
        playlists[i].trackIDs.move(fromOffsets: from, toOffset: to)
        savePlaylists()
    }

    func renamePlaylist(_ pid: UUID, to name: String) {
        guard let i = playlists.firstIndex(where: { $0.id == pid }) else { return }
        playlists[i].name = name
        savePlaylists()
    }

    func deletePlaylist(_ pid: UUID) {
        if let p = playlists.first(where: { $0.id == pid }) { try? FileManager.default.removeItem(at: coverURL(p)) }
        playlists.removeAll { $0.id == pid }
        savePlaylists()
    }

    /// Makes a playlist with this name, or replaces the songs of the one that already has it.
    func upsertPlaylist(named name: String, ids: [String]) {
        if let i = playlists.firstIndex(where: { $0.name == name }) {
            playlists[i].trackIDs = ids
        } else {
            var p = Playlist(name: name)
            p.trackIDs = ids
            playlists.append(p)
        }
        savePlaylists()
    }

    func addFavorites(_ ids: [String]) {
        favorites.formUnion(ids)
        write(Array(favorites), "favorites.json")
    }

    func deletePlaylists(at offsets: IndexSet) {
        playlists.remove(atOffsets: offsets)
        savePlaylists()
    }

    private func savePlaylists() { write(playlists, "playlists.json") }

    // MARK: Files

    private func write<T: Encodable>(_ value: T, _ name: String) {
        if let d = try? JSONEncoder().encode(value) {
            try? d.write(to: dataDir.appendingPathComponent(name), options: .atomic)
        }
    }

    private func read<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        guard let d = try? Data(contentsOf: dataDir.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(type, from: d)
    }
}

/// Cover art from disk with an in-memory cache.
enum ArtLoader {
    static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 400
        return c
    }()

    @MainActor
    static func cached(_ t: Track?) -> UIImage? {
        guard let t else { return nil }
        if t.id.hasPrefix("pc:") { return cache.object(forKey: t.id as NSString) ?? GenCover.cached(t.id) }
        guard let url = Library.shared.artURL(t) else { return GenCover.cached(t.id) }
        return cache.object(forKey: url.path as NSString)
    }

    @MainActor
    static func load(_ t: Track?) async -> UIImage? {
        if let t, t.id.hasPrefix("pc:") {
            let key = t.id as NSString
            if let c = cache.object(forKey: key) { return c }
            let img = await ComputerLink.shared.coverImage(for: t.id)
            if let img { cache.setObject(img, forKey: key); return img }
            return await GenCover.image(t.id)
        }
        guard let t else { return nil }
        // No cover: a random cover made of shapes (GenCover), the same one every time for this song.
        guard let url = Library.shared.artURL(t) else { return await GenCover.image(t.id) }
        let key = url.path as NSString
        if let c = cache.object(forKey: key) { return c }
        let path = url.path
        let img = await Task.detached(priority: .userInitiated) { UIImage(contentsOfFile: path)?.preparingForDisplay() }.value
        if let img { cache.setObject(img, forKey: key); return img }
        return await GenCover.image(t.id)
    }

    static func loadFile(_ url: URL, key: String) async -> UIImage? {
        if let c = cache.object(forKey: key as NSString) { return c }
        let path = url.path
        let img = await Task.detached(priority: .userInitiated) { UIImage(contentsOfFile: path)?.preparingForDisplay() }.value
        if let img { cache.setObject(img, forKey: key as NSString) }
        return img
    }

    @MainActor static var palettes: [String: [Color]] = [:]

    /// Cached per song and worked out off the main thread, so changing songs doesn't stutter.
    @MainActor
    static func palette(for t: Track?) async -> [Color] {
        guard let t else { return fallback }
        if let p = palettes[t.id] { return p }
        guard let img = await load(t) else { return fallback }
        let p = await Task.detached(priority: .utility) { ArtLoader.palette(img) }.value
        palettes[t.id] = p
        return p
    }

    /// Four colours from the four corners of the cover — for the moving background, like desktop.
    static func palette(_ img: UIImage) -> [Color] {
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        let small = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2), format: fmt).image { _ in
            img.draw(in: CGRect(x: 0, y: 0, width: 2, height: 2))
        }
        guard let cg = small.cgImage else { return fallback }
        var px = [UInt8](repeating: 0, count: 16)
        guard let ctx = CGContext(data: &px, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return fallback }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 2, height: 2))
        return (0..<4).map { i in
            var r = Double(px[i * 4]) / 255, g = Double(px[i * 4 + 1]) / 255, b = Double(px[i * 4 + 2]) / 255
            // Lift very dark covers a little so the background still moves.
            let m = max(r, g, b)
            if m < 0.25 { let k = 0.25 / max(m, 0.01); r = min(1, r * k); g = min(1, g * k); b = min(1, b * k) }
            return Color(.sRGB, red: r, green: g, blue: b, opacity: 1)
        }
    }

    static let fallback: [Color] = [Color(hex: 0x3a3d4a), Color(hex: 0x2a2d38), Color(hex: 0x44342e), Color(hex: 0x30344a)]
}
