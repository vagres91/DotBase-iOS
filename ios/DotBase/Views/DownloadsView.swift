import SwiftUI

/// Under the search results: "not in your library, but you can download it".
struct FindBox: View {
    let query: String
    let have: Int
    @ObservedObject private var finder = SongFinder.shared
    @ObservedObject private var link = ComputerLink.shared
    @State private var moreSongs = false
    @State private var moreAlbums = false

    private var text: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var asked: Bool { finder.query == text }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(have > 0 ? "Not the one you want?" : "“\(text)” isn't in your library")
                    .font(.dm(16, .bold)).foregroundStyle(Theme.text)
                Text(message).font(.dm(13)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            choices
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line, lineWidth: 1))
        .padding(.vertical, 12)
        .onAppear { finder.appear() }
        .onDisappear { finder.disappear() }
        .onChange(of: text) { _, _ in moreSongs = false; moreAlbums = false }
        .task { if link.state == .off && link.hasSaved { await link.connect() } }
    }

    private var message: String {
        if link.state != .on { return "DotBase on your computer can download it. Connect to the computer first." }
        if !asked { return have > 0 ? "Look for “\(text)” to download." : "But you can download it." }
        if !finder.error.isEmpty { return finder.error }
        if let m = AccountNote.text(finder.account) { return m }
        if finder.current != nil || !finder.currentAlbum.isEmpty { return "It downloads on the computer, then comes to this iPhone." }
        if !songs.isEmpty || !albums.isEmpty { return finder.searched ? "But you can download it. This is the best copy:" : "Best copy so far, still looking…" }
        if !finder.searched { return finder.everything ? "Looking…" : "Looking for lossless copies…" }
        if !finder.everything && finder.lossy > 0 { return "Nobody has a lossless copy right now, but there are MP3s or similar files. Choose “Everything” to see them." }
        if finder.kind == .albums && !finder.found.isEmpty { return "No whole album has this name, but there are songs. Choose “Songs” to see them." }
        return finder.kind == .albums ? "Nobody online has an album with this name right now. Try the artist and the album name."
            : "Nobody online has it right now. Try the artist and the song name, or try later."
    }

    private var songs: [FoundSong] { finder.kind == .albums ? [] : finder.found }
    private var albums: [FoundAlbum] { finder.kind == .songs ? [] : finder.albums }
    private var albumsFirst: Bool { !albums.isEmpty && (finder.albumFirst || songs.isEmpty) }

    /// Songs or albums, lossless or everything: right under the name, before and after searching.
    private var choices: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Songs or albums", selection: $finder.kind) {
                ForEach(FindKind.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Quality", selection: $finder.everything) {
                Text("Lossless only").tag(false)
                Text("Everything, MP3 too").tag(true)
            }
        }
        .pickerStyle(.segmented)
        .onChange(of: finder.kind) { _, _ in Haptic.tap() }
    }

    @ViewBuilder private var content: some View {
        if link.state != .on {
            NavigationLink { ComputerView() } label: { PillLabel(icon: "laptopcomputer", title: "Connect to the computer", primary: true) }
                .buttonStyle(PressScale(scale: 0.97))
        } else if !asked {
            PillButton(icon: "arrow.down.circle.fill", title: have > 0 ? "Find more" : finder.kind == .albums ? "Find this album" : "Find it",
                       primary: have == 0) { finder.find(text) }
                .disabled(text.count < 2)
        } else if finder.account == "elsewhere" {
            PillButton(icon: "arrow.clockwise", title: "Connect again", primary: true) { finder.reconnect() }
        } else if !finder.currentAlbum.isEmpty {
            AlbumDownloadRow(songs: finder.currentAlbum)
        } else if let d = finder.current {
            DownloadRow(item: d)
        } else if !songs.isEmpty || !albums.isEmpty {
            if albumsFirst {
                albumPart
                songPart
            } else {
                songPart
                albumPart
            }
        } else if finder.searched || !finder.error.isEmpty {
            PillButton(icon: "arrow.clockwise", title: "Look again", primary: false) { finder.find(text) }
        } else if AccountNote.text(finder.account) == nil || finder.account == "connecting" {
            ProgressView().tint(Theme.accent)
        }
    }

    @ViewBuilder private var albumPart: some View {
        if let best = albums.first {
            albumRow(best, primary: albumsFirst)
            if moreAlbums { ForEach(albums.dropFirst()) { albumRow($0, primary: false) } }
            more(albums.count - 1, "other album", open: $moreAlbums)
        }
    }

    @ViewBuilder private var songPart: some View {
        if albumsFirst {
            if moreSongs { ForEach(songs) { row($0, primary: false) } }
            more(songs.count, "single song", open: $moreSongs)
        } else if let best = songs.first {
            row(best, primary: true)
            if moreSongs { ForEach(songs.dropFirst()) { row($0, primary: false) } }
            more(songs.count - 1, "other file", open: $moreSongs)
        }
    }

    @ViewBuilder private func more(_ n: Int, _ what: String, open: Binding<Bool>) -> some View {
        if n > 0 {
            Button((open.wrappedValue ? "Hide " : "Show ") + "\(n) \(what)\(n == 1 ? "" : "s")") { Haptic.tap(); open.wrappedValue.toggle() }
                .font(.dm(13, .bold)).foregroundStyle(Theme.accent)
                .buttonStyle(.borderless)
        }
    }

    private func albumRow(_ a: FoundAlbum, primary: Bool) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            VStack(alignment: .leading, spacing: 2) {
                Label(a.name, systemImage: "opticaldisc").font(.dm(15, .semibold)).foregroundStyle(Theme.text).lineLimit(2)
                Text(a.detail).font(.dm(12.5)).foregroundStyle(Theme.muted)
                Text(a.place).font(.dm(12.5)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            PillButton(icon: "arrow.down.circle.fill", title: "Download album", primary: primary) { finder.download(a) }
        }
        .padding(.top, 2)
    }

    private func row(_ f: FoundSong, primary: Bool) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            VStack(alignment: .leading, spacing: 2) {
                Text(f.name).font(.dm(15, .semibold)).foregroundStyle(Theme.text).lineLimit(2)
                Text(f.detail).font(.dm(12.5)).foregroundStyle(Theme.muted)
                Text(f.place).font(.dm(12.5)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            HStack(spacing: 10) {
                PillButton(icon: "opticaldisc", title: "Whole album", primary: false) { finder.downloadWhole(f) }
                PillButton(icon: "arrow.down.circle.fill", title: "Download", primary: primary) { finder.download(f) }
            }
        }
        .padding(.top, 2)
    }
}

