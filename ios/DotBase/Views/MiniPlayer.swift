import SwiftUI

/// Empty room at the end of a page while the mini bar is showing, so the last row can scroll above it.
/// (The bar's safe-area inset doesn't reach lists on pushed pages, like an album.)
struct MiniSpacer: View {
    @EnvironmentObject var player: Player
    var body: some View {
        Color.clear.frame(height: player.current == nil ? 0 : 76)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets())
    }
}

/// The bar above the tab bar.
/// Tap or swipe up → full player. Swipe left → next song, swipe right → previous song.
struct MiniPlayer: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var lib: Library
    @State private var dx: CGFloat = 0
    @State private var horizontal: Bool? = nil

    var body: some View {
        if let t = player.current {
            HStack(spacing: 12) {
                ArtworkView(track: t, corner: 7)
                    .frame(width: 44, height: 44)
                    .shadow(color: Color.black.a(0.35), radius: 6, y: 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).font(.dm(14, .bold)).lineLimit(1)
                    if let d = player.remoteDevice {
                        Label(d, systemImage: "laptopcomputer")
                            .font(.dm(12.5, .semibold)).foregroundStyle(Theme.accent).lineLimit(1)
                    } else {
                        Text(t.artist).font(.dm(12.5)).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                }
                .offset(x: dx)
                .opacity(fade)
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()
                if lib.isFavorite(t.id) {
                    StarAz().fill(Theme.accent).frame(width: 16, height: 16)
                        .transition(.scale.combined(with: .opacity))
                }
                Button {
                    Haptic.tap(.medium)
                    player.toggle()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 16, weight: .bold))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(Theme.bg)
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(Theme.text))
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
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.panel.a(0.7))
                    BarGlow(track: t, playing: player.isPlaying)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            )
            .overlay(alignment: .bottom) { MiniProgress(clock: player.clock).padding(.horizontal, 14) }
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.fg.a(0.07)))
            .shadow(color: Color.black.a(0.35), radius: 14, y: 6)
            .padding(.horizontal, 8)
            .padding(.bottom, 6)
            .contentShape(Rectangle())
            .onTapGesture { open() }
            .gesture(swipe)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var fade: Double {
        let f: CGFloat = min(abs(dx) / CGFloat(180), CGFloat(0.7))
        return 1.0 - Double(f)
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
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
    private var progress: CGFloat {
        guard clock.duration > 0 else { return 0 }
        let r: Double = min(clock.time / clock.duration, 1.0)
        return CGFloat(r)
    }
    var body: some View {
        GeometryReader { g in
            Capsule()
                .fill(Theme.accent)
                .frame(width: g.size.width * progress, height: 2)
        }
        .frame(height: 2)
    }
}

/// White equaliser bars over the cover while playing (desktop .eqbars).
struct CoverEQ: View {
    @State private var on = false
    private let speeds: [Double] = [0.45, 0.65, 0.35, 0.55]
    var body: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(colors: [.clear, Color.black.a(0.55)], startPoint: .center, endPoint: .bottom)
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<4, id: \.self) { i in
                    Capsule().fill(Color.white)
                        .frame(width: 3, height: on ? 18 : 6)
                        .animation(.easeInOut(duration: speeds[i]).repeatForever(autoreverses: true).delay(Double(i) * 0.12), value: on)
                }
            }
            .padding(.bottom, 7)
        }
        .onAppear { on = true }
    }
}

/// Soft moving colour light inside the bar (desktop .player::before / ::after).
/// Small blur, rasterised once per frame, and frozen while paused or off screen.
struct BarGlow: View {
    let track: Track
    let playing: Bool
    @EnvironmentObject var player: Player
    @State private var colors: [Color] = ArtLoader.fallback
    @State private var visible = false

    var body: some View {
        GeometryReader { g in
            TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !(visible && playing && !player.showFull))) { tl in
                let p = (Foundation.sin(tl.date.timeIntervalSinceReferenceDate / 12 * Double.pi) + 1) / 2
                let x = CGFloat(p)
                ZStack {
                    Ellipse().fill(colors[0]).frame(width: 110, height: 55)
                        .offset(x: -30 + x * (g.size.width * 0.225 + 30), y: -12)
                    Ellipse().fill(colors[1]).frame(width: 100, height: 50)
                        .offset(x: g.size.width * 0.175 - x * g.size.width * 0.325, y: 15)
                }
                .frame(width: g.size.width / 2, height: g.size.height / 2)
                .blur(radius: 15)
                .drawingGroup()
                .scaleEffect(2)
                .frame(width: g.size.width, height: g.size.height)
                .opacity(0.42)
            }
        }
        .allowsHitTesting(false)
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .task(id: track.id) {
            let p = await ArtLoader.palette(for: track)
            withAnimation(.easeInOut(duration: 1.0)) { colors = p }
        }
    }
}
