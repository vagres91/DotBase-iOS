import SwiftUI

/// Full-screen player.
/// Artwork: tap = play/pause, swipe left/right = next/previous, swipe down = close.
/// Bottom bar: Lyrics · AirPlay · Up Next · About.
struct FullPlayerView: View {
    enum Panel { case none, lyrics, queue, about }

    @EnvironmentObject var player: Player
    @EnvironmentObject var lib: Library
    @Namespace private var ns
    @State private var panel: Panel = .none
    @State private var dragY: CGFloat = 0
    @State private var artDX: CGFloat = 0
    @State private var axis: Axis? = nil
    @State private var picker = false
    @State private var sleepSheet = false
    @State private var soundSheet = false

    var body: some View {
        ZStack {
            BlobBackground(track: player.current, playing: player.isPlaying)
                .clipShape(RoundedRectangle(cornerRadius: dragY > 0 ? 44 : 0, style: .continuous))
                .ignoresSafeArea()
            if let t = player.current {
                GeometryReader { geo in
                    content(t, width: geo.size.width)
                }
            }
        }
        .offset(y: dragY)
        .onChange(of: player.current == nil) { _, empty in if empty { close() } }
        .sheet(isPresented: $picker) {
            if let t = player.current { PlaylistPicker(ids: [t.id]).environmentObject(lib) }
        }
        .sheet(isPresented: $sleepSheet) { SleepSheet().environmentObject(player) }
        .sheet(isPresented: $soundSheet) { SoundSheet().environmentObject(player) }
    }

    // MARK: Layout

