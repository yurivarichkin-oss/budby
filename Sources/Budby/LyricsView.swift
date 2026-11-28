import SwiftUI

/// Текст пісні, що прокручується в такт: поточний рядок — яскравий і більший.
struct LyricsView: View {
    @ObservedObject var lyrics: Lyrics
    /// Позиція треку зараз (секунди).
    let position: () -> Double

    var body: some View {
        if lyrics.loading {
            status(L("Шукаю текст…"), progress: true)
        } else if lyrics.missing || lyrics.lines.isEmpty {
            status(L("Тексту для цього треку не знайшлося"))
        } else {
            TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
                let current = lyrics.index(at: position()) ?? -1
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(lyrics.lines) { l in
                                let d = abs(l.id - current)
                                Text(l.text.isEmpty ? "♪" : l.text)
                                    .font(.system(size: l.id == current ? 16 : 13,
                                                  weight: l.id == current ? .bold : .semibold, design: .rounded))
                                    .foregroundStyle(l.id == current ? AnyShapeStyle(.primary)
                                                     : d == 1 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .id(l.id)
                            }
                        }
                        .padding(.vertical, 60)   // щоб перший і останній рядки могли стати по центру
                    }
                    .onChange(of: current) { _, i in
                        withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) { proxy.scrollTo(i, anchor: .center) }
                    }
                    .onAppear { proxy.scrollTo(current, anchor: .center) }
                }
                .mask(LinearGradient(colors: [.clear, .black, .black, .clear], startPoint: .top, endPoint: .bottom))
                .id(lyrics.key)
            }
        }
    }

    private func status(_ text: String, progress: Bool = false) -> some View {
        VStack(spacing: 8) {
            if progress { ProgressView().controlSize(.small) }
            Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Кнопка «текст пісні» — однакова на всіх вкладках.
struct LyricsToggle: View {
    @AppStorage("showLyrics") private var show = false
    var body: some View {
        IconButton(symbol: show ? "quote.bubble.fill" : "quote.bubble", size: 13, diameter: 30,
                   tint: show ? Design.mint : .secondary, help: show ? L("Сховати текст") : L("Текст пісні")) {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { show.toggle() }
        }
    }
}
