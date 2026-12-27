import Foundation

/// The same song stored more than once (an MP3 next to the FLAC, a single next to the album
/// track, a badly typed artist). Picks the best copy; the rest are offered for removal.
/// Same rules as Music → Duplicates in DotBase on the computer.
struct DupeCopy: Identifiable, Hashable {
    var id: String { track.id }
    let track: Track
    let score: Double
    let lossless: Bool
    let kbps: Int
    let hasAlbum: Bool
    let single: Bool
    let artistOK: Bool
    /// (good, text) chips: "FLAC · lossless", "No album"…
    let badges: [Badge]
    struct Badge: Hashable { let good: Bool?; let text: String }
}

struct DupeGroup: Identifiable, Hashable {
    /// The sorted song ids, joined: also what "Not duplicates" remembers.
    let id: String
    /// Best copy first.
    let copies: [DupeCopy]

    var why: String {
        guard copies.count > 1 else { return "" }
        let b = copies[0], o = copies[1]
        if b.lossless && !o.lossless { return "the \(b.track.ext) is lossless" }
        if !b.lossless && Double(b.kbps) > Double(o.kbps) * 1.25 { return "it sounds better" }
        if b.hasAlbum && !o.hasAlbum { return b.single ? "it is tagged as the single" : "it is in the album “\(b.track.album)”" }
        if b.artistOK && !o.artistOK { return "the artist is spelled right" }
        return "its tags are more complete"
    }
}

enum Dupes {
    static let losslessExts: Set<String> = ["FLAC", "WAV", "AIF", "AIFF", "ALAC", "CAF"]

