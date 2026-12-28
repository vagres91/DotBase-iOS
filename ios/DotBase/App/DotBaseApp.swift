import SwiftUI

@main
struct DotBaseApp: App {
    @StateObject private var library = Library.shared
    @StateObject private var player = Player.shared
    @Environment(\.scenePhase) private var phase
    @AppStorage("keepAwake") private var keepAwake = true

    /// The screen stays on while the app is open, except when the sleep timer is running.
    private var holdAwake: Bool { keepAwake && phase != .background && player.sleep == nil }

    init() {
        // DM Sans in navigation bars and the tab bar too.
        let nav = UINavigationBarAppearance()
        nav.configureWithDefaultBackground()
        if let big = UIFont(name: "DMSans-Bold", size: 34) { nav.largeTitleTextAttributes = [.font: big] }
        if let small = UIFont(name: "DMSans-SemiBold", size: 17) { nav.titleTextAttributes = [.font: small] }
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        let edge = UINavigationBarAppearance()
        edge.configureWithTransparentBackground()
        edge.largeTitleTextAttributes = nav.largeTitleTextAttributes
        edge.titleTextAttributes = nav.titleTextAttributes
        UINavigationBar.appearance().scrollEdgeAppearance = edge
        if let tabFont = UIFont(name: "DMSans-Medium", size: 10) {
            UITabBarItem.appearance().setTitleTextAttributes([.font: tabFont], for: .normal)
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(library)
                .environmentObject(player)
                .themed()
                .tint(Theme.accent)
                .onChange(of: phase) { _, p in
                    // Songs copied in through the Files app show up when you come back.
                    if p == .active {
                        Task { await library.refresh() }
                        Task { await ComputerLink.shared.connectIfSaved() }
                        // Home's "Your summary is ready" button, when one came out.
                        Recap.shared.checkDue()
                    }
                    if p == .background { player.saveState(); library.flushStats() }
                }
                .onChange(of: holdAwake, initial: true) { _, on in
                    UIApplication.shared.isIdleTimerDisabled = on
                }
                .onOpenURL { url in
                    if url.scheme?.lowercased() == "dbmusic" {
                        ComputerLink.shared.handle(url: url)   // QR code on the computer
                    } else {
                        Task { await library.importFiles([url]) }
                    }
                }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var lib: Library
    @ObservedObject private var link = ComputerLink.shared
    @ObservedObject private var recap = Recap.shared
    @State private var splash = true
    @State private var selected = 0
    @State private var paths: [[ArtistRoute]] = Array(repeating: [], count: 5)

    var body: some View {
        ZStack {
            TabView(selection: $selected) {
                tab(0, HomeView(), "Home", Image(systemName: "house.fill"))
                tab(1, SongsView(), "Songs", Image(systemName: "music.note"))
                tab(2, AlbumsView(), "Albums", Image(systemName: "opticaldisc.fill"))
                tab(3, PlaylistsView(), "Playlists", Image(systemName: "music.note.list"))
                tab(4, FavoritesView(), "Favorites", Image.starAz)
            }
            // Artist name tapped in the big player: push that artist's page on the open tab.
            .onChange(of: player.openArtist) { _, name in
                guard let name else { return }
                player.openArtist = nil
                guard lib.artists.contains(where: { $0.name == name }) else { return }
                if paths[selected].last != ArtistRoute(name: name) { paths[selected].append(ArtistRoute(name: name)) }
            }
            // Only animate the mini bar appearing/disappearing — animating every song change
            // re-animated every visible list row and caused the stutter on track change.
            .animation(.spring(response: 0.35), value: player.current == nil)

            if player.showFull {
                FullPlayerView()
                    .transition(.move(edge: .bottom))
                    .zIndex(2)
            }

            if let msg = lib.toast {
                VStack {
                    ToastView(text: msg).padding(.top, 8)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(3)
                .allowsHitTesting(false)
            }

            if splash {
                SplashView { splash = false }
                    .zIndex(10)
            }
        }
        .fullScreenCover(item: $recap.showing) { k in
            Group {
                switch k {
                case .month(let m): MonthRecapView(month: m)
                case .year(let y): YearStoryView(year: y)
                }
            }
            .environmentObject(lib)
            .environmentObject(player)
            .themed()
        }
        .onAppear { Recap.shared.schedule(); Recap.shared.checkDue() }
        .sheet(isPresented: $link.openPage) {
            NavigationStack {
                ComputerView()
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { link.openPage = false } } }
            }
            .environmentObject(lib)
            .environmentObject(player)
            .themed()
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.88), value: player.showFull)
        .animation(.spring(response: 0.35), value: lib.toast)
        .onChange(of: lib.toast) { _, v in
            guard let v else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                if lib.toast == v { lib.toast = nil }
            }
        }
    }

    private func tab<V: View>(_ i: Int, _ v: V, _ title: String, _ icon: Image) -> some View {
        NavigationStack(path: $paths[i]) {
            v.navigationDestination(for: ArtistRoute.self) { r in ArtistRouteView(name: r.name) }
        }
            .safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayer() }
            .tabItem { Label { Text(title) } icon: { icon } }
            .tag(i)
    }
}

/// An artist page opened by name (from the big player).
struct ArtistRoute: Hashable { let name: String }

struct ArtistRouteView: View {
    @EnvironmentObject var lib: Library
    let name: String
    var body: some View {
        if let a = lib.artists.first(where: { $0.name == name }) {
            ArtistDetailView(artist: a)
        } else {
            ContentUnavailableView("Artist not found", systemImage: "music.mic")
        }
    }
}

extension Image {
    /// The desktop 8-point star as a template image (for the tab bar).
    @MainActor static var starAz: Image { Image(uiImage: StarAzImage.ui) }
}

@MainActor
enum StarAzImage {
    static let ui: UIImage = {
        let r = ImageRenderer(content: StarAz().fill(Color.black).frame(width: 24, height: 24))
        r.scale = 3
        return (r.uiImage ?? UIImage()).withRenderingMode(.alwaysTemplate)
    }()
}