/// What to do when the computer isn't connected to Soulseek (nil = all good, or not known yet).
enum AccountNote {
    static func text(_ state: String) -> String? {
        switch state {
        case "signed_out", "refused": return "On the computer, open DotBase → Music → Downloads and sign in once."
        case "connecting": return "The computer is connecting…"
        case "offline": return "The computer can't reach Soulseek. It keeps trying by itself."
        case "elsewhere": return "The account was opened in another app, so the computer was signed out."
        default: return nil
        }
    }
}

struct PillLabel: View {
    let icon: String
    let title: String
    let primary: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold))
            Text(title).font(.dm(14, .bold)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(primary ? Color.white : Theme.accent)
        .frame(maxWidth: .infinity)
        .frame(height: 44)
        .background(primary ? Theme.accent : Theme.accent.a(0.13), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

struct PillButton: View {
    let icon: String
    let title: String
    let primary: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) { PillLabel(icon: icon, title: title, primary: primary) }
            .buttonStyle(PressScale(scale: 0.97))
    }
}

struct DownloadRow: View {
    let item: RemoteDownload
    @ObservedObject private var finder = SongFinder.shared
    @ObservedObject private var link = ComputerLink.shared

    private var song: RemoteSong? { link.songs.first { $0.id == item.song } }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: item.finished ? "checkmark" : item.problem ? "exclamationmark" : "arrow.down")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(item.finished ? Color.green : Theme.accent)
                .frame(width: 40, height: 40)
                .background((item.finished ? Color.green : Theme.accent).opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.dm(15, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text(status).font(.dm(12.5)).monospacedDigit().foregroundStyle(Theme.muted).lineLimit(2)
                if item.loading { ProgressView(value: item.progress).tint(Theme.accent) }
            }
            Spacer(minLength: 0)
            if let s = song, !link.onPhone(s) {
                small("Get") { Task { await link.download([s]) } }.disabled(link.transfer != nil)
            } else if item.problem && item.others == 0 {
                small("Retry") { finder.retry(item) }
            }
            Button { finder.remove(item) } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.muted).frame(width: 34, height: 34)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(item.finished ? "Remove from the list" : "Cancel")
        }
    }

    private var status: String {
        if let s = song, link.onPhone(s) { return "On this iPhone" }
        return item.text
    }

    private func small(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.dm(13.5, .bold))
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(Theme.accent.a(0.14), in: Capsule())
            .buttonStyle(PressScale(scale: 0.94))
    }
}

