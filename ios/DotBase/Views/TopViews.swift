import SwiftUI

// MARK: - Small pieces

/// A number that counts up from 0 when it appears.
struct CountUp: View {
    let to: Double
    var duration: Double = 1.6
    var delay: Double = 0
    var format: (Double) -> String = { String(Int($0.rounded())) }
    @State private var start = Date.distantFuture

    var body: some View {
        TimelineView(.animation) { tl in
            let p = min(1, max(0, tl.date.timeIntervalSince(start) / duration))
            let e = 1 - pow(1 - p, 3)
            Text(format(to * e)).monospacedDigit()
        }
        .onAppear { start = Date().addingTimeInterval(delay) }
    }
}

/// Falling confetti and, at the start, a burst from the middle.
struct Confetti: View {
    var count = 70
    var burst = true
    var colors: [Color] = [Theme.accent, Color(hex: 0xffb347), Color(hex: 0xe254a8), Color(hex: 0x5d67ee), Color(hex: 0x19c0e6), .white]
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation) { tl in
            Canvas { g, size in
                let t = tl.date.timeIntervalSince(start)
                let W = Double(size.width), H = Double(size.height)
                for i in 0..<count {
                    var r = SeededRandom(UInt64(i * 7919 + 17))
                    let col = colors[i % colors.count]
                    let w = 4 + r.next() * 6, h = 6 + r.next() * 8
                    var x: Double, y: Double, alpha = 1.0
                    if burst && t < 2.2 {
                        let ang = r.next() * .pi * 2, v = 160 + r.next() * 380
                        x = W / 2 + cos(ang) * v * t
                        y = H * 0.42 + sin(ang) * v * t + 260 * t * t
                        alpha = max(0, 1 - t / 2.2)
                    } else {
                        let speed = 40 + r.next() * 70
                        let tt = burst ? t - 2.2 : t
                        x = r.next() * W + sin(tt * (0.8 + r.next()) + Double(i)) * 18
                        y = (r.next() * H + tt * speed).truncatingRemainder(dividingBy: H + 40) - 20
                        alpha = min(1, tt / 1.2) * 0.75
                    }
                    let rot = Angle.degrees(t * (90 + r.next() * 200) + Double(i * 37))
                    var c = g
                    c.opacity = alpha
                    c.translateBy(x: CGFloat(x), y: CGFloat(y))
                    c.rotate(by: rot)
                    c.fill(Path(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerRadius: 1.5), with: .color(col))
                }
            }
        }
        .allowsHitTesting(false)
        .onAppear { start = Date() }
    }
}

struct SeededRandom {
    private var s: UInt64
    init(_ seed: UInt64) { s = seed &* 6364136223846793005 &+ 1442695040888963407 }
    mutating func next() -> Double {
        s = s &* 6364136223846793005 &+ 1442695040888963407
        return Double((s >> 33) % 1_000_000) / 1_000_000
    }
}

/// Soft coloured blobs that drift slowly: the background of the summaries.
struct Aurora: View {
    let colors: [Color]
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            GeometryReader { g in
                ZStack {
                    Color(hex: 0x07080c)
                    ForEach(0..<4, id: \.self) { i in
                        let a = t / (9 + Double(i) * 3) + Double(i) * 1.7
                        Circle()
                            .fill(colors[i % colors.count])
                            .frame(width: g.size.width * 0.95, height: g.size.width * 0.95)
                            .offset(x: CGFloat(cos(a)) * g.size.width * 0.32,
                                    y: CGFloat(sin(a * 1.3)) * g.size.height * 0.28 + CGFloat(i - 2) * 60)
                            .opacity(0.75)
                    }
                }
                .blur(radius: 70)
            }
        }
        .ignoresSafeArea()
    }
}

private func plural(_ n: Int, _ one: String, _ many: String? = nil) -> String {
    "\(n.formatted()) \(n == 1 ? one : (many ?? one + "s"))"
}

// MARK: - Top page

