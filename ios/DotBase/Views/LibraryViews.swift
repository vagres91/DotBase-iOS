import SwiftUI
import PhotosUI

// MARK: Shared list page

/// Desktop-style page: tinted background, hero header, table head, rows. Rows fade/slide in.
struct TrackPage<Art: View>: View {
    /// Not observed: the page only calls the player. Observing it re-built the whole list on every
    /// play/pause/queue change (stutter on long lists). Rows observe it themselves.
    private var player: Player { .shared }
    let label: String
    let title: String
    let tracks: [Track]
    var numbers: [Int]? = nil
    var showArt = true
    var onRemove: ((Int) -> Void)? = nil
    var onMove: ((IndexSet, Int) -> Void)? = nil
    var emptyText = "Nothing here yet"
    /// The search text: offers to download the song when it isn't here.
    var find = ""
    /// The Sort button next to Play all / Shuffle (the caller sorts `tracks`).
    var sort: SortMenu? = nil
    @ViewBuilder var art: () -> Art

    var body: some View {
        List {
            HeroHeader(label: label, title: title, subtitle: subtitle, tracks: tracks, sort: sort, art: art)
                .plainRow()
            TableHead().plainRow()
            ForEach(rows, id: \.key) { r in
                let i: Int = r.index
                let t: Track = r.track
                TrackRow(track: t, number: numbers?[i] ?? i + 1, showArt: showArt)
                    .onTapGesture {
                        Haptic.tap()
                        player.play(tracks, start: i)
                    }
                    .trackActions(t, onRemove: rowRemover(i))
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 12))
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(Theme.line.a(0.7))
            }
            .onMove(perform: onMove)
            if !find.trimmingCharacters(in: .whitespaces).isEmpty {
                FindBox(query: find, have: tracks.count).plainRow()
            } else if tracks.isEmpty {
                Text(emptyText)
                    .font(.dm(14))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 30)
                    .plainRow()
            }
            MiniSpacer()
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(PageTint())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
    }

    /// Stable row ids (song id + how many times it appeared before). With index ids, deleting or
    /// moving a row made the rows below it swap state: wrong swipe menu, wrong delete dialog.
    private struct Row { let key: String; let index: Int; let track: Track }
    private var rows: [Row] {
        var seen: [String: Int] = [:]
        return tracks.enumerated().map { i, t in
            let n = seen[t.id, default: 0]
            seen[t.id] = n + 1
            return Row(key: n == 0 ? t.id : "\(t.id)#\(n)", index: i, track: t)
        }
    }

    private func rowRemover(_ i: Int) -> (() -> Void)? {
        guard let onRemove else { return nil }
        return { onRemove(i) }
    }

    private var subtitle: String {
        let mins = Int(tracks.reduce(0.0) { $0 + $1.duration } / 60.0)
        return "\(tracks.count) songs · \(mins) min"
    }
}

extension View {
    func plainRow() -> some View {
        self.listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
    }
}

/// Square accent tile with an icon (used where the desktop shows a symbol instead of a cover).
struct IconArt: View {
    let system: String?
    var star = false
    var body: some View {
        ZStack {
            if star {
                Color.black
                StarAz().fill(Theme.accent).padding(30)
            } else {
                LinearGradient(colors: [Theme.accent, Theme.accent.mix(.black, 0.45)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: system ?? "music.note").font(.system(size: 46, weight: .bold)).foregroundStyle(.white)
            }
        }
    }
}

// MARK: Home

struct HomeView: View {
    @EnvironmentObject var lib: Library
    @State private var settings = false
    private var player: Player { .shared }   // not observed: Home re-sorted the whole library on every play/pause
    @State private var importing = false

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        return h < 6 ? "Good night" : h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                BrandBar(settings: $settings).padding(.bottom, 18)
                Text("MUSIC").font(.dm(11, .bold)).tracking(1.4).foregroundStyle(Theme.accent)
                Text(greeting).font(.dm(32, .heavy)).tracking(-0.8).foregroundStyle(Theme.text)
                Text("\(lib.tracks.count) songs · \(lib.albums.count) albums · \(lib.artists.count) artists")
                    .font(.dm(13)).foregroundStyle(Theme.muted).padding(.top, 2).padding(.bottom, 14)
                PlayShuffleButtons(tracks: lib.tracks)
                RecapBanner()
                DupeBanner()

