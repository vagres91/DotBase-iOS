import SwiftUI

/// "Sort" button: a small pill that opens the list of orders, like the desktop's Sort menu.
/// It sits next to Play all / Shuffle (song pages) or under the title (Albums, Playlists).
struct SortMenu: View {
    let page: SortPage
    @Binding var raw: String

    private var choice: SortChoice { SortChoice(raw: raw, page: page) }

    var body: some View {
        Menu {
            Picker("Sort By", selection: Binding(
                get: { choice.key },
                set: { k in withAnimation(.snappy) { raw = SortChoice(key: k, ascending: k.startsAscending).raw } }
            )) {
                ForEach(page.keys) { Text($0.label(on: page)).tag($0) }
            }
            Picker("Direction", selection: Binding(
                get: { choice.ascending },
                set: { up in withAnimation(.snappy) { raw = SortChoice(key: choice.key, ascending: up).raw } }
            )) {
                let d = choice.key.directions()
                Text(d.asc).tag(true)
                Text(d.desc).tag(false)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.arrow.down").font(.system(size: 12, weight: .bold))
                Text(choice.key.short(on: page))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .font(.dm(14, .bold))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.line2, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Sort by \(choice.key.label(on: page))")
        .onChange(of: raw) { _, _ in Haptic.tap() }
    }
}
