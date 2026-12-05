import SwiftUI

@main
struct DotBaseApp: App {
    @StateObject private var library = Library.shared
    @StateObject private var player = Player.shared
    @Environment(\.scenePhase) private var phase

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

    var body: some View {
        ZStack {
            TabView {
                tab(SongsView(), "Songs", "music.note")
                tab(AlbumsView(), "Albums", "square.stack.fill")
                tab(ArtistsView(), "Artists", "music.mic")
                tab(PlaylistsView(), "Playlists", "music.note.list")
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