enum TopRange: String, CaseIterable, Identifiable {
    case month = "This Month", last = "Last Month", year = "This Year", all = "All Time"
    var id: String { rawValue }
    var period: StatPeriod {
        switch self {
        case .month: return .month(StatPeriod.monthKey())
        case .last: return .month(StatPeriod.lastMonthKey())
        case .year: return .year(StatPeriod.thisYear)
        case .all: return .all
        }
    }
    var label: String {
        switch self {
        case .month: return "Your " + StatPeriod.monthName(StatPeriod.monthKey())
        case .last: return "Your " + StatPeriod.monthName(StatPeriod.lastMonthKey())
        case .year: return "Your " + StatPeriod.thisYear
        case .all: return "All time"
        }
    }
}

struct TopView: View {
    @EnvironmentObject var lib: Library
    @AppStorage("top.range") private var rangeRaw = TopRange.month.rawValue

    private var range: TopRange { TopRange(rawValue: rangeRaw) ?? .month }

    var body: some View {
        let sum = Summary.make(lib.statItems(), range.period)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("LIBRARY").font(.dm(11, .bold)).tracking(1.4).foregroundStyle(Theme.accent)
                    Text("Top").font(.dm(32, .heavy)).tracking(-0.8)
                    Text("Phone and computer together").font(.dm(13)).foregroundStyle(Theme.muted)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(TopRange.allCases) { r in
                            Button { withAnimation(.spring(response: 0.35)) { rangeRaw = r.rawValue }; Haptic.tick() } label: {
                                Text(r.rawValue)
                                    .font(.dm(14, .semibold))
                                    .foregroundStyle(range == r ? Color.white : Theme.text)
                                    .padding(.horizontal, 14).frame(height: 34)
                                    .background(range == r ? Theme.accent : Theme.panel2, in: Capsule())
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(PressScale(scale: 0.95))
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.horizontal, -16)

                RecapButtons()

                if sum.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "chart.bar.fill").font(.system(size: 36)).foregroundStyle(Theme.accent)
                        Text("Nothing here yet").font(.dm(18, .bold))
                        Text("Play some music. A song counts after about 30 seconds.")
                            .font(.dm(14)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 50)
                } else {
                    TopContent(sum: sum, label: range.label).id(range)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            MiniSpacer()
        }
        .background(PageTint())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .task { await ComputerLink.shared.syncStats() }
    }
}

