import SwiftUI

/// The year in music: full-screen pages that move on by themselves, like stories.
/// Tap right for next, left for back, hold to pause.
struct YearStoryView: View {
    @EnvironmentObject var lib: Library
    @Environment(\.dismiss) private var dismiss
    let year: String

    @State private var page = 0
    @State private var progress = 0.0
    @State private var paused = false
    @State private var data: YearData?

    private let pageSecs = 7.0

    var body: some View {
        ZStack {
            Aurora(colors: palette(page)).animation(.easeInOut(duration: 1.2), value: page)
            if let d = data {
                Group {
                    if d.sum.isEmpty { emptyPage } else { pageView(d) }
                }
                .id(page)
                .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 1.04)), removal: .opacity))
                .padding(.horizontal, 24)
                .padding(.top, 70)
                .padding(.bottom, 40)
                taps(d)
                topBar(d)
            }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .onAppear { data = YearData(year: year, items: lib.statItems()) }
        .task(id: page) {
            progress = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 50_000_000)
                if paused { continue }
                progress += 0.05 / pageSecs
                if progress >= 1 {
                    if let d = data, page < d.pageCount - 1 { go(page + 1) }
                    return
                }
            }
        }
    }

    private func go(_ p: Int) {
        guard let d = data else { return }
        let n = max(0, min(d.pageCount - 1, p))
        if n == page { progress = 0; return }
        Haptic.tick()
        withAnimation(.easeInOut(duration: 0.45)) { page = n }
    }

    private func palette(_ p: Int) -> [Color] {
        let all: [[UInt32]] = [
            [0xff5b37, 0xe254a8, 0x8b4af0, 0xffb347], [0x5d67ee, 0x19c0e6, 0x8b4af0, 0x2f93d6],
            [0x22c58b, 0x19c0e6, 0x5d67ee, 0x22c58b], [0xe254a8, 0xff5b37, 0x8b4af0, 0xff3d5a],
            [0xff8a3d, 0xf2b01e, 0xff5b37, 0xe254a8], [0x8b4af0, 0x5d67ee, 0xe254a8, 0x19c0e6],
            [0x19c0e6, 0x2f93d6, 0x22c58b, 0x5d67ee], [0xff3d5a, 0x8b4af0, 0xffb347, 0xe254a8],
            [0xff5b37, 0x8b4af0, 0x19c0e6, 0xffb347]
        ]
        return all[p % all.count].map { Color(hex: $0) }
    }

    // MARK: Chrome

    private func topBar(_ d: YearData) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(0..<d.pageCount, id: \.self) { i in
                    GeometryReader { g in
                        Capsule().fill(Color.white.a(0.25))
                            .overlay(alignment: .leading) {
                                Capsule().fill(.white)
                                    .frame(width: g.size.width * (i < page ? 1 : (i == page ? progress : 0)))
                            }
                    }
                    .frame(height: 3)
                }
            }
            HStack {
                Text("DB MUSIC · \(year) WRAPPED").font(.dm(11, .bold)).tracking(1.4).opacity(0.85)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .bold))
                        .frame(width: 34, height: 34).background(Color.white.a(0.18), in: Circle())
                }
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
    }

    private func taps(_ d: YearData) -> some View {
        HStack(spacing: 0) {
            Color.clear.contentShape(Rectangle()).frame(maxWidth: .infinity)
                .onTapGesture { go(page - 1) }
            Color.clear.contentShape(Rectangle()).frame(maxWidth: .infinity)
                .onTapGesture { go(page + 1) }
                .frame(maxWidth: .infinity)
        }
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.25)
                .onChanged { _ in paused = true }
                .onEnded { _ in paused = false }
        )
        .simultaneousGesture(DragGesture(minimumDistance: 0).onEnded { _ in paused = false })
        // The last page has its own buttons.
        .allowsHitTesting(page < d.pageCount - 1)
        .padding(.top, 70)
    }

    // MARK: Pages

    @ViewBuilder private func pageView(_ d: YearData) -> some View {
        switch page {
        case 0: IntroPage(year: year)
        case 1: MinutesPage(d: d)
        case 2: VarietyPage(d: d)
        case 3: ArtistPage(d: d)
        case 4: SongsPage(d: d)
        case 5: AlbumPage(d: d)
        case 6: MonthsPage(d: d)
        case 7: PersonaPage(d: d)
        default: OutroPage(d: d) { dismiss() }
        }
    }

    private var emptyPage: some View {
        VStack(spacing: 14) {
            Spacer()
            Text(year).font(.dm(80, .heavy))
            Text("Not much music this year yet.").font(.dm(18, .semibold))
            Text("Listen a bit and come back.").font(.dm(15)).opacity(0.8)
            Spacer()
        }
    }
}

