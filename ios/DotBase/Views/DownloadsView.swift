import SwiftUI

/// Under the search results: "not in your library, but you can download it".
struct FindBox: View {
    let query: String
    let have: Int
    @ObservedObject private var finder = SongFinder.shared
    @ObservedObject private var link = ComputerLink.shared
    @State private var all = false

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
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line, lineWidth: 1))
        .padding(.vertical, 12)
        .onAppear { finder.appear() }
        .onDisappear { finder.disappear() }
        .onChange(of: text) { _, _ in all = false }
        .task { if link.state == .off && link.hasSaved { await link.connect() } }
    }

    private var message: String {
        if link.state != .on { return "DotBase on your computer can download it. Connect to the computer first." }
        if !asked { return have > 0 ? "Look for “\(text)” to download." : "But you can download it." }
        if !finder.error.isEmpty { return finder.error }
        if let m = AccountNote.text(finder.account) { return m }
        if finder.current != nil { return "It downloads on the computer, then comes to this iPhone." }
        if !finder.found.isEmpty { return finder.searched ? "But you can download it. This is the best copy:" : "Best copy so far, still looking…" }
        if !finder.searched { return "Looking for a lossless copy…" }
        return finder.lossy > 0 ? "People only have it as MP3 or another low-quality file, so DotBase skipped it."
            : "Nobody online has it right now. Try the artist and the song name, or try later."
    }

    @ViewBuilder private var content: some View {
        if link.state != .on {
            NavigationLink { ComputerView() } label: { PillLabel(icon: "laptopcomputer", title: "Connect to the computer", primary: true) }
                .buttonStyle(PressScale(scale: 0.97))
        } else if !asked {
            PillButton(icon: "arrow.down.circle.fill", title: have > 0 ? "Find more" : "Download this song", primary: have == 0) { finder.find(text) }
                .disabled(text.count < 2)
        } else if finder.account == "elsewhere" {
            PillButton(icon: "arrow.clockwise", title: "Connect again", primary: true) { finder.reconnect() }
        } else if let d = finder.current {
            DownloadRow(item: d)
        } else if let best = finder.found.first {
            row(best, primary: true)
            if finder.found.count > 1 {
                Button(all ? "Hide other copies" : "Show other copies (\(finder.found.count - 1))") { Haptic.tap(); all.toggle() }
                    .font(.dm(13, .bold)).foregroundStyle(Theme.accent)
                    .buttonStyle(.borderless)
            }
            if all {
                ForEach(finder.found.dropFirst()) { row($0, primary: false) }
            }
        } else if finder.searched || !finder.error.isEmpty {
            PillButton(icon: "arrow.clockwise", title: "Look again", primary: false) { finder.find(text) }
        } else if AccountNote.text(finder.account) == nil || finder.account == "connecting" {
            ProgressView().tint(Theme.accent)
        }
    }

    private func row(_ f: FoundSong, primary: Bool) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            VStack(alignment: .leading, spacing: 2) {
                Text(f.name).font(.dm(15, .semibold)).foregroundStyle(Theme.text).lineLimit(2)
                Text(f.detail).font(.dm(12.5)).foregroundStyle(Theme.muted)
                Text(f.place).font(.dm(12.5)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            PillButton(icon: "arrow.down.circle.fill", title: "Download", primary: primary) { finder.download(f) }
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
                    Text("Lossless songs only").font(.dm(13)).foregroundStyle(Theme.muted)
                }
                if !query.trimmingCharacters(in: .whitespaces).isEmpty { FindBox(query: query, have: 0) }
                if !finder.error.isEmpty {
                    Text(finder.error).font(.dm(13, .semibold)).foregroundStyle(Theme.accent)
                } else if let note = AccountNote.text(finder.account) {
                    Text(note).font(.dm(14)).foregroundStyle(Theme.muted)
                } else if finder.downloads.isEmpty && query.isEmpty {
                    Text("No downloads yet. Search for a song above.").font(.dm(14)).foregroundStyle(Theme.muted)
                }
                ForEach(finder.downloads.reversed()) { DownloadRow(item: $0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(PageTint())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Find a song to download…")
        .onAppear { finder.appear() }
        .onDisappear { finder.disappear() }
    }
}
