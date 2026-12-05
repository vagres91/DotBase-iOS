import SwiftUI

/// The bar above the tab bar.
/// Tap or swipe up → full player. Swipe left → next song, swipe right → previous song.
struct MiniPlayer: View {
    @EnvironmentObject var player: Player
    @State private var dx: CGFloat = 0
    @State private var horizontal: Bool? = nil

    var body: some View {
        if let t = player.current {
            HStack(spacing: 12) {
                ArtworkView(track: t, corner: 7)
                    .frame(width: 44, height: 44)
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(t.artist).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                }
                .offset(x: dx)
                .opacity(1 - min(abs(dx) / 180, 0.7))
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()
                Button {
                    Haptic.tap(.medium)
                    player.toggle()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 22))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 44, height: 44)
                }
                Button {
                    Haptic.tap()
                    player.next()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 18))
                        .frame(width: 40, height: 44)
                }
            }
            .buttonStyle(PressScale())
            .foregroundStyle(Theme.text)
            .padding(.leading, 8)
            .padding(.trailing, 4)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.panel.opacity(0.55) as Color))
            )
            .overlay(alignment: .bottom) { MiniProgress(clock: player.clock).padding(.horizontal, 14) }
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.07)))
            .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
            .padding(.horizontal, 8)
            .padding(.bottom, 6)
            .contentShape(Rectangle())
            .onTapGesture { open() }
            .gesture(swipe)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { v in
                if horizontal == nil { horizontal = abs(v.translation.width) > abs(v.translation.height) }
                if horizontal == true { dx = v.translation.width }
            }
            .onEnded { v in
                defer { horizontal = nil }
                if horizontal == true {
                    let w = v.predictedEndTranslation.width
                    if w < -70 {
                        slide(out: -260) { player.next() }
                    } else if w > 70 {
                        slide(out: 260) { player.previous(force: true) }
                    } else {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { dx = 0 }
                    }
                } else if v.translation.height < -30 || v.predictedEndTranslation.height < -80 {
                    open()
                }
            }
    }

    /// Old title slides out, new title slides in from the other side.
    private func slide(out: CGFloat, change: @escaping () -> Void) {
        Haptic.tap(.medium)
        withAnimation(.easeIn(duration: 0.12)) { dx = out }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            change()
            dx = -out
            withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) { dx = 0 }
        }
    }

    private func open() {
        Haptic.tap()
        withAnimation(.spring(response: 0.4, dampingFraction: 0.88)) { player.showFull = true }
    }
}

private struct MiniProgress: View {
    @ObservedObject var clock: Clock
    var body: some View {
        GeometryReader { g in
            Capsule()
                .fill(Theme.accent)
                .frame(width: g.size.width * (clock.duration > 0 ? min(clock.time / clock.duration, 1) : 0), height: 2)
        }
        .frame(height: 2)
    }
}