// MARK: - Numbers behind the story

struct YearData {
    let year: String
    let sum: Summary
    let days: Double

    init(year: String, items: [StatItem]) {
        self.year = year
        sum = Summary.make(items, .year(year))
        let cal = Calendar.current
        if year == StatPeriod.thisYear {
            days = Double(cal.ordinality(of: .day, in: .year, for: Date()) ?? 365)
        } else {
            days = 365
        }
    }

    var pageCount: Int { sum.isEmpty ? 1 : 9 }
    var hours: Double { sum.secs / 3600 }
    var flights: Double { hours / 11 }            // Istanbul → New York is about 11 hours
    var perDay: Int { Int((Double(sum.minutes) / max(days, 1)).rounded()) }
    var topShare: Int { Int(((sum.artists.first?.s ?? 0) / max(sum.secs, 1) * 100).rounded()) }
    var busiest: Int? {
        guard let m = sum.months.enumerated().max(by: { $0.element.s < $1.element.s }), m.element.s > 0 else { return nil }
        return m.offset
    }
    var songEvery: Int? {
        guard let n = sum.songs.first?.n, n > 0 else { return nil }
        return max(1, Int((days / Double(n)).rounded()))
    }

    var persona: (title: String, icon: String, text: String) {
        if topShare >= 25, let a = sum.artists.first {
            return ("The Loyal Fan", "heart.fill", "A quarter of your year went to \(a.name). That's real love.")
        }
        if (sum.songs.first?.n ?? 0) >= 40 {
            return ("On Repeat", "repeat", "When you love a song, you really love it. Again. And again.")
        }
        if sum.artists.count >= 40 {
            return ("The Explorer", "safari.fill", "\(sum.artists.count) artists. You never stay in one place for long.")
        }
        return ("The Mood Mixer", "slider.horizontal.3", "A bit of everything, picked for the moment. Never boring.")
    }
}

private func monthShort(_ i: Int) -> String { DateFormatter().shortStandaloneMonthSymbols[i] }
private func monthLong(_ i: Int) -> String { DateFormatter().standaloneMonthSymbols[i] }

/// Shows its content with a delay: fade and slide up.
private struct Late<C: View>: View {
    let delay: Double
    @ViewBuilder var content: () -> C
    @State private var on = false
    var body: some View {
        content()
            .opacity(on ? 1 : 0)
            .offset(y: on ? 0 : 24)
            .blur(radius: on ? 0 : 6)
            .onAppear { withAnimation(.spring(response: 0.7, dampingFraction: 0.8).delay(delay)) { on = true } }
    }
}

private struct IntroPage: View {
    let year: String
    @State private var on = false
    var body: some View {
        ZStack {
            Confetti()
            VStack(spacing: 18) {
                Spacer()
                HStack(spacing: 0) {
                    ForEach(Array(year.enumerated()), id: \.offset) { i, ch in
                        Text(String(ch))
                            .font(.dm(110, .heavy)).tracking(-4)
                            .rotation3DEffect(.degrees(on ? 0 : 90), axis: (x: 1, y: 0, z: 0))
                            .offset(y: on ? 0 : 60)
                            .opacity(on ? 1 : 0)
                            .animation(.spring(response: 0.7, dampingFraction: 0.6).delay(0.15 + Double(i) * 0.12), value: on)
                    }
                }
                .shadow(color: Color.black.a(0.3), radius: 20, y: 10)
                Late(delay: 0.9) { Text("Your year in music").font(.dm(26, .heavy)) }
                Late(delay: 1.3) {
                    Text("Phone, computer and TV together.\nLet's see what you've been up to.")
                        .font(.dm(16)).multilineTextAlignment(.center).opacity(0.85)
                }
                Spacer()
                Late(delay: 2.2) { Text("Tap to continue").font(.dm(13, .semibold)).opacity(0.6) }
            }
        }
        .onAppear { on = true }
    }
}