    private static func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive]) }
    private static let noise = re(#"\b(official( music)? (video|audio)|official|lyrics?( video)?|visuali[sz]er|audio|hq|hd|4k|explicit|clean|dirty|remaster(ed)?( version)?( \d{4})?|\d{4} remaster(ed)?|album version|original mix|original version|single version|mono|stereo|bonus track|deluxe( edition)?)\b"#)
    private static let trackNo = re(#"^\s*(?:[a-d]?\d{1,3})\s*(?:[-._)]|\s-\s)\s*"#)
    private static let featBracket = re(#"[(\[]\s*(?:feat|ft|featuring|with)\b[^)\]]*[)\]]"#)
    private static let featTail = re(#"\s(?:feat|ft|featuring)\.?\s.*$"#)
    private static let copyMark = re(#"(\s*[(\[](\d{1,2}|copy)[)\]]\s*$|\s+copy$)"#)
    private static let emptyBrackets = re(#"[(\[]\s*[)\]]"#)
    private static let nonWord = re(#"[^a-z0-9]+"#)
    private static let artistSplit = re(#"\s*(?:,|;|/|&|\+|\bfeat\.?|\bft\.?|\bfeaturing\b|\bx\b|\bvs\.?|\bwith\b)\s*"#)
    private static let messy = re(#"(\(\d{1,2}\)|\bcopy\b|official|lyrics?|video|www\.|\.com|youtube|_)"#)

    private static func sub(_ r: NSRegularExpression, _ s: String, _ with: String = " ") -> String {
        r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: with)
    }
    private static func has(_ r: NSRegularExpression, _ s: String) -> Bool {
        r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    static func fold(_ s: String) -> String {
        s.replacingOccurrences(of: "ı", with: "i").replacingOccurrences(of: "İ", with: "i")
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
    }
    static func words(_ s: String) -> String {
        sub(nonWord, s.replacingOccurrences(of: "&", with: " and ")).trimmingCharacters(in: .whitespaces)
    }

    static func primaryArtist(_ a: String) -> String {
        guard a != Library.unknownArtist else { return "" }
        let f = fold(a)
        let first = sub(artistSplit, f, "\u{1}").components(separatedBy: "\u{1}").first ?? ""
        let w = words(first)
        return w == "unknown artist" || w == "various artists" ? "" : w
    }

    static func cleanTitle(_ t: Track) -> String {
        var s = fold(t.title)
        let a = fold(t.artist)
        if !a.isEmpty, s.hasPrefix(a + " - ") { s = String(s.dropFirst(a.count + 3)) }
        s = sub(trackNo, s, "")
        s = sub(featBracket, s)
        s = sub(featTail, s)
        s = sub(copyMark, s)
        s = sub(noise, s)
        s = sub(emptyBrackets, s)
        s = s.trimmingCharacters(in: .whitespaces)
        if s.hasSuffix("-") { s.removeLast() }
        return words(s)
    }

    static func lev(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if abs(x.count - y.count) > 3 { return 9 }
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var prev = Array(0...y.count)
        for i in 1...x.count {
            var cur = [i] + Array(repeating: 0, count: y.count)
            for j in 1...y.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[y.count]
    }

    static func sameArtist(_ a: String, _ b: String) -> Bool {
        if a.isEmpty || b.isEmpty || a == b { return true }
        let x = a.hasPrefix("the ") ? String(a.dropFirst(4)) : a
        let y = b.hasPrefix("the ") ? String(b.dropFirst(4)) : b
        if x == y || x.replacingOccurrences(of: " ", with: "") == y.replacingOccurrences(of: " ", with: "") { return true }
        return lev(x, y) <= max(1, min(x.count, y.count) / 6)
    }

    static func sameLength(_ a: Track, _ b: Track) -> Bool {
        !(a.duration > 0 && b.duration > 0) || abs(a.duration - b.duration) <= 3
    }

    /// How the library mostly spells each artist.
    static func spellings(_ tracks: [Track]) -> [String: String] {
        var counts: [String: [String: Int]] = [:]
        for t in tracks where t.artist != Library.unknownArtist {
            let k = primaryArtist(t.artist), raw = t.artist.trimmingCharacters(in: .whitespaces)
            guard !k.isEmpty, !raw.isEmpty else { continue }
            counts[k, default: [:]][raw, default: 0] += 1
        }
        return counts.mapValues { c in
            c.max { l, r in l.value != r.value ? l.value < r.value : (l.key == l.key.lowercased() && r.key != r.key.lowercased()) }!.key
        }
    }

    static func info(_ t: Track, _ spell: [String: String]) -> DupeCopy {
        let ext = t.ext
        let kbps = t.duration > 0 && t.size > 0 ? Int((Double(t.size) * 8 / t.duration / 1000).rounded()) : 0
        let lossless = losslessExts.contains(ext) || (ext == "M4A" && kbps > 500)
        let tier = lossless ? 3 : kbps >= 256 ? 2 : kbps >= 160 ? 1 : 0
        let album = t.album.trimmingCharacters(in: .whitespaces)
        let hasAlbum = !album.isEmpty && album != Library.unknownAlbum
        let single = hasAlbum && (words(fold(album)) == cleanTitle(t) || album.range(of: #"\b(single|ep)\b"#, options: [.regularExpression, .caseInsensitive]) != nil)
        let raw = t.artist == Library.unknownArtist ? "" : t.artist.trimmingCharacters(in: .whitespaces)
        let artistOK = !raw.isEmpty && spell[primaryArtist(raw)] == raw && raw != raw.lowercased()
        let name = (t.id as NSString).lastPathComponent
        let isMessy = has(messy, t.title + " " + name)
        var score = Double(tier * 100) + (hasAlbum ? 20 : 0) + (t.trackNo != nil ? 8 : 0) + (t.year != nil ? 6 : 0)
        score += (t.hasArt ? 6 : 0) + (artistOK ? 12 : 0) - (isMessy ? 20 : 0) + Double(min(kbps, 1500)) / 100
        var badges: [DupeCopy.Badge] = [
            .init(good: lossless ? true : tier >= 2 ? nil : false, text: lossless ? "\(ext) · lossless" : "\(ext)\(kbps > 0 ? " · \(kbps) kbps" : "")"),
            .init(good: hasAlbum, text: hasAlbum ? (single ? "Single" : "In album") : "No album")
        ]
        if raw.isEmpty { badges.append(.init(good: false, text: "No artist")) }
        else if !artistOK { badges.append(.init(good: false, text: "Artist spelled differently")) }
        if isMessy { badges.append(.init(good: false, text: "Messy name")) }
        return DupeCopy(track: t, score: score, lossless: lossless, kbps: kbps, hasAlbum: hasAlbum, single: single, artistOK: artistOK, badges: badges)
    }

    static func find(_ all: [Track], ignore: Set<String>) -> [DupeGroup] {
        let tracks = all.filter { !$0.id.hasPrefix("pc:") }
        let spell = spellings(tracks)
        var buckets: [String: [Track]] = [:]
        for t in tracks {
            let k = cleanTitle(t)
            if !k.isEmpty { buckets[k, default: []].append(t) }
        }
        var groups: [DupeGroup] = []
        for list in buckets.values where list.count > 1 {
            var parent = Array(list.indices)
            func root(_ i: Int) -> Int { var i = i; while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }; return i }
            for i in list.indices {
                for j in list.indices where j > i {
                    if sameLength(list[i], list[j]) && sameArtist(primaryArtist(list[i].artist), primaryArtist(list[j].artist)) {
                        parent[root(i)] = root(j)
                    }
                }
            }
            let by = Dictionary(grouping: list.indices, by: root)
            for idx in by.values where idx.count > 1 {
                let g = idx.map { list[$0] }
                let key = g.map(\.id).sorted().joined(separator: "\n")
                if ignore.contains(key) { continue }
                let copies = g.map { info($0, spell) }.sorted { $0.score != $1.score ? $0.score > $1.score : $0.track.mtime > $1.track.mtime }
                groups.append(DupeGroup(id: key, copies: copies))
            }
        }
        return groups.sorted { $0.copies[0].track.title.localizedStandardCompare($1.copies[0].track.title) == .orderedAscending }
    }
}
