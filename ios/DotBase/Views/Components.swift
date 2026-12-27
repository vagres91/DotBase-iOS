import SwiftUI
import MediaPlayer
import AVKit

struct ArtworkView: View {
    let track: Track?
    var seed: String? = nil
    var corner: CGFloat = 8
    @State private var img: UIImage?

    var body: some View {
        Color.clear
            .overlay {
                if let img {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    placeholder
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .task(id: track?.id ?? seed) {
                if let c = ArtLoader.cached(track) { img = c; return }
                if track == nil, let seed, let c = GenCover.cached(seed) { img = c; return }
                // No song (an album or artist whose songs have no cover): a random cover from its name.
                let new: UIImage?
                if track == nil {
                    if let seed { new = await GenCover.image(seed) } else { new = nil }
                } else {
                    new = await ArtLoader.load(track)
                }
                if img == nil { withAnimation(.easeOut(duration: 0.2)) { img = new } } else { img = new }
            }
    }

    private var placeholder: some View {
        let s = seed ?? track?.album ?? "DotBase"
        let c = Theme.worlds[Theme.stableHash(s) % Theme.worlds.count]
        return GeometryReader { g in
            ZStack {
                LinearGradient(colors: [c.a(0.95), c.a(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note")
                    .font(.system(size: max(10, g.size.width * 0.34), weight: .semibold))
                    .foregroundStyle(Color.white.a(0.85))
            }
        }
    }
}

struct NowBars: View {
    let active: Bool
    @State private var on = false
    private let heights: [CGFloat] = [14, 8, 11]
    private let speeds: [Double] = [0.45, 0.35, 0.55]

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<3, id: \.self) { i in
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: 3, height: on && active ? heights[i] : 4)
                    .animation(active ? .easeInOut(duration: speeds[i]).repeatForever(autoreverses: true) : .default,
                               value: on && active)
            }
        }
        .frame(width: 16, height: 14, alignment: .bottom)
        .onAppear { on = true }
    }
}

/// One row of the desktop track table: # · cover · title/artist · ★ · time · •••
struct TrackRow: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var lib: Library
    let track: Track
    var number: Int? = nil
    var showArt = true