private struct MinutesPage: View {
    let d: YearData
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Spacer()
            Late(delay: 0.1) { Text("This year you listened for").font(.dm(22, .bold)) }
            CountUp(to: Double(d.sum.minutes), duration: 2.4, delay: 0.5, format: { Int($0.rounded()).formatted() })
                .font(.dm(76, .heavy)).tracking(-3).minimumScaleFactor(0.5).lineLimit(1)
            Late(delay: 0.6) { Text("minutes").font(.dm(28, .heavy)).opacity(0.9) }
            Late(delay: 2.9) {
                Text(d.hours >= 48
                     ? "That's \(Int(d.hours).formatted()) hours. \(String(format: "%.1f", d.hours / 24)) full days of nothing but music."
                     : "That's \(String(format: "%.1f", d.hours)) hours of music.")
                    .font(.dm(19, .semibold))
            }
            if d.flights >= 1 {
                Late(delay: 3.6) {
                    Label("Enough to fly Istanbul to New York \(Int(d.flights)) \(Int(d.flights) == 1 ? "time" : "times"), with music the whole way.",
                          systemImage: "airplane")
                        .font(.dm(16)).opacity(0.9)
                }
            }
            Late(delay: 4.2) { Text("About \(d.perDay) minutes every single day.").font(.dm(16)).opacity(0.85) }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct VarietyPage: View {
    let d: YearData
    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            Spacer()
            Late(delay: 0.1) { Text("You pressed play").font(.dm(22, .bold)) }
            big(Double(d.sum.plays), "times", 0.4)
            big(Double(d.sum.songs.count), "different songs", 1.4)
            big(Double(d.sum.artists.count), "artists", 2.4)
            Late(delay: 3.6) {
                Text(d.sum.songs.count > 0 ? "Each song you played, you came back to about \(max(1, d.sum.plays / max(d.sum.songs.count, 1))) times." : "")
                    .font(.dm(16)).opacity(0.85)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func big(_ v: Double, _ label: String, _ delay: Double) -> some View {
        Late(delay: delay) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                CountUp(to: v, duration: 1.4, delay: delay, format: { Int($0.rounded()).formatted() })
                    .font(.dm(58, .heavy)).tracking(-2)
                Text(label).font(.dm(20, .bold)).opacity(0.9)
            }
        }
    }
}

private struct ArtistPage: View {
    let d: YearData
    @State private var spin = false
    @State private var on = false
    var body: some View {
        let a = d.sum.artists.first
        VStack(spacing: 18) {
            Spacer()
            Late(delay: 0.1) { Text("Your #1 artist").font(.dm(22, .bold)) }
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .trim(from: 0, to: 0.7)
                        .stroke(AngularGradient(colors: [Color.white.a(0), Color.white.a(0.8)], center: .center), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .frame(width: 230 + CGFloat(i) * 34, height: 230 + CGFloat(i) * 34)
                        .rotationEffect(.degrees(spin ? (i % 2 == 0 ? 360 : -360) : 0))
                        .animation(.linear(duration: 6 + Double(i) * 2).repeatForever(autoreverses: false), value: spin)
                }
                ArtworkView(track: a?.track, seed: a?.name ?? "artist", corner: 110)
                    .frame(width: 210, height: 210)
                    .shadow(color: Color.black.a(0.45), radius: 24, y: 12)
                    .scaleEffect(on ? 1 : 0.3)
                    .opacity(on ? 1 : 0)
            }
            .frame(height: 310)
            Late(delay: 0.9) { Text(a?.name ?? "").font(.dm(36, .heavy)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.6) }
            Late(delay: 1.5) { Text("\(a?.n.formatted() ?? "0") plays · \(fmtListen(a?.s ?? 0))").font(.dm(17, .semibold)).opacity(0.9) }
            Late(delay: 2.3) { Text("\(d.topShare)% of everything you heard this year.").font(.dm(16)).opacity(0.85) }
            if d.sum.artists.count > 1 {
                Late(delay: 3.1) {
                    Text("Then came " + d.sum.artists.dropFirst().prefix(3).map(\.name).joined(separator: ", ") + ".")
                        .font(.dm(15)).opacity(0.75).multilineTextAlignment(.center)
                }
            }
            Spacer()
        }
        .onAppear {
            spin = true
            withAnimation(.spring(response: 0.8, dampingFraction: 0.6).delay(0.3)) { on = true }
        }
    }
}