/// Opens the page with every monthly summary and year story.
struct RecapButtons: View {
    var body: some View {
        NavigationLink { SummariesView() } label: {
            HStack(spacing: 10) {
                Image(systemName: "calendar").font(.system(size: 16, weight: .bold))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Monthly & yearly summaries").font(.dm(15, .bold))
                    Text("Every month you listened, and each year's story").font(.dm(12)).opacity(0.85)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16).frame(height: 60)
            .background(LinearGradient(colors: [Color(hex: 0x8b4af0), Color(hex: 0xe254a8)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale(scale: 0.97))
    }
}

/// Home, under Play all / Shuffle: "Your November summary is ready · Tap to view".
struct RecapBanner: View {
    @ObservedObject private var recap = Recap.shared

    var body: some View {
        if let k = recap.ready {
            let isYear: Bool = { if case .year = k { return true } else { return false } }()
            let title: String = {
                switch k {
                case .month(let m): return "Your \(StatPeriod.monthName(m)) summary is ready"
                case .year(let y): return "Your \(y) in music is ready"
                }
            }()
            Button { Haptic.tap(); recap.open(k) } label: {
                HStack(spacing: 12) {
                    Image(systemName: isYear ? "sparkles" : "calendar")
                        .font(.system(size: 18, weight: .bold))
                        .frame(width: 40, height: 40)
                        .background(Color.white.a(0.2), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.dm(15, .bold)).lineLimit(1).minimumScaleFactor(0.8)
                        Text("Tap to view").font(.dm(12.5, .semibold)).opacity(0.85)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(12)
                .background(
                    LinearGradient(colors: isYear ? [Color(hex: 0x8b4af0), Color(hex: 0xe254a8), Theme.accent] : [Theme.accent, Color(hex: 0xff8a3d)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: Theme.accent.a(0.3), radius: 12, y: 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScale(scale: 0.97))
            .padding(.top, 14)
            .transition(.scale(scale: 0.9).combined(with: .opacity))
        }
    }
}

/// Every month with listening, by year, and the story of each finished year.
struct SummariesView: View {
    @EnvironmentObject var lib: Library

    var body: some View {
        let items = lib.statItems()
        let av = Recap.available(items)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("LIBRARY").font(.dm(11, .bold)).tracking(1.4).foregroundStyle(Theme.accent)
                    Text("Summaries").font(.dm(32, .heavy)).tracking(-0.8)
                    Text("A new one every month. Your year story comes on December 30.").font(.dm(13)).foregroundStyle(Theme.muted)
                }
                if av.months.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "calendar").font(.system(size: 36)).foregroundStyle(Theme.accent)
                        Text("No summaries yet").font(.dm(18, .bold))
                        Text("Listen to some music. Your first summary comes at the start of next month.")
                            .font(.dm(14)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 50)
                }
                ForEach(av.years, id: \.self) { y in yearCard(y, Summary.make(items, .year(y))) }
                let byYear = Dictionary(grouping: av.months) { String($0.prefix(4)) }
                ForEach(byYear.keys.sorted(by: >), id: \.self) { y in
                    Text(y).font(.dm(20, .heavy)).padding(.top, 4)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(byYear[y] ?? [], id: \.self) { m in monthCard(m, Summary.make(items, .month(m))) }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            MiniSpacer()
        }
        .background(PageTint())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .task { await ComputerLink.shared.syncStats() }
    }

    private func yearCard(_ y: String, _ s: Summary) -> some View {
        Button { Haptic.tap(); Recap.shared.open(.year(y)) } label: {
            HStack(spacing: 14) {
                Text(y).font(.dm(40, .heavy)).tracking(-1.5)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your year in music").font(.dm(15, .bold))
                    Text("\(s.minutes.formatted()) minutes · \(s.artists.first?.name ?? "")").font(.dm(12.5)).opacity(0.85).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "play.circle.fill").font(.system(size: 30))
            }
            .foregroundStyle(.white)
            .padding(18)
            .background(
                ZStack {
                    LinearGradient(colors: [Color(hex: 0x8b4af0), Color(hex: 0xe254a8), Theme.accent], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Confetti(count: 24, burst: false)
                })
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale(scale: 0.97))
    }

    private func monthCard(_ m: String, _ s: Summary) -> some View {
        let c = Theme.worlds[Theme.stableHash(m) % Theme.worlds.count]
        return Button { Haptic.tap(); Recap.shared.open(.month(m)) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(StatPeriod.monthName(m)).font(.dm(19, .heavy))
                Text("\(s.minutes.formatted()) min").font(.dm(13, .semibold)).opacity(0.9)
                Spacer(minLength: 6)
                HStack(spacing: 8) {
                    ArtworkView(track: s.artists.first?.track, seed: s.artists.first?.name ?? m, corner: 20).frame(width: 30, height: 30)
                    Text(s.artists.first?.name ?? "").font(.dm(12, .semibold)).lineLimit(1)
                }
            }
            .foregroundStyle(.white)
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 130, alignment: .leading)
            .background(LinearGradient(colors: [c, c.a(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale(scale: 0.96))
    }
}

struct TopContent: View {
    @EnvironmentObject var lib: Library
    let sum: Summary
    let label: String
    @State private var shown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            hero
            HStack(spacing: 10) {
                if let a = sum.artists.first { NumberOne(kind: "Top artist", item: a, round: true) }
                if let s = sum.songs.first { NumberOne(kind: "Top song", item: s, round: false) }
            }
            if let al = sum.albums.first { NumberOne(kind: "Top album", item: al, round: false, wide: true) }

            Text("Top songs").font(.dm(20, .heavy)).padding(.top, 4)
            VStack(spacing: 0) {
                ForEach(Array(sum.songs.prefix(25).enumerated()), id: \.offset) { i, s in
                    RankRow(rank: i + 1, item: s, unit: "play") { play(from: i) }
                }
            }
            if sum.artists.count > 1 { shelf("Top artists", Array(sum.artists.prefix(10)), round: true) }
            if sum.albums.count > 1 { shelf("Top albums", Array(sum.albums.prefix(10)), round: false) }
        }
        .opacity(shown ? 1 : 0)
        .offset(y: shown ? 0 : 18)
        .onAppear { withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) { shown = true } }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label.uppercased()).font(.dm(11, .bold)).tracking(1.4).foregroundStyle(Color.white.a(0.85))
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                CountUp(to: Double(sum.minutes), format: { Int($0.rounded()).formatted() })
                    .font(.dm(48, .heavy)).tracking(-1.5)
                Text("minutes").font(.dm(18, .bold))
            }
            .foregroundStyle(.white)
            Text("\(plural(sum.plays, "play")) · \(plural(sum.songs.count, "song")) · \(plural(sum.artists.count, "artist"))")
                .font(.dm(13.5, .semibold)).foregroundStyle(Color.white.a(0.85))
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                LinearGradient(colors: [Theme.accent, Color(hex: 0xe254a8)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle().fill(Color(hex: 0xffb347).a(0.55)).frame(width: 180).blur(radius: 40).offset(x: 120, y: -50)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: Theme.accent.a(0.35), radius: 18, y: 8)
    }

    private func shelf(_ title: String, _ list: [Ranked], round: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.dm(20, .heavy))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(Array(list.enumerated()), id: \.offset) { i, r in
                        VStack(alignment: round ? .center : .leading, spacing: 6) {
                            ArtworkView(track: r.track, seed: r.name, corner: round ? 60 : 10)
                                .frame(width: 116, height: 116)
                                .overlay(alignment: .topLeading) {
                                    Text("\(i + 1)").font(.dm(13, .heavy)).foregroundStyle(.white)
                                        .frame(width: 26, height: 26).background(Theme.accent, in: Circle()).offset(x: -4, y: -4)
                                }
                            Text(r.name).font(.dm(13, .semibold)).lineLimit(1)
                            Text(plural(r.n, "play")).font(.dm(11.5)).foregroundStyle(Theme.muted)
                        }
                        .frame(width: 120)
                    }
                }
                .padding(.horizontal, 16).padding(.top, 4)
            }
            .padding(.horizontal, -16)
        }
    }

    private func play(from i: Int) {
        let list = sum.songs.prefix(50).compactMap(\.track)
        guard let t = sum.songs[i].track, let start = list.firstIndex(where: { $0.id == t.id }) else {
            lib.toast = "This song is only on the computer"
            return
        }
        Player.shared.play(Array(list), start: start, shuffled: false)
    }
}