                if lib.tracks.isEmpty {
                    EmptyLibrary(importing: $importing).padding(.top, 40)
                } else {
                    let played = lib.tracks.filter { lib.plays[$0.id, default: 0] > 0 }
                        .sorted { lib.plays[$0.id, default: 0] > lib.plays[$1.id, default: 0] }
                    if !played.isEmpty {
                        section("Jump back in", nil) { cardRow(Array(played.prefix(10))) }
                    }
                    section("Recently added", nil) {
                        cardRow(Array(lib.tracks.sorted { $0.added > $1.added }.prefix(12)))
                    }
                    section("Albums", AnyView(AlbumsView())) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 14) {
                                ForEach(Array(lib.albums.sorted { $0.tracks.count > $1.tracks.count }.prefix(10))) { a in
                                    NavigationLink { AlbumDetailView(album: a) } label: { AlbumCell(album: a).frame(width: 140) }
                                        .buttonStyle(PressScale(scale: 0.95))
                                        .contextMenu { QueueAllButtons(tracks: a.tracks) }
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                        .padding(.horizontal, -16)
                    }
                    section("Artists", AnyView(ArtistsView())) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 14) {
                                ForEach(Array(lib.artists.sorted { $0.tracks.count > $1.tracks.count }.prefix(10))) { a in
                                    NavigationLink { ArtistDetailView(artist: a) } label: {
                                        VStack(spacing: 8) {
                                            ArtworkView(track: a.artTrack, seed: a.name, corner: 60).frame(width: 110, height: 110)
                                            Text(a.name).font(.dm(13, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                                            Text("\(a.tracks.count) songs").font(.dm(11.5)).foregroundStyle(Theme.muted)
                                        }
                                        .frame(width: 120)
                                    }
                                    .buttonStyle(PressScale(scale: 0.95))
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                        .padding(.horizontal, -16)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
            MiniSpacer()
        }
        .background(PageTint())
        .toolbar(.hidden, for: .navigationBar)
        .refreshable { await lib.refresh() }
        .sheet(isPresented: $settings) {
            SettingsView().environmentObject(lib).environmentObject(Player.shared)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio, .folder], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { Task { await lib.importFiles(urls) } }
        }
    }

    private func section<C: View>(_ title: String, _ all: AnyView?, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.dm(18, .bold)).foregroundStyle(Theme.text)
                Spacer()
                if let all {
                    NavigationLink { all } label: {
                        Text("See all").font(.dm(12.5, .semibold)).foregroundStyle(Theme.accent)
                    }
                }
            }
            content()
        }
        .padding(.top, 28)
    }

    private func cardRow(_ list: [Track]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(Array(list.enumerated()), id: \.element.id) { i, t in
                    Button {
                        Haptic.tap()
                        player.play(list, start: i)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            ArtworkView(track: t, corner: 12)
                                .frame(width: 140, height: 140)
                                .overlay(alignment: .bottomTrailing) {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 36, height: 36)
                                        .background(Theme.accent, in: Circle())
                                        .shadow(color: .black.a(0.4), radius: 6, y: 3)
                                        .padding(8)
                                }
                                .shadow(color: .black.a(0.4), radius: 10, y: 6)
                            Text(t.title).font(.dm(13.5, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                            Text(t.artist).font(.dm(12)).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                        .frame(width: 140)
                    }
                    .buttonStyle(PressScale(scale: 0.95))
                    .contextMenu {
                        Button { player.playNext([t]) } label: { Label("Play Next", systemImage: "text.insert") }
                        Button { lib.toggleFavorite(t.id) } label: { Label { Text(lib.isFavorite(t.id) ? "Remove from Favorites" : "Add to Favorites") } icon: { Image.starAz } }
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.horizontal, -16)
    }
}

/// Desktop logo row: [♫] DB music
struct BrandBar: View {
    @Binding var settings: Bool
    @ObservedObject private var link = ComputerLink.shared

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "music.note")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Theme.accent)
                .frame(width: 34, height: 34)
                .background(Theme.accent.a(0.16), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("DB").font(.dm(20, .heavy)).foregroundStyle(Theme.text)
                Text("music").font(.dm(13, .bold)).foregroundStyle(Theme.accent)
            }
            Spacer()
            NavigationLink { ComputerView() } label: {
                Image(systemName: "laptopcomputer")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(link.state == .on ? Theme.accent : Theme.text)
                    .frame(width: 38, height: 38)
                    .background(Theme.panel, in: Circle())
                    .overlay(alignment: .topTrailing) {
                        if link.state == .on { Circle().fill(Color.green).frame(width: 8, height: 8).offset(x: -2, y: 2) }
                    }
            }
            .buttonStyle(PressScale())
            Button { Haptic.tap(); settings = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .frame(width: 38, height: 38)
                    .background(Theme.panel, in: Circle())
            }
            .buttonStyle(PressScale())
        }
        .padding(.top, 6)
    }
}