    private func content(_ t: Track, width w: CGFloat) -> some View {
        let side = w - 48
        return VStack(spacing: 0) {
            topBar(t)
            if panel == .none {
                Spacer(minLength: 6)
                ArtworkView(track: t, corner: 14)
                    .matchedGeometryEffect(id: "art", in: ns)
                    .frame(width: side, height: side)
                    .shadow(color: Color.black.a(0.5), radius: 28, y: 16)
                    .scaleEffect(player.isPlaying ? 1 : 0.84)
                    .animation(.spring(response: 0.45, dampingFraction: 0.68), value: player.isPlaying)
                    .offset(x: artDX)
                    .rotationEffect(.degrees(Double(artDX) / Double(w) * 6.0))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        Haptic.tap(.medium)
                        player.toggle()
                    }
                    .gesture(artGesture(w))
                Spacer(minLength: 6)
                titleRow(t)
                    .contentShape(Rectangle())
                    .gesture(dismissDrag)
            } else {
                compactHeader(t)
                TabView(selection: $panel) {
                    QueuePanel().tag(Panel.queue)
                    LyricsPanel(clock: player.clock).tag(Panel.lyrics)
                    AboutPanel(track: t).tag(Panel.about)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                        removal: .opacity))
            }
            Scrubber(clock: player.clock).padding(.top, 14)
            controls.padding(.top, 2)
            volumeRow.padding(.top, 6)
            bottomBar.padding(.top, 10).padding(.bottom, 4)
        }
        .padding(.horizontal, 24)
        .foregroundStyle(Theme.fg)
    }

    private func topBar(_ t: Track) -> some View {
        VStack(spacing: 4) {
            Capsule().fill(Theme.fg.a(0.35)).frame(width: 38, height: 5).padding(.top, 6)
            HStack {
                Button { close() } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 20, weight: .semibold))
                        .frame(width: 40, height: 44)
                }
                SleepButton(clock: player.clock, on: player.sleep != nil) { sleepSheet = true }
                Spacer()
                VStack(spacing: 1) {
                    Text(player.remoteDevice.map { "PLAYING ON " + $0.uppercased() } ?? "PLAYING FROM").font(.dm(.caption2).weight(.semibold)).foregroundStyle(Theme.fg.a(0.55))
                    Text(t.album).font(.dm(.footnote).weight(.semibold)).lineLimit(1)
                }
                Spacer()
                Button { Haptic.tap(); soundSheet = true } label: {
                    Image(systemName: "slider.vertical.3")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(player.eq.on ? Theme.accent : Theme.fg)
                        .frame(width: 40, height: 44)
                }
                Menu {
                    if ComputerLink.shared.hasSaved {
                        Button { Task { await ComputerLink.shared.playOnComputer() } } label: {
                            Label("Play on Computer", systemImage: "laptopcomputer")
                        }
                    }
                    Button { picker = true } label: { Label("Add to Playlist…", systemImage: "text.badge.plus") }
                    ShareLink(item: lib.url(for: t)) { Label("Share File", systemImage: "square.and.arrow.up") }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 40, height: 44)
                }
            }
        }
        .buttonStyle(PressScale())
        .contentShape(Rectangle())
        .gesture(dismissDrag)
    }

    private func titleRow(_ t: Track) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(t.title).font(.dm(.title2).bold()).lineLimit(1)
                Button { showArtist(t.artist) } label: {
                    Text(t.artist).font(.dm(.title3)).foregroundStyle(Theme.fg.a(0.65)).lineLimit(1)
                }
                .buttonStyle(PressScale())
            }
            .id(t.id)
            .transition(.push(from: .trailing).combined(with: .opacity))
            Spacer()
            let fav = lib.isFavorite(t.id)
            Button {
                Haptic.tap(.medium)
                withAnimation(.spring(response: 0.3, dampingFraction: 0.5)) { lib.toggleFavorite(t.id) }
            } label: {
                ZStack {
                    StarAz().stroke(Theme.fg, style: StrokeStyle(lineWidth: 1.4, lineJoin: .miter))
                        .opacity(fav ? 0 : 1)
                    StarAz().fill(Theme.accent)
                        .scaleEffect(fav ? 1 : 0.2)
                        .opacity(fav ? 1 : 0)
                }
                .frame(width: 24, height: 24)
                .rotationEffect(.degrees(fav ? 45 : 0))
                .frame(width: 42, height: 42)
                .background(Circle().fill(Theme.fg.a(0.14)))
            }
            .buttonStyle(PressScale())
        }
        .padding(.top, 8)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: t.id)
    }

    private func compactHeader(_ t: Track) -> some View {
        HStack(spacing: 12) {
            ArtworkView(track: t, corner: 8)
                .matchedGeometryEffect(id: "art", in: ns)
                .frame(width: 60, height: 60)
                .shadow(color: Color.black.a(0.4), radius: 8, y: 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(t.title).font(.dm(.headline)).lineLimit(1)
                Button { showArtist(t.artist) } label: {
                    Text(t.artist).font(.dm(.subheadline)).foregroundStyle(Theme.fg.a(0.65)).lineLimit(1)
                }
                .buttonStyle(PressScale())
            }
            Spacer()
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture { setPanel(.none) }
        .gesture(dismissDrag)
    }

    private var controls: some View {
        HStack {
            Button {
                Haptic.tap()
                player.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(player.shuffle ? Theme.accent : Theme.fg.a(0.6))
                    .frame(width: 44, height: 44)
            }
            Spacer()
            Button {
                Haptic.tap(.medium)
                player.previous()
            } label: {
                Image(systemName: "backward.fill").font(.system(size: 30)).frame(width: 64, height: 64)
            }
            Spacer()
            Button {
                Haptic.tap(.medium)
                player.toggle()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 32))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(Theme.fgInv)
                    .frame(width: 76, height: 76)
                    .background(Circle().fill(Theme.fg))
            }
            Spacer()
            Button {
                Haptic.tap(.medium)
                player.next()
            } label: {
                Image(systemName: "forward.fill").font(.system(size: 30)).frame(width: 64, height: 64)
            }
            Spacer()
            Button {
                Haptic.tap()
                player.cycleRepeat()
            } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(player.repeatMode == .off ? Theme.fg.a(0.6) : Theme.accent)
                    .frame(width: 44, height: 44)
            }
        }
        .buttonStyle(PressScale())
    }

    private var volumeRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill").font(.dm(.caption)).foregroundStyle(Theme.fg.a(0.6))
            VolumeSlider().frame(height: 30)
            Image(systemName: "speaker.wave.3.fill").font(.dm(.caption)).foregroundStyle(Theme.fg.a(0.6))
        }
    }

    private var bottomBar: some View {
        HStack {
            panelButton(.lyrics, "quote.bubble", dim: player.lyrics == nil)
            Spacer()
            DevicePill()
            Spacer()
            panelButton(.queue, "list.bullet", dim: false)
            Spacer()
            panelButton(.about, "info.circle", dim: false)
        }
        .padding(.horizontal, 18)
    }

    private func panelButton(_ p: Panel, _ icon: String, dim: Bool) -> some View {
        let on = panel == p
        return Button {
            Haptic.tap()
            setPanel(on ? .none : p)
        } label: {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(on ? Theme.fgInv : Theme.fg.a(dim ? 0.35 : 0.8))
                .frame(width: 44, height: 44)
                .background(Circle().fill(on ? Theme.fg : Color.clear))
        }
        .buttonStyle(PressScale())
    }

    private func setPanel(_ p: Panel) {
        withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { panel = p }
    }

    // MARK: Gestures

    private var dismissDrag: some Gesture {
        // Global space: the sheet moves under the finger, so local coordinates would feed back and shake.
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { v in dragY = max(0, v.translation.height) }
            .onEnded { v in finishDrag(v) }
    }

    private func finishDrag(_ v: DragGesture.Value) {
        if v.translation.height > 140 || v.predictedEndTranslation.height > 420 {
            close()
        } else {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) { dragY = 0 }
        }
    }

    private func artGesture(_ w: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { v in
                if axis == nil { axis = abs(v.translation.width) > abs(v.translation.height) ? .horizontal : .vertical }
                if axis == .horizontal { artDX = v.translation.width } else { dragY = max(0, v.translation.height) }
            }
            .onEnded { v in
                let a = axis
                axis = nil
                if a == .horizontal {
                    let p = v.predictedEndTranslation.width
                    if p < -w * 0.35 { swipeTrack(next: true, w) }
                    else if p > w * 0.35 { swipeTrack(next: false, w) }
                    else { withAnimation(.spring(response: 0.3, dampingFraction: 0.72)) { artDX = 0 } }
                } else {
                    finishDrag(v)
                }
            }
    }

    private func swipeTrack(next: Bool, _ w: CGFloat) {
        Haptic.tap(.medium)
        withAnimation(.easeIn(duration: 0.14)) { artDX = next ? -w : w }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            if next { player.next() } else { player.previous(force: true) }
            artDX = next ? w : -w
            withAnimation(.spring(response: 0.38, dampingFraction: 0.8)) { artDX = 0 }
        }
    }

    /// Closes the big player and opens the artist's page with all their songs.
    private func showArtist(_ name: String) {
        guard !name.isEmpty, lib.artists.contains(where: { $0.name == name }) else { return }
        Haptic.tap()
        player.openArtist = name
        close()
    }

    private func close() {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) { player.showFull = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { dragY = 0 }
    }
}

