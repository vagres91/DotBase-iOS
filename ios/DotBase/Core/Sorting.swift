import Foundation

/// The order the user picked for a page (Songs, Albums, Playlists, Favorites, an album, an artist,
/// a playlist). Each page remembers its own choice in UserDefaults ("sort.<page>" = "key:asc").
enum SortPage: String {
    case songs, favorites, album, artist, playlist, albums, playlists

    var keys: [SortKey] {
        let track: [SortKey] = [.added, .title, .artist, .album, .duration, .plays]
        switch self {
        case .songs, .favorites: return track
        case .album, .artist, .playlist: return [.standard] + track
        case .albums: return [.title, .added, .artist, .year, .count, .plays]
        case .playlists: return [.standard, .added, .title, .count, .plays]
        }
    }
    /// What the page showed before the user picked anything.
    var fallback: SortKey {
        switch self {
        case .songs, .favorites, .albums: return .title
        default: return .standard
        }
    }
    var storageKey: String { "sort." + rawValue }
}

enum SortKey: String, CaseIterable, Identifiable {
    case standard, added, title, artist, album, duration, plays, year, count
    var id: String { rawValue }

    func label(on page: SortPage) -> String {
        switch self {
        case .standard:
            switch page {
            case .album: return "Track Number"
            case .playlist: return "Playlist Order"
            case .playlists: return "Your Order"
            default: return "Default"
            }
        case .added: return page == .playlists ? "Recently Created" : "Recently Added"
        case .title: return page == .albums || page == .playlists ? "Name" : "Title"
        case .artist: return "Artist"
        case .album: return "Album"
        case .duration: return "Duration"
        case .plays: return "Most Played"
        case .year: return "Year"
        case .count: return "Most Songs"
        }
    }
    /// Short text for the button, so it fits next to Play all and Shuffle on an iPhone.
    func short(on page: SortPage) -> String {
        switch self {
        case .standard: return page == .album ? "Track #" : "Default"
        case .added: return page == .playlists ? "Created" : "Added"
        case .title: return page == .albums || page == .playlists ? "Name" : "Title"
        case .artist: return "Artist"
        case .album: return "Album"
        case .duration: return "Length"
        case .plays: return "Plays"
        case .year: return "Year"
        case .count: return "Songs"
        }
    }
    /// Text and dates start A→Z / newest first, numbers biggest first.
    var startsAscending: Bool {
        switch self {
        case .standard, .title, .artist, .album: return true
        default: return false
        }
    }
    func directions() -> (asc: String, desc: String) {
        switch self {
        case .title, .artist, .album: return ("A to Z", "Z to A")
        case .added, .year: return ("Oldest First", "Newest First")
        case .duration: return ("Shortest First", "Longest First")
        case .plays, .count: return ("Fewest First", "Most First")
        case .standard: return ("Normal", "Reversed")
        }
    }
}

struct SortChoice: Equatable {
    var key: SortKey
    var ascending: Bool

    init(key: SortKey, ascending: Bool) { self.key = key; self.ascending = ascending }

    init(raw: String, page: SortPage) {
        var text = raw
        // DB Music 4.0 kept the Songs order under "songSort" (Title, Artist, Recently Added, Most Played).
        if text.isEmpty, page == .songs, let old = UserDefaults.standard.string(forKey: "songSort") {
            text = ["Artist": "artist:asc", "Recently Added": "added:desc", "Most Played": "plays:desc"][old] ?? ""
        }
        let parts = text.split(separator: ":").map(String.init)
        if let k = parts.first.flatMap(SortKey.init(rawValue:)), page.keys.contains(k) {
            self.init(key: k, ascending: parts.count > 1 ? parts[1] == "asc" : k.startsAscending)
        } else {
            self.init(key: page.fallback, ascending: page.fallback.startsAscending)
        }
    }
    var raw: String { key.rawValue + ":" + (ascending ? "asc" : "desc") }
}

enum Sorter {
    private static func text(_ a: String, _ b: String) -> ComparisonResult { a.localizedStandardCompare(b) }