// MARK: Songs

struct SongsView: View {
    @EnvironmentObject var lib: Library
    @State private var query = ""
    @State private var importing = false
    @AppStorage(SortPage.songs.storageKey) private var sortRaw = ""

    private var filtered: [Track] {
        var list = lib.tracks
        if !query.isEmpty {
            // Every word must be somewhere: "artist song" finds the song too.
            let words = query.split(separator: " ")
            list = list.filter { t in
                let text = t.title + " " + t.artist + " " + t.album
                return words.allSatisfy { text.localizedCaseInsensitiveContains($0) }
            }
        }
        return Sorter.tracks(list, SortChoice(raw: sortRaw, page: .songs), plays: lib.plays)
    }

    var body: some View {
        Group {
            if lib.tracks.isEmpty {
                EmptyLibrary(importing: $importing).background(PageTint())
            } else {
                TrackPage(label: "LIBRARY", title: "Songs", tracks: filtered, find: query,
                          sort: SortMenu(page: .songs, raw: $sortRaw)) { IconArt(system: "music.note") }
                    .searchable(text: $query, prompt: "Search music…")
                    .refreshable { await lib.refresh() }
            }
        }
        .navigationTitle("")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { importing = true } label: { Label("Import Songs or Folder", systemImage: "square.and.arrow.down") }
                    Button { Task { await lib.refresh() } } label: { Label("Rescan Library", systemImage: "arrow.clockwise") }
                } label: {
                    if lib.scanning { ProgressView() } else { Image(systemName: "plus.circle.fill").font(.title3) }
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
            Text("Import songs or a whole folder from Files.\nYou can also copy music into Files › On My iPhone › DB Music.")
        } actions: {
            Button { importing = true } label: {
                Text("Import Music").font(.dm(15, .bold)).padding(.horizontal, 10)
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
            ArtworkView(track: album.artTrack, seed: album.title, corner: 12)
                .aspectRatio(1, contentMode: .fit)
                .shadow(color: .black.a(0.4), radius: 10, y: 6)
            Text(album.title).font(.dm(13.5, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
            Text("\(album.artist) · \(album.tracks.count) songs").font(.dm(12)).foregroundStyle(Theme.muted).lineLimit(1)
        }
    }
}

struct AlbumsView: View {
    @EnvironmentObject var lib: Library
    @State private var query = ""
    @AppStorage(SortPage.albums.storageKey) private var sortRaw = ""
    private let cols = [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)]

    var body: some View {
        let albums = Sorter.albums(lib.albums.filter {
            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.artist.localizedCaseInsensitiveContains(query)
        }, SortChoice(raw: sortRaw, page: .albums), plays: lib.plays)
        ScrollView {
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("LIBRARY").font(.dm(11, .bold)).tracking(1.4).foregroundStyle(Theme.accent)
                    Text("Albums").font(.dm(32, .heavy)).tracking(-0.8)
                    Text("\(albums.count) albums").font(.dm(13)).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
                if albums.count > 1 { SortMenu(page: .albums, raw: $sortRaw) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            LazyVGrid(columns: cols, spacing: 20) {
                ForEach(albums) { a in
                    NavigationLink { AlbumDetailView(album: a) } label: { AlbumCell(album: a) }
                        .buttonStyle(PressScale(scale: 0.96))
                        .contextMenu { QueueAllButtons(tracks: a.tracks) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 16)
            MiniSpacer()
        }
        .background(PageTint())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query)
    }
}

struct AlbumDetailView: View {
    @EnvironmentObject var lib: Library
    let album: Album
    @AppStorage(SortPage.album.storageKey) private var sortRaw = ""
    var body: some View {
        let choice = SortChoice(raw: sortRaw, page: .album)
        let tracks = Sorter.tracks(album.tracks, choice, plays: lib.plays)
        TrackPage(label: "ALBUM", title: album.title, tracks: tracks,
                  numbers: tracks.enumerated().map { $0.element.trackNo ?? $0.offset + 1 },
                  showArt: choice.key != .standard, sort: SortMenu(page: .album, raw: $sortRaw)) {
            ArtworkView(track: album.artTrack, seed: album.title, corner: 0)
        }
    }
}

// MARK: Artists

struct ArtistsView: View {
    @EnvironmentObject var lib: Library
    @State private var query = ""

    var body: some View {
        let artists = lib.artists.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        List {
            VStack(alignment: .leading, spacing: 4) {
                Text("LIBRARY").font(.dm(11, .bold)).tracking(1.4).foregroundStyle(Theme.accent)
                Text("Artists").font(.dm(32, .heavy)).tracking(-0.8)
                Text("\(artists.count) artists").font(.dm(13)).foregroundStyle(Theme.muted)
            }
            .plainRow()
            ForEach(artists) { a in
                NavigationLink { ArtistDetailView(artist: a) } label: {
                    HStack(spacing: 12) {
                        ArtworkView(track: a.artTrack, seed: a.name, corner: 26).frame(width: 52, height: 52)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.name).font(.dm(15, .semibold))
                            Text("\(a.tracks.count) songs").font(.dm(12.5)).foregroundStyle(Theme.muted)
                        }
                    }
                }
                .listRowBackground(Color.clear)
            }
            MiniSpacer()
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(PageTint())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query)
    }
}

struct ArtistDetailView: View {
    @EnvironmentObject var lib: Library
    let artist: Artist
    @AppStorage(SortPage.artist.storageKey) private var sortRaw = ""
    var body: some View {
        TrackPage(label: "ARTIST", title: artist.name,
                  tracks: Sorter.tracks(artist.tracks, SortChoice(raw: sortRaw, page: .artist), plays: lib.plays),
                  sort: SortMenu(page: .artist, raw: $sortRaw)) {
            ArtworkView(track: artist.artTrack, seed: artist.name, corner: 0)
        }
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
    /// Where a tap goes. Plain buttons + one destination each: a tap on a chip that was scrolled
    /// sideways used to open the playlist under it instead (two NavigationLinks fighting over it).
    @State private var openSmart: SmartKind?
    @State private var openPlaylist: UUID?
    @State private var openSummaries = false
    @AppStorage(SortPage.playlists.storageKey) private var sortRaw = ""
    private let cols = [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)]