    var body: some View {
        let isCur = player.current?.id == track.id
        HStack(spacing: 12) {
            ZStack {
                if isCur {
                    NowBars(active: player.isPlaying)
                } else if let number {
                    Text("\(number)")
                        .font(.dm(13).monospacedDigit())
                        .foregroundStyle(Theme.dim)
                }
            }
            .frame(width: 20)
            if showArt {
                ArtworkView(track: track, corner: 7).frame(width: 40, height: 40)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.dm(15, .semibold))
                    .foregroundStyle(isCur ? Theme.accent : Theme.text)
                    .lineLimit(1)
                Text(track.artist)
                    .font(.dm(13))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if lib.isFavorite(track.id) {
                StarAz()
                    .fill(Theme.accent)
                    .frame(width: 15, height: 15)
                    .transition(.scale.combined(with: .opacity))
            }
            Text(fmtTime(track.duration))
                .font(.dm(12.5).monospacedDigit())
                .foregroundStyle(Theme.muted)
            Color.clear.frame(width: 24, height: 1)   // room for the ••• button
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

/// Swipe right: Play Next / Queue. Swipe left: Delete (or Remove from playlist) / Add to playlist.
/// Long press: the same as a menu.
struct TrackActions: ViewModifier {
    private var player: Player { .shared }
    @EnvironmentObject var lib: Library
    let track: Track
    var onRemove: (() -> Void)?
    @State private var picker = false
    @State private var confirmDelete = false
    @State private var showMenu = false

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                Button { favorite() } label: {
                    Label { Text(lib.isFavorite(track.id) ? "Unfavorite" : "Favorite") } icon: { Image.starAz }
                }
                .tint(.yellow)
                Button { playNext() } label: { Label("Play Next", systemImage: "text.insert") }
                    .tint(Theme.accent)
                Button { queue() } label: { Label("Queue", systemImage: "text.append") }
                    .tint(.indigo)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if let onRemove {
                    Button { onRemove() } label: { Label("Remove", systemImage: "minus.circle") }
                        .tint(.red)
                } else {
                    Button { confirmDelete = true } label: { Label("Delete", systemImage: "trash") }
                        .tint(.red)
                }
                Button { picker = true } label: { Label("Playlist", systemImage: "text.badge.plus") }
                    .tint(.gray)
            }
            .overlay(alignment: .trailing) {
                Button { Haptic.tick(); showMenu = true } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.dim)
                        .frame(width: 30, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
            }
            .contextMenu { menuItems }
            .confirmationDialog(track.title, isPresented: $showMenu, titleVisibility: .visible) { menuItems }
            .sheet(isPresented: $picker) {
                PlaylistPicker(ids: [track.id]).environmentObject(lib)
            }
            .confirmationDialog("Delete “\(track.title)” from this iPhone?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { lib.delete(track) }
            }
    }

    @ViewBuilder
    private var menuItems: some View {
        Button { favorite() } label: {
            Label { Text(lib.isFavorite(track.id) ? "Remove from Favorites" : "Add to Favorites") } icon: { Image.starAz }
        }
        Button { playNext() } label: { Label("Play Next", systemImage: "text.insert") }
        Button { queue() } label: { Label("Add to Queue", systemImage: "text.append") }
        Button { picker = true } label: { Label("Add to Playlist…", systemImage: "text.badge.plus") }
        Divider()
        if let onRemove {
            Button(role: .destructive) { onRemove() } label: { Label("Remove from Playlist", systemImage: "minus.circle") }
        }
        Button(role: .destructive) { confirmDelete = true } label: { Label("Delete from iPhone", systemImage: "trash") }
    }

    private func favorite() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { lib.toggleFavorite(track.id) }
        Haptic.success()
        lib.toast = lib.isFavorite(track.id) ? "Added to Favorites" : "Removed from Favorites"
    }

    private func playNext() {
        player.playNext([track])
        Haptic.success()
        lib.toast = "Playing next"
    }

    private func queue() {
        player.addToQueue([track])
        Haptic.success()
        lib.toast = "Added to queue"
    }
}

extension View {
    func trackActions(_ t: Track, onRemove: (() -> Void)? = nil) -> some View {
        modifier(TrackActions(track: t, onRemove: onRemove))
    }
}

struct PlayShuffleButtons: View {
    private var player: Player { .shared }
    let tracks: [Track]
    var sort: SortMenu? = nil

    var body: some View {
        HStack(spacing: 10) {
            Button {
                Haptic.tap(.medium)
                player.play(tracks, start: 0, shuffled: false)
            } label: {
                Label("Play all", systemImage: "play.fill")
                    .font(.dm(14, .bold))
                    .labelStyle(TightLabel())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 36)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            Button {
                Haptic.tap(.medium)
                player.shuffleAll(tracks)
            } label: {
                Label("Shuffle", systemImage: "shuffle")
                    .font(.dm(14, .bold))
                    .labelStyle(TightLabel())
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.line2, lineWidth: 1))
            }
            Spacer(minLength: 0)
            if let sort, tracks.count > 1 { sort.layoutPriority(1) }
        }
        .buttonStyle(PressScale(scale: 0.95))
        .disabled(tracks.isEmpty)
        .opacity(tracks.isEmpty ? 0.4 : 1)
    }
}

/// "•••" on an album, artist or playlist page: put all of its songs next or at the end of the queue.
struct QueueAllMenu: View {
    let tracks: [Track]
    var body: some View {
        Menu {
            QueueAllButtons(tracks: tracks)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Theme.text)
                .frame(width: 38, height: 38)
                .background(Theme.panel, in: Circle())
                .overlay(Circle().stroke(Theme.line2, lineWidth: 1))
        }
    }
}