struct NumberOne: View {
    let kind: String
    let item: Ranked
    var round: Bool
    var wide = false

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(track: item.track, seed: item.name, corner: round ? 40 : 10)
                .frame(width: wide ? 64 : 52, height: wide ? 64 : 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.uppercased()).font(.dm(10, .bold)).tracking(1.2).foregroundStyle(Theme.accent)
                Text(item.name).font(.dm(15, .bold)).lineLimit(1)
                Text(wide && !item.sub.isEmpty ? "\(item.sub) · \(plural(item.n, "play"))" : "\(plural(item.n, "play")) · \(fmtListen(item.s))")
                    .font(.dm(12)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.fg.a(0.06)))
    }
}

struct RankRow: View {
    let rank: Int
    let item: Ranked
    let unit: String
    var light = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text("\(rank)").font(.dm(14, .heavy).monospacedDigit())
                    .foregroundStyle(rank <= 3 ? Theme.accent : (light ? Color.white.a(0.6) : Theme.dim)).frame(width: 24)
                ArtworkView(track: item.track, seed: item.name, corner: 7).frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(.dm(15, .semibold)).foregroundStyle(light ? .white : Theme.text).lineLimit(1)
                    Text(item.sub).font(.dm(13)).foregroundStyle(light ? Color.white.a(0.7) : Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 6)
                Text(plural(item.n, unit)).font(.dm(12.5, .semibold).monospacedDigit())
                    .foregroundStyle(light ? Color.white.a(0.8) : Theme.muted)
            }
            .padding(.vertical, 6)
            .opacity(item.track == nil && !light ? 0.75 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
    }
}

// MARK: - Monthly summary

struct MonthRecapView: View {
    @EnvironmentObject var lib: Library
    @Environment(\.dismiss) private var dismiss
    let month: String
    @State private var step = 0

