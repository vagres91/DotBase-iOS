import Foundation
import AVFoundation

struct LyricLine: Identifiable, Hashable {
    let id: Int
    let time: Double?
    let text: String
}

/// Same order as desktop DotBase: sidecar .lrc → lyrics inside the audio file → sidecar .txt
enum Lyrics {
    static func load(url: URL) async -> [LyricLine]? {
        let base = url.deletingPathExtension()
        for ext in ["lrc", "LRC", "Lrc"] {
            if let s = readText(base.appendingPathExtension(ext)) {
                let lines = parse(s)
                if !lines.isEmpty { return lines }
            }
        }
        if let s = try? await AVURLAsset(url: url).load(.lyrics), !s.isEmpty {
            let lines = parse(s)
            if !lines.isEmpty { return lines }
        }
        for ext in ["txt", "TXT"] {
            if let s = readText(base.appendingPathExtension(ext)) {
                let lines = parse(s)
                if !lines.isEmpty { return lines }
            }
        }
        return nil
    }

    /// Local first, then LRCLIB (free, no key). Online results are cached.
    static func load(url: URL, title: String, artist: String, album: String, duration: Double) async -> [LyricLine]? {
        if let l = await load(url: url) { return l }
        return await online(title: title, artist: artist, album: album, duration: duration)
    }

    private static var cacheDir: URL {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("lyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func online(title: String, artist: String, album: String, duration: Double) async -> [LyricLine]? {
        let t = title.trimmingCharacters(in: .whitespaces)
        let a = artist.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        let key = "\(a)|\(t)".lowercased().addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? t
        let file = cacheDir.appendingPathComponent(String(key.prefix(180)) + ".lrc")
        if let s = readText(file) {
            if s == "#none" { return nil }
            let l = parse(s); if !l.isEmpty { return l }
        }
        var text: String?
        // 1) exact match
        var c = URLComponents(string: "https://lrclib.net/api/get")!
        var q = [URLQueryItem(name: "track_name", value: t), URLQueryItem(name: "artist_name", value: a)]
        if !album.isEmpty { q.append(URLQueryItem(name: "album_name", value: album)) }
        if duration > 0 { q.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded())))) }
        c.queryItems = q
        if let o = await fetch(c.url!) as? [String: Any] { text = pick(o) }
        // 2) search
        if text == nil {
            var s = URLComponents(string: "https://lrclib.net/api/search")!
            s.queryItems = [URLQueryItem(name: "track_name", value: t), URLQueryItem(name: "artist_name", value: a)]
            if let arr = await fetch(s.url!) as? [[String: Any]] {
                let sorted = arr.sorted {
                    abs(($0["duration"] as? Double ?? 0) - duration) < abs(($1["duration"] as? Double ?? 0) - duration)
                }
                for o in sorted where (o["syncedLyrics"] as? String)?.isEmpty == false { text = pick(o); break }
                if text == nil { text = sorted.lazy.compactMap(pick).first }
            }
        }
        guard let lrc = text else {
            try? "#none".write(to: file, atomically: true, encoding: .utf8)
            return nil
        }
        try? lrc.write(to: file, atomically: true, encoding: .utf8)
        let l = parse(lrc)
        return l.isEmpty ? nil : l
    }

    private static func pick(_ o: [String: Any]) -> String? {
        if let s = o["syncedLyrics"] as? String, !s.isEmpty { return s }
        if let s = o["plainLyrics"] as? String, !s.isEmpty { return s }
        return nil
    }

    private static func fetch(_ u: URL) async -> Any? {
        var r = URLRequest(url: u, timeoutInterval: 10)
        r.setValue("DB Music iOS (github.com/vagres91)", forHTTPHeaderField: "User-Agent")
        guard let res = try? await URLSession.shared.data(for: r) else { return nil }
        let (d, resp) = res
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: d)
    }

    static func readText(_ u: URL) -> String? {
        guard let d = try? Data(contentsOf: u), !d.isEmpty else { return nil }
        // Turkish files are often Windows-1254.
        return String(data: d, encoding: .utf8)
            ?? String(data: d, encoding: .windowsCP1254)
            ?? String(data: d, encoding: .isoLatin1)
    }

    private static let stamp = try! NSRegularExpression(pattern: "\\[(\\d{1,3}):(\\d{1,2})(?:[.:](\\d{1,3}))?\\]")

    static func parse(_ s: String) -> [LyricLine] {
        var timed: [(Double, String)] = []
        var plain: [String] = []
        for raw in s.components(separatedBy: .newlines) {
            let ns = raw as NSString
            let ms = stamp.matches(in: raw, range: NSRange(location: 0, length: ns.length))
            if ms.isEmpty {
                let t = raw.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("[") && t.hasSuffix("]") { continue }   // [ar:...] tags
                plain.append(t)
                continue
            }
            let text = ns.substring(from: ms[ms.count - 1].range.upperBound).trimmingCharacters(in: .whitespaces)
            for m in ms {
                let mi = Double(ns.substring(with: m.range(at: 1))) ?? 0
                let se = Double(ns.substring(with: m.range(at: 2))) ?? 0
                var fr = 0.0
                if m.range(at: 3).location != NSNotFound {
                    let f = ns.substring(with: m.range(at: 3))
                    fr = (Double(f) ?? 0) / pow(10.0, Double(f.count))
                }
                timed.append((mi * 60 + se + fr, text))
            }
        }
        if !timed.isEmpty {
            return timed.sorted { $0.0 < $1.0 }.enumerated().map {
                LyricLine(id: $0.offset, time: $0.element.0, text: $0.element.1)
            }
        }
        while plain.first?.isEmpty == true { plain.removeFirst() }
        while plain.last?.isEmpty == true { plain.removeLast() }
        return plain.enumerated().map { LyricLine(id: $0.offset, time: nil, text: $0.element) }
    }

    /// Index of the line being sung at time t, or -1.
    static func current(_ lines: [LyricLine], at t: Double) -> Int {
        var found = -1
        for l in lines {
            guard let lt = l.time else { return -1 }
            if lt <= t + 0.25 { found = l.id } else { break }
        }
        return found
    }
}
