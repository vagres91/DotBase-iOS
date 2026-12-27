import SwiftUI

/// Home: "N songs are in your library twice" → Duplicates.
struct DupeBanner: View {
    @EnvironmentObject var lib: Library

    var body: some View {
        let n = lib.dupeExtra
        if n > 0 {
            NavigationLink { DuplicatesView() } label: {
                HStack(spacing: 12) {
                    Image(systemName: "square.on.square")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 38, height: 38)
                        .background(Theme.accent.a(0.18), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(n == 1 ? "1 song is in your library twice" : "\(n) songs are in your library twice")
                            .font(.dm(14.5, .bold)).foregroundStyle(Theme.text)
                        Text("DB Music found the better copy. Tap to review.")
                            .font(.dm(12.5)).foregroundStyle(Theme.muted)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.muted)
                }
                .padding(12)
                .background(Theme.accent.a(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.accent.a(0.35), lineWidth: 1))
            }
            .buttonStyle(PressScale(scale: 0.97))
            .padding(.top, 16)
        }
    }
}

/// The same song stored more than once: the best copy stays, the rest can go after you say so.
struct DuplicatesView: View {
    @EnvironmentObject var lib: Library
    private var player: Player { .shared }
    /// Copies the user switched by hand (id → remove?). The rest follow the suggestion.
    @State private var choice: [String: Bool] = [:]
    @State private var asking = false

    private func removing(_ g: DupeGroup, _ c: DupeCopy) -> Bool {
        choice[c.id] ?? (c.id != g.copies[0].id)
    }
    private var plan: [String: String] {
        var out: [String: String] = [:]
        for g in lib.dupes {
            guard let keep = g.copies.first(where: { !removing(g, $0) }) else { continue }
            for c in g.copies where removing(g, c) { out[c.id] = keep.id }
        }
        return out
    }
    private var freed: Int64 {
        let ids = Set(plan.keys)
        return lib.dupes.flatMap(\.copies).filter { ids.contains($0.id) }.reduce(0) { $0 + $1.track.size }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("LIBRARY").font(.dm(11, .bold)).tracking(1.4).foregroundStyle(Theme.accent)
                    Text("Duplicates").font(.dm(32, .heavy)).tracking(-0.8).foregroundStyle(Theme.text)
                    Text(lib.dupes.isEmpty ? "Songs stored more than once"
                         : "\(lib.dupes.count) songs with more than one copy · \(plan.count) to remove · \(ByteCountFormatter.string(fromByteCount: freed, countStyle: .file))")
                        .font(.dm(13)).foregroundStyle(Theme.muted)
                }
                if lib.dupes.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(Theme.accent)
                        Text("No duplicates").font(.dm(18, .bold)).foregroundStyle(Theme.text)
                        Text("Every song is in your library once. When the same song shows up twice, DB Music tells you.")
                            .font(.dm(13.5)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                } else {
                    Text("The best copy stays: lossless before MP3, then the one in an album or tagged as a single, with the artist spelled right. Tap a song's button to change it. Favorites, playlists and play counts move to the copy that stays.")
                        .font(.dm(12.5)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        Haptic.tap()
                        asking = true
                    } label: {
                        Label(plan.count == 1 ? "Delete 1 duplicate" : "Delete \(plan.count) duplicates", systemImage: "trash")
                            .font(.dm(15, .bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(plan.isEmpty ? Theme.dim : Theme.accent, in: Capsule())
                    }
                    .disabled(plan.isEmpty)
                    .buttonStyle(PressScale(scale: 0.97))
                    ForEach(lib.dupes) { g in group(g) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { MiniSpacer() }
        .background(PageTint())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .confirmationDialog(plan.count == 1 ? "Delete 1 duplicate song?" : "Delete \(plan.count) duplicate songs?",
                            isPresented: $asking, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                lib.removeDuplicates(plan)
                choice = [:]
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They are deleted from this iPhone. The better copy of each song stays.")
        }
    }

    private func group(_ g: DupeGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(g.copies[0].track.title).font(.dm(15, .bold)).foregroundStyle(Theme.text).lineLimit(1)
                    Text("\(g.copies.count) copies · keeping the best one because \(g.why)")
                        .font(.dm(12)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button("Not duplicates") {
                    Haptic.tap()
                    for c in g.copies { choice[c.id] = nil }
                    withAnimation { lib.ignoreDupes(g) }
                }
                .font(.dm(12, .semibold))
                .foregroundStyle(Theme.muted)
                .buttonStyle(.borderless)
            }
            ForEach(Array(g.copies.enumerated()), id: \.element.id) { i, c in
                copyRow(g, c, best: i == 0)
            }
        }
        .padding(12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line, lineWidth: 1))
    }

    private func copyRow(_ g: DupeGroup, _ c: DupeCopy, best: Bool) -> some View {
        let rm = removing(g, c)
        let green = Color(hex: 0x22c58b), red = Color(hex: 0xe5484d)
        let t = c.track
        return HStack(alignment: .top, spacing: 10) {
            Button {
                Haptic.tap()
                player.play([t], start: 0)
            } label: {
                ArtworkView(track: t, corner: 9)
                    .frame(width: 52, height: 52)
                    .overlay { Image(systemName: "play.fill").font(.system(size: 14, weight: .bold)).foregroundStyle(Color.white.a(0.9)).shadow(radius: 3) }
            }
            .buttonStyle(PressScale(scale: 0.93))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(t.title).font(.dm(13.5, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                    if best {
                        Text("BEST").font(.dm(9.5, .heavy)).tracking(0.5).foregroundStyle(green)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(green.a(0.15), in: Capsule())
                    }
                }
                Text([t.artist, t.album == Library.unknownAlbum ? "" : t.album, t.year ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.dm(11.5)).foregroundStyle(Theme.muted).lineLimit(1)
                FlowChips(badges: c.badges)
                Text(t.id).font(.dm(10.5)).foregroundStyle(Theme.dim).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            Button {
                Haptic.tap()
                toggle(g, c)
            } label: {
                Label(rm ? "Delete" : "Keep", systemImage: rm ? "trash" : "checkmark")
                    .font(.dm(12, .bold))
                    .foregroundStyle(rm ? red : green)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background((rm ? red : green).a(0.13), in: Capsule())
            }
            .buttonStyle(.borderless)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke((rm ? red : green).a(rm ? 0.45 : 0.55), lineWidth: 1.5))
        .opacity(rm ? 0.75 : 1)
    }

    private func toggle(_ g: DupeGroup, _ c: DupeCopy) {
        if removing(g, c) { choice[c.id] = false; return }
        // One copy of every song always stays.
        if g.copies.filter({ !removing(g, $0) }).count > 1 { choice[c.id] = true }
        else { lib.toast = "One copy always stays" }
    }
}

/// Small coloured chips that wrap onto the next line.
private struct FlowChips: View {
    let badges: [DupeCopy.Badge]
    var body: some View {
        ChipLayout(spacing: 4) {
            ForEach(badges, id: \.self) { b in
                let col: Color = b.good == true ? Color(hex: 0x22c58b) : b.good == false ? Color(hex: 0xf0767a) : Theme.muted
                Text(b.text).font(.dm(10.5, .bold)).foregroundStyle(col)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(col.a(0.13), in: Capsule())
            }
        }
    }
}

private struct ChipLayout: Layout {
    var spacing: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > width { x = 0; y += row + spacing; row = 0 }
            x += sz.width + spacing
            row = max(row, sz.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + row)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            row = max(row, sz.height)
        }
    }
}