/// Play Next / Add to Queue for a group of songs (album, artist, playlist).
struct QueueAllButtons: View {
    let tracks: [Track]
    var body: some View {
        Button {
            Player.shared.playNext(tracks)
            Haptic.success()
            Library.shared.toast = tracks.count == 1 ? "Playing next" : "\(tracks.count) songs playing next"
        } label: { Label("Play Next", systemImage: "text.insert") }
        Button {
            Player.shared.addToQueue(tracks)
            Haptic.success()
            Library.shared.toast = tracks.count == 1 ? "Added to queue" : "\(tracks.count) songs added to queue"
        } label: { Label("Add to Queue", systemImage: "text.append") }
    }
}

struct PlaylistPicker: View {
    @EnvironmentObject var lib: Library
    @Environment(\.dismiss) private var dismiss
    let ids: [String]
    @State private var newName = ""
    @State private var asking = false

    var body: some View {
        NavigationStack {
            List {
                Button { asking = true } label: { Label("New Playlist", systemImage: "plus") }
                ForEach(lib.playlists) { p in
                    Button {
                        lib.add(ids, to: p.id)
                        Haptic.success()
                        lib.toast = "Added to \(p.name)"
                        dismiss()
                    } label: {
                        HStack {
                            Text(p.name).foregroundStyle(Theme.text)
                            Spacer()
                            Text("\(p.trackIDs.count)").foregroundStyle(Theme.muted)
                        }
                    }
                }
            }
            .navigationTitle("Add to Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .alert("New Playlist", isPresented: $asking) {
                TextField("Name", text: $newName)
                Button("Create") {
                    let n = newName.trimmingCharacters(in: .whitespaces)
                    guard !n.isEmpty else { return }
                    let p = lib.createPlaylist(n)
                    lib.add(ids, to: p.id)
                    newName = ""
                    Haptic.success()
                    lib.toast = "Added to \(n)"
                    dismiss()
                }
                Button("Cancel", role: .cancel) { newName = "" }
            }
        }
        .presentationDetents([.medium, .large])
        .themed()
    }
}

struct VolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let v = MPVolumeView(frame: .zero)
        v.tintColor = UIColor { $0.userInterfaceStyle == .light ? UIColor(hex: 0x14161e) : .white }
        v.showsRouteButton = false
        setThumb(v, light: v.traitCollection.userInterfaceStyle == .light)
        return v
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {
        setThumb(uiView, light: context.environment.colorScheme == .light)
    }

    /// Small 14 pt knob instead of the big system one.
    private func setThumb(_ v: MPVolumeView, light: Bool) {
        let d: CGFloat = 14, pad: CGFloat = 3
        let size = CGSize(width: d + pad * 2, height: d + pad * 2)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            let rect = CGRect(x: pad, y: pad, width: d, height: d)
            ctx.cgContext.setShadow(offset: CGSize(width: 0, height: 1), blur: 3, color: UIColor.black.withAlphaComponent(0.3).cgColor)
            (light ? UIColor(hex: 0x14161e) : UIColor.white).setFill()
            ctx.cgContext.fillEllipse(in: rect)
        }
        v.setVolumeThumbImage(img, for: .normal)
        v.setVolumeThumbImage(img, for: .highlighted)
    }
}

struct RoutePicker: UIViewRepresentable {
    var invisible = false

    final class Coordinator: NSObject, AVRoutePickerViewDelegate {
        func routePickerViewWillBeginPresentingRoutes(_ routePickerView: AVRoutePickerView) {
            MainActor.assumeIsolated { Player.shared.routePickerWillOpen() }
        }
        func routePickerViewDidEndPresentingRoutes(_ routePickerView: AVRoutePickerView) {
            MainActor.assumeIsolated { Player.shared.routePickerDidClose() }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.delegate = context.coordinator
        v.tintColor = invisible ? .clear : UIColor.white.withAlphaComponent(0.75)
        v.activeTintColor = invisible ? .clear : UIColor(red: 1, green: 0.357, blue: 0.216, alpha: 1)
        v.prioritizesVideoDevices = false
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

struct ToastView: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.dm(.subheadline).weight(.semibold))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Theme.fg.a(0.08)))
            .shadow(color: Color.black.a(0.3), radius: 12, y: 6)
    }
}

