import SwiftUI

/// "Computer" page: connect to DotBase on the computer over Wi-Fi, use the phone as a remote,
/// and copy songs, lyrics, playlists and favorites both ways. No account or database.
struct ComputerView: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var player: Player
    @ObservedObject private var link = ComputerLink.shared
    @State private var query = ""
    @State private var pairTV = false
    @FocusState private var focus: Field?
    private enum Field { case host, account, password }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                if link.state == .on {
                    connected
                } else {
                    form.padding(.top, 18)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(PageTint())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            if link.state == .on {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { pairTV = true } label: { Label("Connect a TV", systemImage: "tv") }
                        Button { Task { try? await link.loadLibrary() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                        Button { link.disconnect() } label: { Label("Disconnect", systemImage: "xmark.circle") }
                        Button(role: .destructive) { link.signOut() } label: { Label("Sign out (\(link.account))", systemImage: "person.crop.circle.badge.xmark") }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
        }
        .sheet(isPresented: $pairTV) { TVPairView() }
        .task {
            if link.state == .off && link.hasSaved { await link.connect() }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: link.state)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: link.transfer)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                LinearGradient(colors: [Theme.accent, Theme.accent.mix(.black, 0.45)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "laptopcomputer").font(.system(size: 40, weight: .semibold)).foregroundStyle(.white)
            }
            .frame(width: 96, height: 96)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: Color.black.a(0.5), radius: 18, y: 10)
            VStack(alignment: .leading, spacing: 4) {
                Text("COMPUTER").font(.dm(11, .bold)).tracking(1.4).foregroundStyle(Theme.accent)
                Text(link.state == .on ? link.name : "DotBase").font(.dm(27, .heavy)).tracking(-0.8)
                    .foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.6)
                Text(subtitle).font(.dm(13)).foregroundStyle(Theme.muted).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
    }

    private var subtitle: String {
        switch link.state {
        case .on: return "\(link.songs.count) songs · \(link.playlists.count) playlists"
        case .connecting: return "Connecting…"
        default: return "Same Wi-Fi, same account"
        }
    }

    // MARK: Not connected

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                step("1", "On the computer open DotBase → Settings → Phone access and turn it on.")
                step("2", "Scan the “DB Music iPhone app” QR code with the iPhone camera — that's it.")
                step("3", "Sign in with the same account as DotBase on the computer (its profile name and password):")
            }
            field("Address", "192.168.1.34:8765", text: $link.host, keyboard: .URL, f: .host)
            field("Account", "Profile name on the computer", text: $link.account, keyboard: .default, f: .account)
            field("Password", "Password", text: $link.password, keyboard: .default, f: .password, secure: true)
            if case .failed(let msg) = link.state {
                Label(msg, systemImage: "exclamationmark.triangle.fill")
                    .font(.dm(13, .semibold))
                    .foregroundStyle(Theme.accent)
                    .transition(.opacity)
            }
            Button {
                focus = nil
                Haptic.tap(.medium)
                Task { await link.connect() }
            } label: {
                HStack(spacing: 8) {
                    if link.state == .connecting { ProgressView().tint(.white) }
                    Text(link.state == .connecting ? "Connecting…" : "Connect").font(.dm(15, .bold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(PressScale(scale: 0.97))
            .disabled(link.state == .connecting || !link.hasSaved)
            .opacity(link.hasSaved ? 1 : 0.5)
            Text("The first time, iOS asks to find devices on your local network — allow it.")
                .font(.dm(12)).foregroundStyle(Theme.dim)
        }
    }

    private func step(_ n: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(n).font(.dm(12, .bold)).foregroundStyle(Theme.accent)
                .frame(width: 22, height: 22)
                .background(Theme.accent.a(0.15), in: Circle())
            Text(text).font(.dm(14)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func field(_ label: String, _ hint: String, text: Binding<String>, keyboard: UIKeyboardType, f: Field, secure: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label.uppercased()).font(.dm(11, .bold)).tracking(1).foregroundStyle(Theme.dim)
            Group {
                if secure { SecureField(hint, text: text) } else { TextField(hint, text: text) }
            }
                .font(.dm(16, .semibold).monospacedDigit())
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: f)
                .padding(.horizontal, 14)
                .frame(height: 46)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(focus == f ? Theme.accent : Theme.line, lineWidth: 1))
        }
    }

    // MARK: Connected

    private var connected: some View {
        let missing = link.missingOnPhone
        let toSend = link.missingOnComputer
        return VStack(alignment: .leading, spacing: 0) {
            if let now = link.now { remote(now).padding(.top, 18).transition(.opacity) }
            handoff.padding(.top, 10)

            if let t = link.transfer {
                transferCard(t).padding(.top, 18).transition(.move(edge: .top).combined(with: .opacity))
            }

            VStack(spacing: 10) {
                NavigationLink { DownloadsView() } label: { PillLabel(icon: "magnifyingglass", title: "Find and download songs", primary: false) }
                    .buttonStyle(PressScale(scale: 0.97))
                bigButton("arrow.down.circle.fill", missing.isEmpty ? "All computer songs are here" : "Copy \(missing.count) new song\(missing.count == 1 ? "" : "s") to iPhone",
                          enabled: !missing.isEmpty && link.transfer == nil, primary: true) {
                    Task { await link.download(missing) }
                }
                bigButton("arrow.up.circle.fill", toSend.isEmpty ? "The computer has all your songs" : "Send \(toSend.count) song\(toSend.count == 1 ? "" : "s") to the computer",
                          enabled: !toSend.isEmpty && link.transfer == nil, primary: false) {
                    Task { await link.send(toSend) }
                }
                if link.songs.contains(where: \.fav) {
                    bigButton("star.fill", "Copy favorites", enabled: link.transfer == nil, primary: false) {
                        Task { await link.importFavorites() }
                    }
                }
            }
            .padding(.top, 18)

            if !link.playlists.isEmpty {
                sectionTitle("Playlists on the computer")
                VStack(spacing: 0) {
                    ForEach(link.playlists) { p in
                        HStack(spacing: 12) {
                            Image(systemName: "music.note.list")
                                .foregroundStyle(Theme.accent)
                                .frame(width: 40, height: 40)
                                .background(Theme.accent.a(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name).font(.dm(15, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                                Text("\(p.tracks.count) songs").font(.dm(12.5)).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            Button("Get") { Task { await link.importPlaylist(p) } }
                                .font(.dm(13.5, .bold))
                                .foregroundStyle(Theme.accent)
                                .padding(.horizontal, 14)
                                .frame(height: 30)
                                .background(Theme.accent.a(0.14), in: Capsule())
                                .buttonStyle(PressScale(scale: 0.94))
                                .disabled(link.transfer != nil)
                        }
                        .padding(.vertical, 8)
                    }
                }
            }

            sectionTitle("Songs on the computer")
            TextField("Search…", text: $query)
                .font(.dm(15))
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.bottom, 6)
            LazyVStack(spacing: 0) {
                ForEach(filtered) { s in songRow(s) }
            }
        }
    }

    /// Move the music between the phone and the computer.
    private var handoff: some View {
        HStack(spacing: 10) {
            if link.now != nil && (player.remoteDevice != nil || link.now?.playing == true) {
                smallButton("iphone", "Play on iPhone") { Task { await link.playHere() } }
            }
            if player.current != nil && player.remoteDevice == nil {
                smallButton("laptopcomputer", "Play iPhone song here") { Task { await link.playOnComputer() } }
            }
        }
        .disabled(link.transfer != nil)
    }

    private func smallButton(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptic.tap(.medium)
            action()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 14, weight: .semibold))
                Text(title).font(.dm(13, .bold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(Theme.accent)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(Theme.accent.a(0.13), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(PressScale(scale: 0.96))
    }

    private var filtered: [RemoteSong] {
        guard !query.isEmpty else { return link.songs }
        return link.songs.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.artist.localizedCaseInsensitiveContains(query)
                || $0.album.localizedCaseInsensitiveContains(query)
        }
    }

    private func sectionTitle(_ t: String) -> some View {
        Text(t).font(.dm(18, .bold)).foregroundStyle(Theme.text).padding(.top, 28).padding(.bottom, 8)
    }

    private func remote(_ now: RemoteNow) -> some View {
        HStack(spacing: 12) {
            RemoteCover(id: now.cover).frame(width: 54, height: 54)
            VStack(alignment: .leading, spacing: 2) {
                Text("PLAYING ON \(link.name.uppercased())").font(.dm(10, .bold)).tracking(1).foregroundStyle(Theme.accent).lineLimit(1)
                Text(now.title).font(.dm(15, .bold)).foregroundStyle(Theme.text).lineLimit(1)
                Text(now.artist).font(.dm(12.5)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 4)
            Group {
                Button { link.command("prev") } label: { Image(systemName: "backward.fill").font(.system(size: 17)).frame(width: 36, height: 44) }
                Button { link.command("toggle") } label: {
                    Image(systemName: now.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 16, weight: .bold))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(Theme.bg)
                        .frame(width: 40, height: 40)
                        .background(Theme.text, in: Circle())
                }
                Button { link.command("next") } label: { Image(systemName: "forward.fill").font(.system(size: 17)).frame(width: 36, height: 44) }
            }
            .foregroundStyle(Theme.text)
            .buttonStyle(PressScale())
        }
        .padding(12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line))
    }

    private func transferCard(_ t: ComputerLink.Transfer) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(t.label).font(.dm(14, .bold)).foregroundStyle(Theme.text)
                Spacer()
                Text("\(t.done) / \(t.total)").font(.dm(13).monospacedDigit()).foregroundStyle(Theme.muted)
                Button("Stop") { link.cancel() }.font(.dm(13, .bold)).foregroundStyle(Theme.accent).padding(.leading, 8)
            }
            ProgressView(value: Double(t.done), total: Double(max(t.total, 1))).tint(Theme.accent)
            Text("Keep DB Music open until it finishes.").font(.dm(11.5)).foregroundStyle(Theme.dim)
        }
        .padding(14)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func bigButton(_ icon: String, _ title: String, enabled: Bool, primary: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptic.tap(.medium)
            action()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold))
                Text(title).font(.dm(14.5, .bold)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .foregroundStyle(primary ? Color.white : Theme.text)
            .padding(.horizontal, 16)
            .frame(height: 48)
            .background(primary ? Theme.accent : Theme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(primary ? Color.clear : Theme.line2))
        }
        .buttonStyle(PressScale(scale: 0.97))
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
    }

    private func songRow(_ s: RemoteSong) -> some View {
        let here = link.onPhone(s)
        return HStack(spacing: 12) {
            RemoteCover(id: s.cover).frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(s.title).font(.dm(15, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text(s.artist).font(.dm(13)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 6)
            if s.fav { StarAz().fill(Theme.accent).frame(width: 14, height: 14) }
            if here {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(Theme.dim)
            } else if !s.playable {
                Text(s.file.split(separator: ".").last.map { String($0).uppercased() } ?? "")
                    .font(.dm(11, .bold)).foregroundStyle(Theme.dim)
            } else {
                Button { Task { await link.download([s]) } } label: {
                    Image(systemName: "arrow.down.circle").font(.system(size: 22, weight: .medium)).foregroundStyle(Theme.accent)
                }
                .buttonStyle(PressScale())
                .disabled(link.transfer != nil)
            }
        }
        .padding(.vertical, 6)
    }
}

/// A cover from the computer (cached in memory).
private struct RemoteCover: View {
    let id: String?
    @State private var img: UIImage?

    var body: some View {
        Color.clear
            .overlay {
                if let img {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    ZStack {
                        Theme.panel2
                        Image(systemName: "music.note").foregroundStyle(Theme.dim)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .task(id: id) {
                guard let id, let u = ComputerLink.shared.mediaURL(id) else { img = nil; return }
                let key = "pc-" + id
                if let c = ArtLoader.cache.object(forKey: key as NSString) { img = c; return }
                guard let res = try? await URLSession.shared.data(from: u), let i = UIImage(data: res.0) else { return }
                let small = i.preparingThumbnail(of: CGSize(width: 160, height: 160)) ?? i
                ArtLoader.cache.setObject(small, forKey: key as NSString)
                withAnimation(.easeOut(duration: 0.2)) { img = small }
            }
    }
}
