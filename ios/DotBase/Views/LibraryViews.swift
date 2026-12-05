import SwiftUI
import PhotosUI

enum SongSort: String, CaseIterable, Identifiable {
    case title = "Title", artist = "Artist", added = "Recently Added", plays = "Most Played"
    var id: String { rawValue }
}

// MARK: Songs

struct SongsView: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var player: Player
    @State private var query = ""
    @State private var importing = false
    @AppStorage("songSort") private var sortRaw = SongSort.title.rawValue

    private var sort: SongSort { SongSort(rawValue: sortRaw) ?? .title }

    private var filtered: [Track] {
        var list = lib.tracks
        if !query.isEmpty {
            list = list.filter {
                $0.title.localizedCaseInsensitiveContains(query) ||
                $0.artist.localizedCaseInsensitiveContains(query) ||
                $0.album.localizedCaseInsensitiveContains(query)
            }
        }
        switch sort {
        case .title: return list
        case .artist: return list.sorted { $0.artist == $1.artist ? $0.title < $1.title : $0.artist.localizedStandardCompare($1.artist) == .orderedAscending }
        case .added: return list.sorted { $0.added > $1.added }
        case .plays: return list.sorted { lib.plays[$0.id, default: 0] > lib.plays[$1.id, default: 0] }
        }
    }

    var body: some View {
        let list = filtered
        Group {
            if lib.tracks.isEmpty {
                EmptyLibrary(importing: $importing)
            } else {
                List {
                    PlayShuffleButtons(tracks: list)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, t in
                        Button {
                            player.play(list, start: i)
                        } label: {
                            TrackRow(track: t)
                        }
                        .buttonStyle(RowPress())
                        .trackActions(t)
                    }
                    Text("\(list.count) songs")
                        .font(.dm(.footnote))
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity)
                        .listRowSeparator(.hidden)
                }
                .listStyle(.plain)
                .searchable(text: $query, prompt: "Songs, artists, albums")
                .refreshable { await lib.refresh() }
            }
        }
        .navigationTitle("Songs")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { importing = true } label: { Label("Import Songs or Folder", systemImage: "square.and.arrow.down") }
                    Button { Task { await lib.refresh() } } label: { Label("Rescan Library", systemImage: "arrow.clockwise") }
                    Picker("Sort", selection: $sortRaw) {
                        ForEach(SongSort.allCases) { Text($0.rawValue).tag($0.rawValue) }
                    }
                } label: {
                    if lib.scanning { ProgressView() } else { Image(systemName: "plus.circle.fill").font(.dm(.title3)) }
                }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio, .folder], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { Task { await lib.importFiles(urls) } }
        }
    }
}

struct EmptyLibrary: View {
    @Binding var importing: Bool
    var body: some View {
        ContentUnavailableView {
            Label("No music yet", systemImage: "music.note.house")
        } description: {
            Text("Import songs or a whole folder from Files.\nYou can also copy music into Files › On My iPhone › DotBase.")
        } actions: {
            Button { importing = true } label: {
                Text("Import Music").bold().padding(.horizontal, 10)
            }
            .buttonStyle(.borderedProminent)
        }
    }
}

// MARK: Albums

struct AlbumCell: View {
    let album: Album
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ArtworkView(track: album.artTrack, seed: album.title, corner: 10)
                .aspectRatio(1, contentMode: .fit)
                .shadow(color: Color.black.a(0.3), radius: 8, y: 4)
            Text(album.title).font(.dm(.subheadline).weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
            Text(album.artist).font(.dm(.caption)).foregroundStyle(Theme.muted).lineLimit(1)
        }
    }
}