/// Playlist picture: the user's photo, else a 2×2 mosaic of its album covers, else a gradient.
struct PlaylistCover: View {
    @EnvironmentObject var lib: Library
    let playlist: Playlist
    var corner: CGFloat = 12
    @State private var photo: UIImage?

    var body: some View {
        let tracks = playlist.trackIDs.compactMap { lib.track($0) }
        var seen = Set<String>()
        let arts = tracks.filter { $0.hasArt && seen.insert($0.album).inserted }.prefix(4).map { $0 }
        return Color.clear
            .overlay {
                if let photo {
                    Image(uiImage: photo).resizable().scaledToFill()
                } else if arts.count >= 4 {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) { ArtworkView(track: arts[0], corner: 0); ArtworkView(track: arts[1], corner: 0) }
                        HStack(spacing: 0) { ArtworkView(track: arts[2], corner: 0); ArtworkView(track: arts[3], corner: 0) }
                    }
                } else if let first = arts.first {
                    ArtworkView(track: first, corner: 0)
                } else {
                    ArtworkView(track: nil, seed: playlist.name, corner: 0)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .task(id: playlist.coverRev ?? -1) {
                guard lib.hasCover(playlist) else { photo = nil; return }
                let img = await ArtLoader.loadFile(lib.coverURL(playlist), key: "pl-\(playlist.id)-\(playlist.coverRev ?? 0)")
                withAnimation(.easeInOut(duration: 0.3)) { photo = img }
            }
    }
}

/// The desktop "starAz" favourite star (8 points).
struct StarAz: Shape {
    private static let pts: [CGPoint] = [
        (12.00, 1.80), (13.76, 7.75), (19.21, 4.79), (16.25, 10.24), (22.20, 12.00), (16.25, 13.76),
        (19.21, 19.21), (13.76, 16.25), (12.00, 22.20), (10.24, 16.25), (4.79, 19.21), (7.75, 13.76),
        (1.80, 12.00), (7.75, 10.24), (4.79, 4.79), (10.24, 7.75)
    ].map { CGPoint(x: $0.0, y: $0.1) }

    func path(in rect: CGRect) -> Path {
        let k = min(rect.width, rect.height) / 24
        let ox = rect.midX - 12 * k, oy = rect.midY - 12 * k
        var p = Path()
        for (i, pt) in StarAz.pts.enumerated() {
            let q = CGPoint(x: ox + pt.x * k, y: oy + pt.y * k)
            if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
        }
        p.closeSubpath()
        return p
    }
}

/// Desktop page tint: four soft blobs in the playing song's colours behind the top of every page.
/// Drawn at 1/8 size and scaled up (a full-size 60 pt blur every frame was the main scroll stutter),
/// and only moves while music plays and the page is on screen.
struct PageTint: View {
    @EnvironmentObject var player: Player
    @Environment(\.colorScheme) private var scheme
    @State private var colors: [Color] = ArtLoader.fallback
    @State private var visible = false