// MARK: - Pieces

/// Desktop-style background: four big blurred blobs in the cover's colours, drifting slowly.
struct BlobBackground: View {
    let track: Track?
    let playing: Bool
    @Environment(\.colorScheme) private var scheme
    @State private var colors: [Color] = ArtLoader.fallback

    var body: some View {
        let light = scheme == .light
        GeometryReader { outer in
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !playing)) { tl in
            let t: Double = tl.date.timeIntervalSinceReferenceDate
            let k: CGFloat = 8
            let w: CGFloat = max(outer.size.width / k, 1)
            let h: CGFloat = max(outer.size.height / k, 1)
            let m: CGFloat = max(w, h)
                ZStack {
                    blob(0, m * 0.7, x: w * 0.15 + wave(t, 11, sin: true) * w * 0.25, y: h * 0.15 + wave(t, 11, sin: false) * h * 0.12)
                    blob(1, m * 0.7, x: w * 0.9 + wave(t, 14, sin: false) * w * 0.25, y: h * 0.4 + wave(t, 14, sin: true) * h * 0.14)
                    blob(2, m * 0.7, x: w * 0.3 + wave(t, 16, sin: true) * w * 0.28, y: h * 0.9 + wave(t, 16, sin: false) * h * 0.12)
                    blob(3, m * 0.55, x: w * 0.8 + wave(t, 9, sin: false) * w * 0.2, y: h * 0.7 + wave(t, 9, sin: true) * h * 0.14)
                }
                .frame(width: w, height: h)
                .blur(radius: 60 / k)
                .drawingGroup()
                .scaleEffect(k * 1.25)
                .frame(width: outer.size.width, height: outer.size.height)
        }
        }
        .opacity(light ? 0.42 : 1)
        .background(light ? Color(hex: 0xf6f5fa) : Color(hex: 0x07080b))
        .clipped()
        .overlay(
            light
            ? LinearGradient(colors: [Color.white.a(0.28), Color.white.a(0.45)], startPoint: .top, endPoint: .bottom)
            : LinearGradient(colors: [Color.black.a(0.25), Color.black.a(0.5)], startPoint: .top, endPoint: .bottom)
        )
        .task(id: track?.id) {
            let p = await ArtLoader.palette(for: track)
            withAnimation(.easeInOut(duration: 1.6)) { colors = p }
        }
    }

    private func wave(_ t: Double, _ period: Double, sin useSin: Bool) -> CGFloat {
        let a: Double = t / period * Double.pi
        return CGFloat(useSin ? Foundation.sin(a) : Foundation.cos(a))
    }

    private func blob(_ i: Int, _ size: CGFloat, x: CGFloat, y: CGFloat) -> some View {
        Circle()
            .fill(colors[i % colors.count])
            .frame(width: size, height: size)
            .position(x: x, y: y)
            .opacity(0.95)
    }
}