private struct SongsPage: View {
    let d: YearData
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            Late(delay: 0.1) { Text("Your top songs").font(.dm(30, .heavy)) }
            ForEach(Array(d.sum.songs.prefix(5).enumerated()), id: \.offset) { i, s in
                SlideIn(delay: 0.5 + Double(i) * 0.35) {
                    HStack(spacing: 14) {
                        Text("\(i + 1)").font(.dm(i == 0 ? 34 : 24, .heavy)).frame(width: 34)
                        ArtworkView(track: s.track, seed: s.name, corner: 10)
                            .frame(width: i == 0 ? 78 : 56, height: i == 0 ? 78 : 56)
                            .shadow(color: Color.black.a(0.35), radius: 10, y: 5)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.name).font(.dm(i == 0 ? 20 : 16, .bold)).lineLimit(1)
                            Text("\(s.sub) · \(s.n) plays").font(.dm(13)).opacity(0.8).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            if let s = d.sum.songs.first, let every = d.songEvery {
                Late(delay: 2.6) {
                    Text(every <= 1
                         ? "You played “\(s.name)” \(s.n) times. More than once a day!"
                         : "You played “\(s.name)” \(s.n) times. About once every \(every) days.")
                        .font(.dm(16, .semibold)).padding(.top, 8)
                }
            }
            Spacer()
        }
    }
}

private struct SlideIn<C: View>: View {
    let delay: Double
    @ViewBuilder var content: () -> C
    @State private var on = false
    var body: some View {
        content()
            .offset(x: on ? 0 : 260)
            .opacity(on ? 1 : 0)
            .onAppear { withAnimation(.spring(response: 0.6, dampingFraction: 0.75).delay(delay)) { on = true } }
    }
}

private struct AlbumPage: View {
    let d: YearData
    @State private var on = false
    var body: some View {
        let al = d.sum.albums.first
        VStack(spacing: 20) {
            Spacer()
            Late(delay: 0.1) { Text("The album you couldn't put down").font(.dm(22, .bold)).multilineTextAlignment(.center) }
            ZStack {
                // A record sliding out of its sleeve.
                Circle()
                    .fill(RadialGradient(colors: [Color(hex: 0x2a2a2a), .black], center: .center, startRadius: 10, endRadius: 120))
                    .overlay(Circle().stroke(Color.white.a(0.08), lineWidth: 1).padding(30))
                    .overlay(Circle().stroke(Color.white.a(0.06), lineWidth: 1).padding(55))
                    .frame(width: 220, height: 220)
                    .offset(x: on ? 70 : 0)
                    .rotationEffect(.degrees(on ? 200 : 0))
                ArtworkView(track: al?.track, seed: al?.name ?? "album", corner: 8)
                    .frame(width: 230, height: 230)
                    .shadow(color: Color.black.a(0.5), radius: 20, y: 10)
                    .offset(x: on ? -30 : 0)
            }
            .frame(height: 260)
            Late(delay: 1.2) { Text(al?.name ?? "").font(.dm(30, .heavy)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.6) }
            Late(delay: 1.6) { Text(al?.sub ?? "").font(.dm(18, .semibold)).opacity(0.85) }
            Late(delay: 2.2) { Text("\(al?.n.formatted() ?? "0") plays · \(fmtListen(al?.s ?? 0))").font(.dm(16)).opacity(0.85) }
            Spacer()
        }
        .onAppear { withAnimation(.spring(response: 1.1, dampingFraction: 0.7).delay(0.5)) { on = true } }
    }
}

