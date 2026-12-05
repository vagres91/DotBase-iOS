import SwiftUI

/// Same opening as desktop DotBase: a big dot shrinks to the centre, small dots fly out,
/// a ring draws itself, then the logo opens from the middle.
struct SplashView: View {
    var onDone: () -> Void
    @State private var shrink = false
    @State private var dots = false
    @State private var fly = false
    @State private var ring: CGFloat = 0
    @State private var reveal = false
    @State private var fade = false

    var body: some View {
        GeometryReader { g in
            let S: CGFloat = min(g.size.width, g.size.height) * 0.46
            ZStack {
                Color(hex: 0x0a0b0f)   // the opening is always dark, like desktop
                Circle()
                    .fill(Color.white)
                    .frame(width: S * 0.1276, height: S * 0.1276)
                    .scaleEffect(shrink ? 1 : 40)
                ForEach(0..<8, id: \.self) { i in
                    Circle()
                        .fill(Color.white)
                        .frame(width: S * 0.028, height: S * 0.028)
                        .offset(x: fly ? S * 0.229 : 0)
                        .opacity(dots && !fly ? 1 : 0)
                        .frame(width: S, height: S)
                        .rotationEffect(.degrees(Double(i) * 45 + 22.5))
                }
                Circle()
                    .trim(from: 0, to: ring)
                    .stroke(Color.white, style: StrokeStyle(lineWidth: S * 0.0568, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: S * 0.92, height: S * 0.92)
                    .opacity(reveal ? 0 : 1)
                Image("Logo")
                    .resizable()
                    .renderingMode(.template)
                    .foregroundStyle(Color.white)
                    .scaledToFit()
                    .frame(width: S, height: S)
                    .mask(Rectangle().frame(width: reveal ? S : 0, height: S))
                    .opacity(reveal ? 1 : 0)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .ignoresSafeArea()
        .opacity(fade ? 0 : 1)
        .task { await run() }
    }

    private func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }

    private func run() async {
        // ~1.4 s in total (was ~3.5 s).
        withAnimation(.timingCurve(0.7, 0, 0.25, 1, duration: 0.45)) { shrink = true }
        await wait(0.45)
        dots = true
        withAnimation(.timingCurve(0.2, 0.7, 0.3, 1, duration: 0.3)) { fly = true }
        await wait(0.15)
        withAnimation(.timingCurve(0.6, 0, 0.3, 1, duration: 0.3)) { ring = 1 }
        await wait(0.3)
        Haptic.tap(.soft)
        withAnimation(.timingCurve(0.5, 0, 0.2, 1, duration: 0.3)) { reveal = true }
        await wait(0.3)
        withAnimation(.easeOut(duration: 0.2)) { fade = true }
        await wait(0.2)
        onDone()
    }
}