    var body: some View {
        let moving = visible && player.isPlaying && !player.showFull
        GeometryReader { g in
            ZStack(alignment: .top) {
                Theme.bg
                if player.current != nil {
                    TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !moving)) { tl in
                        blobs(width: g.size.width, t: tl.date.timeIntervalSinceReferenceDate)
                    }
                    .transition(.opacity)
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .task(id: player.current?.id) {
            let p = await ArtLoader.palette(for: player.current)
            withAnimation(.easeInOut(duration: 1.0)) { colors = p }
        }
    }

    private func blobs(width w: CGFloat, t: Double) -> some View {
        let k: CGFloat = 8
        let sw: CGFloat = max(w / k, 1)
        let sh: CGFloat = 520 / k
        return ZStack(alignment: .topLeading) {
            tblob(0, t, 300, 220, x: -60, y: -110, dx: 40, dy: 25, period: 14)
            tblob(1, t, 260, 240, x: w * 0.55, y: 20, dx: -40, dy: 30, period: 17)
            tblob(2, t, 300, 200, x: w * 0.1, y: 230, dx: 30, dy: -35, period: 12)
            tblob(3, t, 200, 170, x: w * 0.6, y: -80, dx: -35, dy: 25, period: 19)
        }
        .frame(width: sw, height: sh, alignment: .topLeading)
        .blur(radius: 60 / k)
        .drawingGroup()
        .scaleEffect(k, anchor: .topLeading)
        .frame(width: w, height: 520, alignment: .topLeading)
        .mask(LinearGradient(colors: [.black, .black, .clear], startPoint: .top, endPoint: .bottom))
        .opacity(scheme == .light ? 0.45 : 0.62)
    }

    /// Sizes and positions are given at full size and drawn at 1/8.
    private func tblob(_ i: Int, _ t: Double, _ w: CGFloat, _ h: CGFloat,
                       x: CGFloat, y: CGFloat, dx: CGFloat, dy: CGFloat, period: Double) -> some View {
        let a: Double = t / period * Double.pi
        let px: CGFloat = x + CGFloat(Foundation.sin(a)) * dx
        let py: CGFloat = y + CGFloat(Foundation.cos(a)) * dy
        let k: CGFloat = 8
        return Ellipse()
            .fill(colors[i % colors.count].mix(scheme == .light ? Color.white : Color.black, scheme == .light ? 0.2 : 0.35))
            .frame(width: w / k, height: h / k)
            .offset(x: px / k, y: py / k)
    }
}

/// Big header like the desktop pages: cover · LABEL · Title · info · Play all / Shuffle.
struct HeroHeader<Art: View>: View {
    let label: String
    let title: String
    let subtitle: String
    let tracks: [Track]
    var sort: SortMenu? = nil
    @ViewBuilder var art: () -> Art

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                art()
                    .frame(width: 112, height: 112)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: Color.black.a(0.7), radius: 24, y: 14)
                VStack(alignment: .leading, spacing: 4) {
                    Text(label)
                        .font(.dm(11, .bold))
                        .tracking(1.4)
                        .foregroundStyle(Theme.accent)
                    Text(title)
                        .font(.dm(27, .heavy))
                        .tracking(-0.8)
                        .foregroundStyle(Theme.text)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                    Text(subtitle)
                        .font(.dm(13))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if !tracks.isEmpty { QueueAllMenu(tracks: tracks) }
            }
            PlayShuffleButtons(tracks: tracks, sort: sort)
        }
        .padding(.top, 8)
        .padding(.bottom, 6)
    }
}

/// Table header: #  TITLE ............ TIME
struct TableHead: View {
    var body: some View {
        HStack(spacing: 12) {
            Text("#").frame(width: 20)
            Text("TITLE")
            Spacer()
            Text("TIME").padding(.trailing, 36)
        }
        .font(.dm(11, .bold))
        .tracking(1)
        .foregroundStyle(Theme.dim)
        .padding(.bottom, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

extension Color {
    /// Like CSS color-mix: amount of `other` mixed in.
    func mix(_ other: Color, _ amount: Double) -> Color {
        let a = UIColor(self), b = UIColor(other)
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let t = CGFloat(amount)
        return Color(.sRGB, red: Double(r1 + (r2 - r1) * t), green: Double(g1 + (g2 - g1) * t),
                     blue: Double(b1 + (b2 - b1) * t), opacity: 1)
    }
}

/// Icon + text close together, like the desktop buttons.
struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            configuration.icon.font(.system(size: 12, weight: .bold))
            configuration.title
        }
    }
}
