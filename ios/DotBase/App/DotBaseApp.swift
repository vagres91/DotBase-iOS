import SwiftUI

@main
struct DotBaseApp: App {
    @StateObject private var library = Library.shared
    @StateObject private var player = Player.shared
    @Environment(\.scenePhase) private var phase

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
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .onChange(of: phase) { _, p in
                    // Songs copied in through the Files app show up when you come back.
                    if p == .active { Task { await library.refresh() } }
                    if p == .background { player.saveState() }
                }
                .onOpenURL { url in Task { await library.importFiles([url]) } }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var lib: Library
    @State private var splash = true

    var body: some View {
        ZStack {
            TabView {
                tab(SongsView(), "Songs", "music.note")
                tab(AlbumsView(), "Albums", "square.stack.fill")
                tab(ArtistsView(), "Artists", "music.mic")
                tab(PlaylistsView(), "Playlists", "music.note.list")
                tab(FavoritesView(), "Favorites", "star.fill")
            }
            .animation(.spring(response: 0.35), value: player.current?.id)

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
        .animation(.spring(response: 0.4, dampingFraction: 0.88), value: player.showFull)
        .animation(.spring(response: 0.35), value: lib.toast)
        .onChange(of: lib.toast) { _, v in
            guard let v else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                if lib.toast == v { lib.toast = nil }
            }
        }
    }

    private func tab<V: View>(_ v: V, _ title: String, _ icon: String) -> some View {
        NavigationStack { v }
            .safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayer() }
            .tabItem { Label(title, systemImage: icon) }
    }
}