/// All songs of one album: one row, its songs inside.
struct AlbumDownloadRow: View {
    let songs: [RemoteDownload]
    @ObservedObject private var finder = SongFinder.shared
    @ObservedObject private var link = ComputerLink.shared
    @State private var open = false

    private var name: String { songs.first?.album ?? "" }
    private var listing: Bool { finder.listing.contains(name) }
    private var done: Int { songs.filter(\.finished).count }
    private var all: Bool { done == songs.count && !listing }
    private var size: Double { songs.reduce(0) { $0 + $1.size } }
    private var got: Double { songs.reduce(0) { $0 + ($1.finished ? $1.size : $1.done) } }
    private var stuck: Bool { songs.contains { $0.problem && $0.others == 0 } && !songs.contains(where: \.loading) }
    private var onPhone: [RemoteSong] { songs.compactMap { d in link.songs.first { $0.id == d.song } }.filter { link.onPhone($0) } }
    private var waitingOnPhone: [RemoteSong] { songs.compactMap { d in link.songs.first { $0.id == d.song } }.filter { !link.onPhone($0) } }

    private var status: String {
        let n = "\(songs.count) song\(songs.count == 1 ? "" : "s")"
        if all { return onPhone.count == songs.count ? "\(n), on this iPhone" : "\(n), on the computer" }
        var t = "\(done) of " + n
        if listing { t += " · Getting the list of songs…" }
        if songs.contains(where: \.loading) { t += " · \(Int(size > 0 ? got / size * 100 : 0))% of " + SongFinder.bytes(size) }
        else if let w = songs.first(where: { !$0.finished }) { t += " · " + w.text }
        return t
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: all ? "checkmark" : stuck ? "exclamationmark" : "opticaldisc")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(all ? Color.green : Theme.accent)
                    .frame(width: 40, height: 40)
                    .background((all ? Color.green : Theme.accent).opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.dm(15, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                    Text(status).font(.dm(12.5)).monospacedDigit().foregroundStyle(Theme.muted).lineLimit(2)
                    if finder.partial.contains(name) {
                        Text("Some songs may be missing: the sender didn't list the whole folder.").font(.dm(12)).foregroundStyle(Theme.muted)
                    }
                    if !all { ProgressView(value: size > 0 ? min(1, got / size) : 0).tint(Theme.accent) }
                }
                Spacer(minLength: 0)
                Button { finder.remove(album: name) } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.muted).frame(width: 34, height: 34)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(all ? "Remove from the list" : "Cancel")
            }
            HStack(spacing: 8) {
                if !waitingOnPhone.isEmpty && link.transfer == nil {
                    small("Get \(waitingOnPhone.count)") { Task { await link.download(waitingOnPhone) } }
                }
                if stuck { small("Retry") { finder.retry(album: name) } }
                small(open ? "Hide songs" : "Songs") { Haptic.tap(); open.toggle() }
            }
            .padding(.leading, 52)
            if open {
                ForEach(songs.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { DownloadRow(item: $0) }
                    .padding(.leading, 20)
            }
        }
    }

    private func small(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.dm(13.5, .bold))
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(Theme.accent.a(0.14), in: Capsule())
            .buttonStyle(PressScale(scale: 0.94))
    }
}

/// Computer → Downloads.
struct DownloadsView: View {
    @ObservedObject private var finder = SongFinder.shared
    @State private var query = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("COMPUTER").font(.dm(11, .bold)).tracking(1.4).foregroundStyle(Theme.accent)
                    Text("Downloads").font(.dm(32, .heavy)).tracking(-0.8)
                    Text("Songs and albums from Soulseek").font(.dm(13)).foregroundStyle(Theme.muted)
                }
                if !query.trimmingCharacters(in: .whitespaces).isEmpty { FindBox(query: query, have: 0) }
                if !finder.error.isEmpty {
                    Text(finder.error).font(.dm(13, .semibold)).foregroundStyle(Theme.accent)
                } else if let note = AccountNote.text(finder.account) {
                    Text(note).font(.dm(14)).foregroundStyle(Theme.muted)
                } else if finder.downloads.isEmpty && query.isEmpty {
                    Text("No downloads yet. Search for a song or an album above.").font(.dm(14)).foregroundStyle(Theme.muted)
                }
                ForEach(finder.groups, id: \.first?.id) { g in
                    if let first = g.first {
                        if first.album.isEmpty { DownloadRow(item: first) } else { AlbumDownloadRow(songs: g) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { MiniSpacer() }
        .background(PageTint())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Find a song or an album to download…")
        .onAppear { finder.appear() }
        .onDisappear { finder.disappear() }
    }
}