    private var sortedPlaylists: [Playlist] {
        Sorter.playlists(lib.playlists, SortChoice(raw: sortRaw, page: .playlists), plays: lib.plays) { lib.track($0) != nil }
    }

    var body: some View {
        ScrollView {
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("LIBRARY").font(.dm(11, .bold)).tracking(1.4).foregroundStyle(Theme.accent)
                    Text("Playlists").font(.dm(32, .heavy)).tracking(-0.8)
                    Text("\(lib.playlists.count) playlists").font(.dm(13)).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
                if lib.playlists.count > 1 { SortMenu(page: .playlists, raw: $sortRaw) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 10)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    Button { openSummaries = true } label: {
                        Label("Summaries", systemImage: "calendar")
                            .font(.dm(.subheadline).weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .frame(height: 38)
                            .background(LinearGradient(colors: [Color(hex: 0x8b4af0), Color(hex: 0xe254a8)], startPoint: .leading, endPoint: .trailing), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PressScale(scale: 0.95))
                    smart(.mostPlayed, "chart.bar.fill")
                    smart(.recent, "clock.fill")
                    smart(.never, "sparkles")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
            .contentShape(Rectangle())
            .zIndex(1)
            .padding(.bottom, 4)

            LazyVGrid(columns: cols, spacing: 20) {
                Button { asking = true } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Theme.fg.a(0.18), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                            .aspectRatio(1, contentMode: .fit)
                            .overlay(Image(systemName: "plus").font(.system(size: 30, weight: .semibold)).foregroundStyle(Theme.accent))
                        Text("New Playlist").font(.dm(.subheadline).weight(.semibold)).foregroundStyle(Theme.text)
                        Text(" ").font(.dm(.caption))
                    }
                }
                .buttonStyle(PressScale(scale: 0.96))

                ForEach(sortedPlaylists) { p in
                    Button { openPlaylist = p.id } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            PlaylistCover(playlist: p)
                                .aspectRatio(1, contentMode: .fit)
                                .shadow(color: .black.a(0.3), radius: 8, y: 4)
                            Text(p.name).font(.dm(.subheadline).weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                            Text("\(p.trackIDs.count) songs").font(.dm(.caption)).foregroundStyle(Theme.muted)
                        }
                        .contentShape(Rectangle())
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
            .animation(.spring(response: 0.4, dampingFraction: 0.8), value: sortedPlaylists.map(\.id))
            MiniSpacer()
        }
        .background(PageTint())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $openSmart) { k in
            if k == .mostPlayed { TopView() } else { SmartListView(kind: k) }
        }
        .navigationDestination(item: $openPlaylist) { PlaylistDetailView(id: $0) }
        .navigationDestination(isPresented: $openSummaries) { SummariesView() }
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
        Button { openSmart = k } label: {
            Label(k.rawValue, systemImage: icon)
                .font(.dm(.subheadline).weight(.semibold))
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 14)
                .frame(height: 38)
                .background(Theme.panel2, in: Capsule())
                .overlay(Capsule().stroke(Theme.fg.a(0.06)))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScale(scale: 0.95))
    }
}

struct SmartListView: View {
    @EnvironmentObject var lib: Library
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
        TrackPage(label: "SMART LIST", title: kind == .mostPlayed ? "Top" : kind.rawValue, tracks: tracks) {
            IconArt(system: kind == .mostPlayed ? "chart.bar.fill" : (kind == .recent ? "clock.fill" : "sparkles"))
        }
    }
}

