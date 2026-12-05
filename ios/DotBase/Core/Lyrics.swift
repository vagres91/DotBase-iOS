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