struct AlbumsView: View {
    @EnvironmentObject var lib: Library
    @State private var query = ""
    private let cols = [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)]

    var body: some View {
        let albums = lib.albums.filter {
            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.artist.localizedCaseInsensitiveContains(query)
        }
        ScrollView {
            LazyVGrid(columns: cols, spacing: 20) {
                ForEach(albums) { a in
                    NavigationLink { AlbumDetailView(album: a) } label: { AlbumCell(album: a) }
                        .buttonStyle(PressScale(scale: 0.96))
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
        .navigationTitle("Albums")
        .searchable(text: $query)
        .overlay {
            if lib.tracks.isEmpty { ContentUnavailableView("No albums", systemImage: "square.stack") }
        }
    }
}

struct AlbumDetailView: View {
    @EnvironmentObject var player: Player
    let album: Album

    var body: some View {
        List {
            VStack(spacing: 10) {
                ArtworkView(track: album.artTrack, seed: album.title, corner: 14)
                    .frame(width: 250, height: 250)
                    .shadow(color: Color.black.a(0.45), radius: 20, y: 10)
                    .padding(.top, 6)
                Text(album.title).font(.dm(.title3).bold()).multilineTextAlignment(.center)
                Text(album.artist).font(.dm(.headline)).foregroundStyle(Theme.accent)
                Text(meta).font(.dm(.caption)).foregroundStyle(Theme.muted)
                PlayShuffleButtons(tracks: album.tracks).padding(.top, 6)
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            ForEach(Array(album.tracks.enumerated()), id: \.element.id) { i, t in
                Button { player.play(album.tracks, start: i) } label: {
                    TrackRow(track: t, number: t.trackNo ?? i + 1, showArt: false)
                }
                .buttonStyle(RowPress())
                .trackActions(t)
            }
        }
        .listStyle(.plain)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var meta: String {
        let total: Double = album.tracks.reduce(0.0) { $0 + $1.duration }
        let mins = Int(total / 60.0)
        return [album.year, "\(album.tracks.count) songs", "\(mins) min"].compactMap { $0 }.joined(separator: " · ")
    }
}

// MARK: Artists

struct ArtistsView: View {
    @EnvironmentObject var lib: Library
    @State private var query = ""

    var body: some View {
        let artists = lib.artists.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        List(artists) { a in
            NavigationLink { ArtistDetailView(artist: a) } label: {
                HStack(spacing: 12) {
                    ArtworkView(track: a.artTrack, seed: a.name, corner: 26).frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.name).font(.dm(.body).weight(.medium))
                        Text("\(a.tracks.count) songs").font(.dm(.caption)).foregroundStyle(Theme.muted)
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Artists")
        .searchable(text: $query)
        .overlay {
            if lib.tracks.isEmpty { ContentUnavailableView("No artists", systemImage: "music.mic") }
        }
    }
}

struct ArtistDetailView: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var player: Player
    let artist: Artist

    var body: some View {
        let albums = lib.albums.filter { $0.artist == artist.name || $0.tracks.contains { $0.artist == artist.name } }
        List {
            PlayShuffleButtons(tracks: artist.tracks)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            if !albums.isEmpty {
                Section("Albums") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(albums) { a in
                                NavigationLink { AlbumDetailView(album: a) } label: { AlbumCell(album: a).frame(width: 150) }
                                    .buttonStyle(PressScale(scale: 0.96))
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowSeparator(.hidden)
                }
            }
            Section("Songs") {
                ForEach(Array(artist.tracks.enumerated()), id: \.element.id) { i, t in
                    Button { player.play(artist.tracks, start: i) } label: { TrackRow(track: t) }
                        .buttonStyle(RowPress())
                        .trackActions(t)
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(artist.name)
    }
}

// MARK: Playlists

enum SmartKind: String { case mostPlayed = "Most Played", recent = "Recently Added", never = "Never Played" }

struct PlaylistsView: View {
    @EnvironmentObject var lib: Library
    @State private var asking = false
    @State private var name = ""
    @State private var renameID: UUID?
    @State private var renameText = ""
    private let cols = [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)]

    var body: some View {
        ScrollView {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    smart(.mostPlayed, "flame.fill")
                    smart(.recent, "clock.fill")
                    smart(.never, "sparkles")
                }
                .padding(.horizontal, 16)
            }
            .padding(.top, 4)

            LazyVGrid(columns: cols, spacing: 20) {
                Button { asking = true } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.white.a(0.18), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                            .aspectRatio(1, contentMode: .fit)
                            .overlay(Image(systemName: "plus").font(.system(size: 30, weight: .semibold)).foregroundStyle(Theme.accent))
                        Text("New Playlist").font(.dm(.subheadline).weight(.semibold)).foregroundStyle(Theme.text)
                        Text(" ").font(.dm(.caption))
                    }
                }
                .buttonStyle(PressScale(scale: 0.96))

                ForEach(lib.playlists) { p in
                    NavigationLink { PlaylistDetailView(id: p.id) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            PlaylistCover(playlist: p)
                                .aspectRatio(1, contentMode: .fit)
                                .shadow(color: .black.a(0.3), radius: 8, y: 4)
                            Text(p.name).font(.dm(.subheadline).weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                            Text("\(p.trackIDs.count) songs").font(.dm(.caption)).foregroundStyle(Theme.muted)
                        }
                    }
                    .buttonStyle(PressScale(scale: 0.96))
                    .contextMenu {
                        Button { renameText = p.name; renameID = p.id } label: { Label("Rename", systemImage: "pencil") }
                        if lib.hasCover(p) {
                            Button { lib.removeCover(for: p.id) } label: { Label("Remove Photo", systemImage: "photo.badge.minus") }
                        }
                        Button(role: .destructive) { withAnimation { lib.deletePlaylist(p.id) } } label: { Label("Delete Playlist", systemImage: "trash") }
                    }
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 16)
            .animation(.spring(response: 0.4, dampingFraction: 0.8), value: lib.playlists.map(\.id))
        }
        .navigationTitle("Playlists")
        .alert("New Playlist", isPresented: $asking) {
            TextField("Name", text: $name)
            Button("Create") {
                let n = name.trimmingCharacters(in: .whitespaces)
                if !n.isEmpty { lib.createPlaylist(n); Haptic.success() }
                name = ""
            }
            Button("Cancel", role: .cancel) { name = "" }
        }
        .alert("Rename Playlist", isPresented: Binding(get: { renameID != nil }, set: { if !$0 { renameID = nil } })) {
            TextField("Name", text: $renameText)
            Button("Save") {
                let n = renameText.trimmingCharacters(in: .whitespaces)
                if let id = renameID, !n.isEmpty { lib.renamePlaylist(id, to: n) }
                renameID = nil
            }
            Button("Cancel", role: .cancel) { renameID = nil }
        }
    }

    private func smart(_ k: SmartKind, _ icon: String) -> some View {
        NavigationLink { SmartListView(kind: k) } label: {
            Label(k.rawValue, systemImage: icon)
                .font(.dm(.subheadline).weight(.semibold))
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 14)
                .frame(height: 38)
                .background(Theme.panel2, in: Capsule())
                .overlay(Capsule().stroke(Color.white.a(0.06)))
        }
        .buttonStyle(PressScale(scale: 0.95))
    }
}

struct SmartListView: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var player: Player
    let kind: SmartKind

    private var tracks: [Track] {
        switch kind {
        case .mostPlayed:
            return Array(lib.tracks.filter { lib.plays[$0.id, default: 0] > 0 }
                .sorted { lib.plays[$0.id, default: 0] > lib.plays[$1.id, default: 0] }.prefix(50))
        case .recent:
            return Array(lib.tracks.sorted { $0.added > $1.added }.prefix(50))
        case .never:
            return lib.tracks.filter { lib.plays[$0.id, default: 0] == 0 }
        }
    }

    var body: some View {
        TrackListScreen(title: kind.rawValue, tracks: tracks, empty: "Nothing here yet", emptyIcon: "music.note.list")
    }
}

struct FavoritesView: View {
    @EnvironmentObject var lib: Library
    var body: some View {
        TrackListScreen(title: "Favorites", tracks: lib.favoriteTracks,
                        empty: "No favorites yet", emptyIcon: "star",
                        hint: "Tap the star in the player, or swipe right on a song.")
    }
}

/// A plain list of songs with Play / Shuffle on top.
struct TrackListScreen: View {
    @EnvironmentObject var player: Player
    let title: String
    let tracks: [Track]
    var empty = "Nothing here"
    var emptyIcon = "music.note"
    var hint: String? = nil

    var body: some View {
        List {
            PlayShuffleButtons(tracks: tracks)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            ForEach(Array(tracks.enumerated()), id: \.element.id) { i, t in
                Button { player.play(tracks, start: i) } label: { TrackRow(track: t) }
                    .buttonStyle(RowPress())
                    .trackActions(t)
            }
        }
        .listStyle(.plain)
        .navigationTitle(title)
        .overlay {
            if tracks.isEmpty {
                ContentUnavailableView(empty, systemImage: emptyIcon, description: hint.map { Text($0) })
            }
        }
    }
}

struct PlaylistDetailView: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var player: Player
    let id: UUID
    @State private var renaming = false
    @State private var newName = ""
    @State private var pick: PhotosPickerItem?

    var body: some View {
        if let p = lib.playlists.first(where: { $0.id == id }) {
            let tracks = p.trackIDs.compactMap { lib.track($0) }
            List {
                VStack(spacing: 10) {
                    PhotosPicker(selection: $pick, matching: .images) {
                        PlaylistCover(playlist: p, corner: 16)
                            .frame(width: 230, height: 230)
                            .shadow(color: .black.a(0.45), radius: 20, y: 10)
                            .overlay(alignment: .bottomTrailing) {
                                Image(systemName: "camera.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 38, height: 38)
                                    .background(.ultraThinMaterial, in: Circle())
                                    .padding(10)
                            }
                    }
                    .buttonStyle(PressScale(scale: 0.97))
                    .padding(.top, 6)
                    Text(p.name).font(.dm(.title2).weight(.bold)).multilineTextAlignment(.center)
                    Text("\(tracks.count) songs · \(Int(tracks.reduce(0.0) { $0 + $1.duration } / 60.0)) min")
                        .font(.dm(.caption)).foregroundStyle(Theme.muted)
                    PlayShuffleButtons(tracks: tracks).padding(.top, 6)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

                ForEach(Array(tracks.enumerated()), id: \.offset) { i, t in
                    Button { player.play(tracks, start: i) } label: { TrackRow(track: t) }
                        .buttonStyle(RowPress())
                        .trackActions(t, onRemove: { withAnimation { lib.removeFromPlaylist(id, at: IndexSet(integer: i)) } })
                }
                .onMove { lib.movePlaylist(id, from: $0, to: $1) }
                .onDelete { lib.removeFromPlaylist(id, at: $0) }

                if tracks.isEmpty {
                    Text("Swipe left on any song and tap Playlist to add it here.")
                        .font(.dm(.footnote)).foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity).multilineTextAlignment(.center)
                        .listRowSeparator(.hidden)
                }
            }
            .listStyle(.plain)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Button { newName = p.name; renaming = true } label: { Label("Rename", systemImage: "pencil") }
                        if lib.hasCover(p) {
                            Button { lib.removeCover(for: id) } label: { Label("Remove Photo", systemImage: "photo.badge.minus") }
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                    EditButton()
                }
            }
            .onChange(of: pick) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) { await lib.setCover(data, for: id) }
                    pick = nil
                }
            }
            .alert("Rename Playlist", isPresented: $renaming) {
                TextField("Name", text: $newName)
                Button("Save") {
                    let n = newName.trimmingCharacters(in: .whitespaces)
                    if !n.isEmpty { lib.renamePlaylist(id, to: n) }
                }
                Button("Cancel", role: .cancel) {}
            }
        } else {
            ContentUnavailableView("Playlist deleted", systemImage: "music.note.list")
        }
    }
}