struct Scrubber: View {
    @ObservedObject var clock: Clock
    @EnvironmentObject var player: Player
    @State private var dragging = false
    @State private var value: Double = 0

    var body: some View {
        let dur = max(clock.duration, 0.01)
        let shown = dragging ? value : min(clock.time, dur)
        VStack(spacing: 4) {
            GeometryReader { g in
                let w = max(g.size.width, 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.fg.a(0.2))
                    Capsule().fill(Theme.fg.a(dragging ? 1 : 0.8))
                        .frame(width: w * CGFloat(shown / dur))
                }
                .frame(height: dragging ? 12 : 6)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            if !dragging { dragging = true; Haptic.tap() }
                            let x: CGFloat = min(max(CGFloat(0), v.location.x / w), CGFloat(1))
                            value = Double(x) * dur
                        }
                        .onEnded { _ in
                            player.seek(value)
                            dragging = false
                            Haptic.tick()
                        }
                )
            }
            .frame(height: 28)
            HStack {
                Text(fmtTime(shown))
                Spacer()
                Text("-" + fmtTime(max(0, dur - shown)))
            }
            .font(.dm(.caption).monospacedDigit())
            .foregroundStyle(Theme.fg.a(dragging ? 0.9 : 0.55))
        }
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: dragging)
    }
}

struct LyricsPanel: View {
    @ObservedObject var clock: Clock
    @EnvironmentObject var player: Player

    var body: some View {
        if let lines = player.lyrics, !lines.isEmpty {
            let synced = lines.first?.time != nil
            // Only this Int changes 4×/s; the list below redraws only when the line changes.
            let cur = synced ? Lyrics.current(lines, at: clock.time) : -1
            LyricsList(lines: lines, synced: synced, cur: cur) { t in
                Haptic.tap()
                player.seek(t)
                if !player.isPlaying { player.play() }
            }
            .equatable()
        } else {
            VStack(spacing: 10) {
                Spacer()
                Image(systemName: "quote.bubble").font(.system(size: 36)).foregroundStyle(Theme.fg.a(0.45))
                Text("No lyrics").font(.dm(.headline))
                Text("Not found online (LRCLIB) or next to the song.\nYou can also add a .lrc file with the same name.")
                    .font(.dm(.footnote))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.fg.a(0.55))
                Spacer()
            }
            .frame(maxWidth: .infinity)
        }
    }
}

private struct LyricsList: View, Equatable {
    let lines: [LyricLine]
    let synced: Bool
    let cur: Int
    let seek: (Double) -> Void

    static func == (a: LyricsList, b: LyricsList) -> Bool {
        a.cur == b.cur && a.synced == b.synced && a.lines == b.lines
    }

    /// Current line sits in the upper third, like Apple Music / desktop.
    private let anchor = UnitPoint(x: 0.5, y: 0.3)

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: synced ? 22 : 8) {
                    ForEach(lines) { l in
                        LyricRow(text: l.text, synced: synced,
                                 state: !synced ? .plain : (l.id == cur ? .current : (l.id < cur ? .past : .future)))
                            .id(l.id)
                            .contentShape(Rectangle())
                            .onTapGesture { if let t = l.time { seek(t) } }
                    }
                }
                .padding(.top, 18)
                .padding(.bottom, 320)
            }
            .mask(
                LinearGradient(stops: [
                    .init(color: .clear, location: 0), .init(color: .black, location: 0.06),
                    .init(color: .black, location: 0.85), .init(color: .clear, location: 1)
                ], startPoint: .top, endPoint: .bottom)
            )
            .onChange(of: cur) { _, c in
                guard c >= 0 else { return }
                withAnimation(.spring(response: 0.55, dampingFraction: 0.9)) { proxy.scrollTo(c, anchor: anchor) }
            }
            .onAppear {
                if cur >= 0 { proxy.scrollTo(cur, anchor: anchor) }
            }
        }
    }
}

private struct LyricRow: View, Equatable {
    enum Phase { case plain, past, current, future }
    let text: String
    let synced: Bool
    let state: Phase

    var body: some View {
        Text(text.isEmpty ? "♪" : text)
            .font(synced ? .dm(26, .bold) : .dm(19, .medium))
            .foregroundStyle(Theme.fg.a(opacity))
            .frame(maxWidth: .infinity, alignment: .leading)
            .scaleEffect(state == .current ? 1.0 : 0.96, anchor: .leading)
            .animation(.easeOut(duration: 0.35), value: state)
    }

