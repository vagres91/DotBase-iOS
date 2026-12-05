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
            .task(id: track?.id) {
                if let c = ArtLoader.cached(track) { img = c; return }
                let new = await ArtLoader.load(track)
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

struct TrackRow: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var lib: Library
    let track: Track
    var number: Int? = nil
    var showArt = true

    var body: some View {
        let isCur = player.current?.id == track.id
        HStack(spacing: 12) {
            if let number {
                Text("\(number)")
                    .font(.dm(.subheadline).monospacedDigit())
                    .foregroundStyle(Theme.muted)
                    .frame(width: 26)
            }
            if showArt {
                ArtworkView(track: track, corner: 6).frame(width: 48, height: 48)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                    .font(.dm(.body).weight(isCur ? .semibold : .regular))
                    .foregroundStyle(isCur ? Theme.accent : Theme.text)
                    .lineLimit(1)
                Text(track.album == Library.unknownAlbum ? track.artist : "\(track.artist) · \(track.album)")
                    .font(.dm(.subheadline))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if lib.isFavorite(track.id) {
                Image(systemName: "star.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.accent)
                    .transition(.scale.combined(with: .opacity))
            }
            if isCur {
                NowBars(active: player.isPlaying)
            } else {
                Text(fmtTime(track.duration))
                    .font(.dm(.caption).monospacedDigit())
                    .foregroundStyle(Theme.muted)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

/// Swipe right: Play Next / Queue. Swipe left: Delete (or Remove from playlist) / Add to playlist.
/// Long press: the same as a menu.
struct TrackActions: ViewModifier {
    @EnvironmentObject var player: Player
    @EnvironmentObject var lib: Library
    let track: Track
    var onRemove: (() -> Void)?
    @State private var picker = false
    @State private var confirmDelete = false

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                Button { favorite() } label: {
                    Label(lib.isFavorite(track.id) ? "Unfavorite" : "Favorite",
                          systemImage: lib.isFavorite(track.id) ? "star.slash.fill" : "star.fill")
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
            .contextMenu {
                Button { favorite() } label: {
                    Label(lib.isFavorite(track.id) ? "Remove from Favorites" : "Add to Favorites",
                          systemImage: lib.isFavorite(track.id) ? "star.slash" : "star")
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
            .sheet(isPresented: $picker) {
                PlaylistPicker(ids: [track.id]).environmentObject(lib)
            }
            .confirmationDialog("Delete “\(track.title)” from this iPhone?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { lib.delete(track) }
            }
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
    @EnvironmentObject var player: Player
    let tracks: [Track]

    var body: some View {
        HStack(spacing: 12) {
            big("Play", "play.fill") { player.play(tracks, start: 0, shuffled: false) }
            big("Shuffle", "shuffle") { player.shuffleAll(tracks) }
        }
        .disabled(tracks.isEmpty)
        .opacity(tracks.isEmpty ? 0.4 : 1)
    }

    private func big(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button {
            Haptic.tap(.medium)
            action()
        } label: {
            Label(title, systemImage: icon)
                .font(.dm(.headline))
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .foregroundStyle(Theme.accent)
        }
        .buttonStyle(PressScale(scale: 0.96))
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
        .preferredColorScheme(.dark)
    }
}

struct VolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let v = MPVolumeView(frame: .zero)
        v.tintColor = .white
        v.showsRouteButton = false
        return v
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = UIColor.white.withAlphaComponent(0.75)
        v.activeTintColor = UIColor(red: 1, green: 0.357, blue: 0.216, alpha: 1)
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
            .overlay(Capsule().stroke(Color.white.a(0.08)))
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
