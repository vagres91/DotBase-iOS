import Foundation

/// Listening numbers for one song, the same shape the desktop keeps in settings.playStats:
/// `n` finished plays, `s` seconds listened, `l` last play (ms since 1970),
/// `m` per month "YYYY-MM" → [plays, seconds].
struct SongStat: Codable, Equatable {
    var n: Int = 0
    var s: Double = 0
    var l: Double?
    var m: [String: [Double]] = [:]

    var isEmpty: Bool { n == 0 && s < 1 }

    mutating func add(_ o: SongStat) {
        n += o.n
        s += o.s
        if let x = o.l { l = max(l ?? 0, x) }
        for (k, v) in o.m {
            var c = m[k] ?? [0, 0]
            c[0] += v.first ?? 0
            c[1] += v.count > 1 ? v[1] : 0
            m[k] = c
        }
    }

    func plus(_ o: SongStat?) -> SongStat {
        guard let o else { return self }
        var r = self
        r.add(o)
        return r
    }

    /// Plays and seconds inside a period.
    func value(_ p: StatPeriod) -> (n: Int, s: Double) {
        switch p {
        case .all: return (n, s)
        case .month(let k):
            let v = m[k] ?? [0, 0]
            return (Int(v.first ?? 0), v.count > 1 ? v[1] : 0)
        case .year(let y):
            var a = 0.0, b = 0.0
            for (k, v) in m where k.hasPrefix(y + "-") {
                a += v.first ?? 0
                b += v.count > 1 ? v[1] : 0
            }
            return (Int(a), b)
        }
    }

    init(n: Int = 0, s: Double = 0, l: Double? = nil, m: [String: [Double]] = [:]) {
        self.n = n; self.s = s; self.l = l; self.m = m
    }

    /// Reads the desktop's JSON loosely (numbers can come as ints or doubles).
    init?(json: [String: Any]) {
        n = (json["n"] as? NSNumber)?.intValue ?? 0
        s = (json["s"] as? NSNumber)?.doubleValue ?? 0
        l = (json["l"] as? NSNumber)?.doubleValue
        if let mm = json["m"] as? [String: Any] {
            for (k, v) in mm {
                if let a = v as? [NSNumber] { m[k] = a.map(\.doubleValue) }
            }
        }
    }

    var json: [String: Any] {
        var j: [String: Any] = ["n": n, "s": s.rounded(), "m": m.mapValues { $0.map { $0.rounded() } }]
        if let l { j["l"] = l }
        return j
    }
}

/// A computer song's numbers (from the computer itself, its TVs and other phones), with enough
/// about the song to count it in summaries even when this phone doesn't have it.
struct PCStat: Codable, Equatable {
    var title: String
    var artist: String
    var album: String
    var stat: SongStat
}

enum StatPeriod: Hashable {
    case month(String)   // "YYYY-MM"
    case year(String)    // "YYYY"
    case all

    static func monthKey(_ d: Date = Date()) -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: d)
        return String(format: "%04d-%02d", c.year ?? 2000, c.month ?? 1)
    }
    static func lastMonthKey(_ d: Date = Date()) -> String {
        monthKey(Calendar.current.date(byAdding: .month, value: -1, to: d) ?? d)
    }
    static var thisYear: String { String(Calendar.current.component(.year, from: Date())) }

    static func monthName(_ key: String, withYear: Bool = false) -> String {
        let p = key.split(separator: "-")
        guard p.count == 2, let mo = Int(p[1]), (1...12).contains(mo) else { return key }
        let name = DateFormatter().standaloneMonthSymbols[mo - 1]
        return withYear ? "\(name) \(p[0])" : name
    }
}

/// One song for a summary: a phone song (maybe with its computer numbers added) or a computer-only song.
struct StatItem: Identifiable {
    let id: String
    let title: String
    let artist: String
    let album: String
    let track: Track?
    let stat: SongStat
}

struct Ranked: Identifiable {
    var id: String { name + "\u{1}" + sub }
    let name: String
    let sub: String
    var n: Int
    var s: Double
    var track: Track?
}

/// Everything a Top page, a monthly summary or the year story shows.
struct Summary {
    var plays = 0
    var secs = 0.0
    var songs: [Ranked] = []
    var artists: [Ranked] = []
    var albums: [Ranked] = []
    /// Year only: the 12 months, [plays, seconds].
    var months: [(n: Int, s: Double)] = []

    var isEmpty: Bool { plays == 0 && secs < 60 }
    var minutes: Int { Int((secs / 60).rounded()) }

    static func make(_ items: [StatItem], _ period: StatPeriod) -> Summary {
        var r = Summary()
        var art: [String: Ranked] = [:], alb: [String: Ranked] = [:]
        for it in items {
            let (n, s) = it.stat.value(period)
            guard n > 0 || s >= 1 else { continue }
            r.plays += n
            r.secs += s
            r.songs.append(Ranked(name: it.title, sub: it.artist, n: n, s: s, track: it.track))
            var a = art[it.artist] ?? Ranked(name: it.artist, sub: "", n: 0, s: 0, track: nil)
            a.n += n; a.s += s
            if a.track == nil || (a.track?.hasArt != true && it.track?.hasArt == true) { a.track = it.track ?? a.track }
            art[it.artist] = a
            if it.album != Library.unknownAlbum {
                let k = it.album + "\u{1}" + it.artist
                var b = alb[k] ?? Ranked(name: it.album, sub: it.artist, n: 0, s: 0, track: nil)
                b.n += n; b.s += s
                if b.track == nil || (b.track?.hasArt != true && it.track?.hasArt == true) { b.track = it.track ?? b.track }
                alb[k] = b
            }
        }
        let order: (Ranked, Ranked) -> Bool = { $0.n != $1.n ? $0.n > $1.n : $0.s > $1.s }
        r.songs.sort(by: order)
        r.artists = art.values.filter { $0.name != Library.unknownArtist }.sorted(by: order)
        r.albums = alb.values.sorted(by: order)
        if case .year(let y) = period {
            r.months = (1...12).map { mo -> (n: Int, s: Double) in
                let k = y + String(format: "-%02d", mo)
                var n = 0, s = 0.0
                for it in items { let v = it.stat.value(.month(k)); n += v.n; s += v.s }
                return (n: n, s: s)
            }
        }
        return r
    }
}

func fmtListen(_ secs: Double) -> String {
    let m = Int((secs / 60).rounded())
    if m >= 60 { return "\(m / 60) h \(m % 60) min" }
    return "\(m) min"
}