    private var opacity: Double {
        switch state {
        case .plain: return 0.9
        case .current: return 1
        case .past: return 0.45
        case .future: return 0.3
        }
    }
}

struct QueuePanel: View {
    @EnvironmentObject var player: Player
    @State private var editing = false

    var body: some View {
        let up = player.upNext
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Up Next").font(.dm(.headline))
                Text(player.shuffle ? "Shuffle · \(up.count)" : "\(up.count) songs")
                    .font(.dm(.subheadline))
                    .foregroundStyle(Theme.fg.a(0.5))
                Spacer()
                if !up.isEmpty {
                    Button(editing ? "Done" : "Edit") { withAnimation { editing.toggle() } }
                        .font(.dm(.subheadline).weight(.semibold))
                    Button("Clear") {
                        Haptic.tap()
                        withAnimation { player.clearUpNext() }
                    }
                    .font(.dm(.subheadline).weight(.semibold))
                    .padding(.leading, 8)
                }
            }
            .foregroundStyle(Theme.fg)
            .padding(.vertical, 8)
            if up.isEmpty {
                Spacer()
                Text("Nothing up next").foregroundStyle(Theme.fg.a(0.5))
                Spacer()
            } else {
                List {
                    ForEach(Array(up.enumerated()), id: \.element.id) { i, item in
                        HStack(spacing: 12) {
                            ArtworkView(track: item.track, corner: 6).frame(width: 42, height: 42)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.track.title).font(.dm(.subheadline).weight(.semibold)).lineLimit(1)
                                Text(item.track.artist).font(.dm(.caption)).foregroundStyle(Theme.fg.a(0.55)).lineLimit(1)
                            }
                            Spacer()
                            Text(fmtTime(item.track.duration)).font(.dm(.caption).monospacedDigit()).foregroundStyle(Theme.fg.a(0.45))
                        }
                        .foregroundStyle(Theme.fg)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.fg.a(0.06)))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            Haptic.tap()
                            player.jump(to: player.index + 1 + i)
                        }
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                player.removeUpNext(at: IndexSet(integer: i))
                            } label: { Label("Remove", systemImage: "trash") }
                        }
                        .contextMenu {
                            Button {
                                player.moveUpNext(from: IndexSet(integer: i), to: 0)
                            } label: { Label("Play Next", systemImage: "text.insert") }
                            Button(role: .destructive) {
                                player.removeUpNext(at: IndexSet(integer: i))
                            } label: { Label("Remove", systemImage: "trash") }
                        }
                    }
                    .onMove { player.moveUpNext(from: $0, to: $1) }
                    .onDelete { player.removeUpNext(at: $0) }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: up.map(\.id))
                .environment(\.editMode, .constant(editing ? .active : .inactive))
            }
        }
    }
}

struct AboutPanel: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var player: Player
    let track: Track

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                row("Title", track.title)
                row("Artist", track.artist)
                row("Album", track.album)
                row("Album artist", track.albumArtist)
                row("Genre", track.genre)
                row("Year", track.year)
                row("Track", track.trackNo.map { "\($0)" })
                row("Duration", fmtTime(track.duration))
                row("Format", track.ext + (bitrate.map { " · \($0) kbps" } ?? ""))
                row("Size", ByteCountFormatter.string(fromByteCount: track.size, countStyle: .file))
                row("Plays", "\(lib.plays[track.id, default: 0])")
                row("Lyrics", lyricsText)
                row("Added", Date(timeIntervalSince1970: track.added).formatted(date: .abbreviated, time: .omitted))
            }
            .background(Theme.fg.a(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text(track.id)
                .font(.dm(.caption2).monospaced())
                .foregroundStyle(Theme.fg.a(0.4))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 10)
                .textSelection(.enabled)
        }
        .padding(.top, 4)
    }

    private var bitrate: Int? {
        guard track.duration > 1 else { return nil }
        return Int(Double(track.size) * 8 / track.duration / 1000)
    }

    private var lyricsText: String {
        guard let l = player.lyrics, !l.isEmpty else { return "None" }
        return l.first?.time != nil ? "Synced (\(l.count) lines)" : "Plain text"
    }

    @ViewBuilder
    private func row(_ key: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            HStack(alignment: .top) {
                Text(key)
                    .foregroundStyle(Theme.fg.a(0.5))
                    .frame(width: 104, alignment: .leading)
                Text(value)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .font(.dm(.subheadline))
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            Rectangle().fill(Theme.fg.a(0.06)).frame(height: 1).padding(.leading, 14)
        }
    }
}