private struct MonthsPage: View {
    let d: YearData
    @State private var on = false
    var body: some View {
        let maxS = max(d.sum.months.map(\.s).max() ?? 1, 1)
        VStack(alignment: .leading, spacing: 18) {
            Spacer()
            Late(delay: 0.1) { Text("Your year, month by month").font(.dm(26, .heavy)) }
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(0..<12, id: \.self) { i in
                    let v = d.sum.months.indices.contains(i) ? d.sum.months[i].s : 0
                    VStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(i == d.busiest ? Color.white : Color.white.a(0.45))
                            .frame(height: on ? max(4, 220 * v / maxS) : 4)
                            .animation(.spring(response: 0.7, dampingFraction: 0.7).delay(0.4 + Double(i) * 0.08), value: on)
                        Text(String(monthShort(i).prefix(1))).font(.dm(12, .bold)).opacity(0.8)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 250, alignment: .bottom)
            if let b = d.busiest {
                Late(delay: 1.8) {
                    Text("\(monthLong(b)) was your biggest month: \(fmtListen(d.sum.months[b].s)) of music.")
                        .font(.dm(18, .semibold))
                }
            }
            Spacer()
        }
        .onAppear { on = true }
    }
}

private struct PersonaPage: View {
    let d: YearData
    @State private var on = false
    @State private var pulse = false
    var body: some View {
        let p = d.persona
        VStack(spacing: 20) {
            Spacer()
            Late(delay: 0.1) { Text("Your listening type is").font(.dm(20, .bold)) }
            ZStack {
                Circle().fill(Color.white.a(0.12)).frame(width: 220, height: 220).scaleEffect(pulse ? 1.12 : 0.95)
                    .animation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true), value: pulse)
                Circle().fill(Color.white.a(0.18)).frame(width: 160, height: 160)
                Image(systemName: p.icon).font(.system(size: 64, weight: .bold))
                    .rotationEffect(.degrees(on ? 0 : -180))
                    .scaleEffect(on ? 1 : 0.2)
            }
            .frame(height: 240)
            Late(delay: 0.9) { Text(p.title).font(.dm(40, .heavy)).multilineTextAlignment(.center) }
            Late(delay: 1.5) { Text(p.text).font(.dm(17)).multilineTextAlignment(.center).opacity(0.9) }
            Spacer()
        }
        .onAppear {
            pulse = true
            withAnimation(.spring(response: 0.9, dampingFraction: 0.6).delay(0.4)) { on = true }
        }
    }
}

private struct OutroPage: View {
    let d: YearData
    let close: () -> Void
    var body: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 10)
            Late(delay: 0.1) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("\(d.year) WRAPPED").font(.dm(12, .bold)).tracking(1.6).opacity(0.8)
                    HStack(alignment: .top, spacing: 14) {
                        ArtworkView(track: d.sum.artists.first?.track, seed: d.sum.artists.first?.name ?? "a", corner: 12)
                            .frame(width: 96, height: 96)
                        VStack(alignment: .leading, spacing: 6) {
                            row("Minutes", d.sum.minutes.formatted())
                            row("Plays", d.sum.plays.formatted())
                            row("Type", d.persona.title)
                        }
                    }
                    HStack(alignment: .top, spacing: 14) {
                        list("Top artists", d.sum.artists.prefix(5).map(\.name))
                        list("Top songs", d.sum.songs.prefix(5).map(\.name))
                    }
                }
                .padding(20)
                .background(Color.white.a(0.13), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.white.a(0.18)))
            }
            Late(delay: 0.7) {
                Button {
                    let list = d.sum.songs.prefix(50).compactMap(\.track)
                    if !list.isEmpty { Player.shared.play(Array(list), start: 0, shuffled: false); close() }
                } label: {
                    Label("Play your top songs of \(d.year)", systemImage: "play.fill")
                        .font(.dm(16, .bold)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity).frame(height: 52)
                        .background(.white, in: Capsule())
                }
                .buttonStyle(PressScale(scale: 0.96))
            }
            Late(delay: 1.1) {
                Text("See you in \((Int(d.year) ?? 2026) + 1).").font(.dm(18, .heavy)).padding(.top, 4)
            }
            Spacer(minLength: 10)
        }
    }
    private func row(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(k.uppercased()).font(.dm(10, .bold)).tracking(1.2).opacity(0.7)
            Text(v).font(.dm(18, .heavy)).lineLimit(1).minimumScaleFactor(0.7)
        }
    }
    private func list(_ title: String, _ names: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased()).font(.dm(10, .bold)).tracking(1.2).opacity(0.7)
            ForEach(Array(names.enumerated()), id: \.offset) { i, n in
                Text("\(i + 1). \(n)").font(.dm(13.5, .semibold)).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