struct FavoritesView: View {
    @EnvironmentObject var lib: Library
    @AppStorage(SortPage.favorites.storageKey) private var sortRaw = ""
    var body: some View {
        TrackPage(label: "LIBRARY", title: "Favorites",
                  tracks: Sorter.tracks(lib.favoriteTracks, SortChoice(raw: sortRaw, page: .favorites), plays: lib.plays),
                  emptyText: "Tap the star in the player, or swipe right on a song.",
                  sort: SortMenu(page: .favorites, raw: $sortRaw)) {
            IconArt(system: nil, star: true)
        }
        .navigationTitle("")
    }
}

struct PlaylistDetailView: View {
    @EnvironmentObject var lib: Library
    let id: UUID
    @State private var renaming = false
    @State private var newName = ""
    @State private var pick: PhotosPickerItem?
    @AppStorage(SortPage.playlist.storageKey) private var sortRaw = ""

    var body: some View {
        if let p = lib.playlists.first(where: { $0.id == id }) {
            // (position in the saved playlist, song): songs that are gone are skipped but keep the positions right.
            let pairs = p.trackIDs.enumerated().compactMap { i, tid in lib.track(tid).map { (i, $0) } }
            let all = pairs.map(\.1)
            let choice = SortChoice(raw: sortRaw, page: .playlist)
            let order = Sorter.order(all, choice, plays: lib.plays)
            let tracks = order.map { all[$0] }
            // Dragging rows only makes sense in the playlist's own order.
            let movable = choice.key == .standard && choice.ascending
            TrackPage(label: "PLAYLIST", title: p.name, tracks: tracks,
                      onRemove: { i in withAnimation { lib.removeFromPlaylist(id, at: IndexSet(integer: pairs[order[i]].0)) } },
                      onMove: movable ? { lib.movePlaylist(id, from: $0, to: $1) } : nil,
                      emptyText: "Swipe left on any song and tap Playlist to add it here.",
                      sort: SortMenu(page: .playlist, raw: $sortRaw)) {
                PhotosPicker(selection: $pick, matching: .images) {
                    PlaylistCover(playlist: p, corner: 0)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "camera.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 32, height: 32)
                                .background(.ultraThinMaterial, in: Circle())
                                .padding(8)
                        }
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        PhotosPicker(selection: $pick, matching: .images) { Label("Choose Photo", systemImage: "photo") }
                        if lib.hasCover(p) {
                            Button { lib.removeCover(for: id) } label: { Label("Remove Photo", systemImage: "photo.badge.minus") }
                        }
                        Button { newName = p.name; renaming = true } label: { Label("Rename", systemImage: "pencil") }
                    } label: { Image(systemName: "ellipsis.circle") }
                    if movable { EditButton() }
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
