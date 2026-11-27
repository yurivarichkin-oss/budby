import SwiftUI

/// Перемикач-«пігулки»: натискається вся пігулка, а не лише текст.
/// (Звичайні Button на macOS інколи ловлять клік лише по видимому тексту.)
struct PillPicker<T: Hashable>: View {
    let options: [T]
    @Binding var selection: T
    var height: CGFloat = 26
    let label: (T) -> AnyView
    @Namespace private var ns

    init(_ options: [T], selection: Binding<T>, height: CGFloat = 26, @ViewBuilder label: @escaping (T) -> some View) {
        self.options = options
        self._selection = selection
        self.height = height
        self.label = { AnyView(label($0)) }
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { o in
                let on = selection == o
                ZStack {
                    // майже прозора заливка — щоб уся пігулка була «клікабельною»
                    Capsule().fill(Color.white.opacity(0.001))
                    if on { Capsule().fill(.white.opacity(0.16)).matchedGeometryEffect(id: "pill", in: ns) }
                    label(o)
                        .font(.system(size: 11, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? .primary : .secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .contentShape(Capsule())
                .onTapGesture {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { selection = o }
                }
            }
        }
        .padding(3)
        .glassEffect(.regular, in: .capsule)
    }
}

/// Велика кругла кнопка закриття — легко влучити.
struct CloseButton: View {
    let action: () -> Void
    var body: some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.001))
            Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary)
        }
        .frame(width: 30, height: 30)
        .glassEffect(.regular.interactive(), in: .circle)
        .contentShape(Circle())
        .onTapGesture(perform: action)
        .help("Закрити")
    }
}


/// Єдиний стиль усіх бульбашок і хмаринок Budby: скло з темним відтінком, білий жирний заокруглений текст.
struct SpeechBubbleStyle: ViewModifier {
    var interactive = false
    func body(content: Content) -> some View {
        content
            .font(.system(size: 14, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 11).padding(.vertical, 6)
            .background(Capsule().fill(Color.white.opacity(0.001)))   // уся бульбашка «клікабельна»
            .glassEffect(interactive ? .regular.tint(.black.opacity(0.35)).interactive() : .regular.tint(.black.opacity(0.35)),
                         in: .capsule)
            .contentShape(Capsule())
    }
}

extension View {
    func speechBubble(interactive: Bool = false) -> some View { modifier(SpeechBubbleStyle(interactive: interactive)) }
}