    /// Positions of `list` in the chosen order (the playlist page needs them to remove the right row).
    static func order(_ list: [Track], _ c: SortChoice, plays: [String: Int]) -> [Int] {
        let idx = Array(list.indices)
        if c.key == .standard { return c.ascending ? idx : idx.reversed() }
        func less(_ i: Int, _ j: Int) -> Bool {
            let a = list[i], b = list[j]
            func num(_ x: Double, _ y: Double) -> Bool? { x == y ? nil : (c.ascending ? x < y : x > y) }
            func str(_ x: String, _ y: String) -> Bool? {
                // Songs without an artist or album always go last.
                if x.isEmpty != y.isEmpty { return y.isEmpty }
                let r = text(x, y)
                return r == .orderedSame ? nil : (c.ascending ? r == .orderedAscending : r == .orderedDescending)
            }
            let first: Bool?
            switch c.key {
            case .added: first = num(a.added, b.added)
            case .duration: first = num(a.duration, b.duration)
            case .plays: first = num(Double(plays[a.id, default: 0]), Double(plays[b.id, default: 0]))
            case .title: first = str(a.title, b.title)
            case .artist: first = str(a.artist, b.artist)
            case .album:
                let x = a.trackNo ?? 999, y = b.trackNo ?? 999
                first = str(a.album, b.album) ?? (x == y ? nil : x < y)
            default: first = nil
            }
            if let first { return first }
            let t = text(a.title, b.title)
            return t == .orderedSame ? i < j : t == .orderedAscending
        }
        return idx.sorted(by: less)
    }

    static func tracks(_ list: [Track], _ c: SortChoice, plays: [String: Int]) -> [Track] {
        order(list, c, plays: plays).map { list[$0] }
    }

    static func albums(_ list: [Album], _ c: SortChoice, plays: [String: Int]) -> [Album] {
        func value(_ a: Album) -> Double {
            switch c.key {
            case .added: return a.tracks.map(\.added).max() ?? 0
            case .year: return Double(a.year?.prefix(4) ?? "") ?? 0
            case .count: return Double(a.tracks.count)
            case .plays: return Double(a.tracks.reduce(0) { $0 + plays[$1.id, default: 0] })
            default: return 0
            }
        }
        return list.sorted { a, b in
            switch c.key {
            case .title, .standard:
                let r = text(a.title, b.title)
                return c.ascending ? r == .orderedAscending : r == .orderedDescending
            case .artist:
                if a.artist.isEmpty != b.artist.isEmpty { return b.artist.isEmpty }
                let r = text(a.artist, b.artist)
                if r != .orderedSame { return c.ascending ? r == .orderedAscending : r == .orderedDescending }
                return text(a.title, b.title) == .orderedAscending
            default:
                let x = value(a), y = value(b)
                if x != y { return c.ascending ? x < y : x > y }
                return text(a.title, b.title) == .orderedAscending
            }
        }
    }

    /// `created` gives a playlist's position in the saved list: new playlists are added at the end.
    static func playlists(_ list: [Playlist], _ c: SortChoice, plays: [String: Int], exists: (String) -> Bool) -> [Playlist] {
        let pos = Dictionary(uniqueKeysWithValues: list.enumerated().map { ($1.id, $0) })
        func value(_ p: Playlist) -> Double {
            switch c.key {
            case .added: return Double(pos[p.id] ?? 0)
            case .count: return Double(p.trackIDs.filter(exists).count)
            case .plays: return Double(p.trackIDs.reduce(0) { $0 + plays[$1, default: 0] })
            default: return 0
            }
        }
        switch c.key {
        case .standard: return c.ascending ? list : list.reversed()
        case .title:
            return list.sorted { let r = text($0.name, $1.name); return c.ascending ? r == .orderedAscending : r == .orderedDescending }
        default:
            return list.sorted { a, b in
                let x = value(a), y = value(b)
                if x != y { return c.ascending ? x < y : x > y }
                return text(a.name, b.name) == .orderedAscending
            }
        }
    }
}