    var body: some View {
        let sum = Summary.make(lib.statItems(), .month(month))
        ZStack {
            Aurora(colors: [Theme.accent, Color(hex: 0xe254a8), Color(hex: 0xffb347), Color(hex: 0x8b4af0)])
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("MONTHLY SUMMARY").font(.dm(12, .bold)).tracking(1.6).foregroundStyle(Color.white.a(0.8))
                        Text("Your \(StatPeriod.monthName(month, withYear: true))").font(.dm(36, .heavy)).tracking(-1)
                    }
                    .reveal(step >= 1)

                    if sum.isEmpty {
                        Text("No listening this month yet.").font(.dm(16)).foregroundStyle(Color.white.a(0.8))
                    } else {
                        card {
                            Text("YOU LISTENED FOR").font(.dm(11, .bold)).tracking(1.4).foregroundStyle(Color.white.a(0.75))
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                CountUp(to: Double(sum.minutes), duration: 2, delay: 0.3, format: { Int($0.rounded()).formatted() })
                                    .font(.dm(56, .heavy)).tracking(-2)
                                Text("min").font(.dm(20, .bold))
                            }
                            Text("\(plural(sum.plays, "play")) · \(plural(sum.songs.count, "different song")) · about \(max(1, sum.minutes / 30)) min a day")
                                .font(.dm(13.5, .semibold)).foregroundStyle(Color.white.a(0.8))
                        }
                        .reveal(step >= 2)

                        if let a = sum.artists.first {
                            spotlight("Artist of the month", a, round: true, extra: "\(Int((a.s / max(sum.secs, 1) * 100).rounded()))% of your listening")
                                .reveal(step >= 3)
                        }
                        if let s = sum.songs.first {
                            spotlight("Song of the month", s, round: false, extra: "\(plural(s.n, "time")) · \(fmtListen(s.s))")
                                .reveal(step >= 4)
                        }
                        if let al = sum.albums.first {
                            spotlight("Album of the month", al, round: false, extra: "\(al.sub) · \(plural(al.n, "play"))")
                                .reveal(step >= 5)
                        }
                        card {
                            Text("TOP 5").font(.dm(11, .bold)).tracking(1.4).foregroundStyle(Color.white.a(0.75))
                            ForEach(Array(sum.songs.prefix(5).enumerated()), id: \.offset) { i, s in
                                RankRow(rank: i + 1, item: s, unit: "play", light: true) {}
                                    .allowsHitTesting(false)
                            }
                        }
                        .reveal(step >= 6)

                        Button {
                            let list = sum.songs.prefix(50).compactMap(\.track)
                            if !list.isEmpty { Player.shared.play(Array(list), start: 0, shuffled: false); dismiss() }
                        } label: {
                            Label("Play your top songs", systemImage: "play.fill")
                                .font(.dm(16, .bold)).foregroundStyle(.black)
                                .frame(maxWidth: .infinity).frame(height: 52)
                                .background(.white, in: Capsule())
                        }
                        .buttonStyle(PressScale(scale: 0.96))
                        .reveal(step >= 6)
                    }
                }
                .foregroundStyle(.white)
                .padding(20)
                .padding(.top, 40)
            }
            closeButton
        }
        .preferredColorScheme(.dark)
        .task {
            for i in 1...6 {
                try? await Task.sleep(nanoseconds: i == 1 ? 150_000_000 : 380_000_000)
                withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) { step = i }
            }
        }
    }

    private var closeButton: some View {
        VStack {
            HStack {
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 36, height: 36).background(Color.white.a(0.18), in: Circle())
                }
            }
            Spacer()
        }
        .padding(.horizontal, 16).padding(.top, 8)
    }

    private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8, content: c)
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.a(0.12), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.white.a(0.15)))
    }

    private func spotlight(_ title: String, _ r: Ranked, round: Bool, extra: String) -> some View {
        card {
            HStack(spacing: 14) {
                ArtworkView(track: r.track, seed: r.name, corner: round ? 50 : 12)
                    .frame(width: 84, height: 84)
                    .shadow(color: Color.black.a(0.4), radius: 12, y: 6)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title.uppercased()).font(.dm(10.5, .bold)).tracking(1.3).foregroundStyle(Color.white.a(0.75))
                    Text(r.name).font(.dm(21, .heavy)).lineLimit(2).minimumScaleFactor(0.7)
                    Text(extra).font(.dm(13)).foregroundStyle(Color.white.a(0.8)).lineLimit(1)
                }
            }
        }
    }
}

private struct Reveal: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        content
            .opacity(on ? 1 : 0)
            .offset(y: on ? 0 : 30)
            .scaleEffect(on ? 1 : 0.96, anchor: .top)
    }
}

extension View {
    func reveal(_ on: Bool) -> some View { modifier(Reveal(on: on)) }
}
