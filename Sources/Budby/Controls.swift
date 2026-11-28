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
        .help(L("Закрити"))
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

// MARK: - Дизайн-система Budby

/// Спільні розміри: усі заокруглення — концентричні з карткою панелі.
enum Design {
    static let cardRadius: CGFloat = 32
    /// Відступ вмісту від країв картки.
    static let inset: CGFloat = 22
    /// Радіус блоків на всю ширину вмісту: паралельний краю картки (32 − 22).
    static let blockRadius: CGFloat = cardRadius - inset
    static let mint = Color(red: 0.45, green: 0.95, blue: 0.9)
    static let heart = Color(red: 1, green: 0.4, blue: 0.55)
}

/// Кнопка без рамки: натискається вся її площа (а не лише непрозорі пікселі тексту чи іконки).
struct BudbyPlainButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.white.opacity(0.001))
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.55 : 1)
    }
}

extension ButtonStyle where Self == BudbyPlainButtonStyle {
    static var budby: BudbyPlainButtonStyle { BudbyPlainButtonStyle() }
}

/// Текстова дія (другорядна): однаковий шрифт, колір і зона натискання.
struct TextAction: View {
    let title: String
    var tint: Color = .secondary
    let action: () -> Void
    init(_ title: String, tint: Color = .secondary, action: @escaping () -> Void) {
        self.title = title; self.tint = tint; self.action = action
    }
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(tint)
                .padding(.vertical, 5).padding(.horizontal, 2)
        }
        .buttonStyle(.budby)
    }
}

/// Кругла кнопка-іконка: вся коло натискається; glass — скляний фон.
struct IconButton: View {
    let symbol: String
    var size: CGFloat = 13
    var diameter: CGFloat = 30
    var tint: Color? = nil
    var glass = false
    var help: String = ""
    let action: () -> Void

    var body: some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.001))
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint ?? .primary)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: diameter, height: diameter)
        .glassEffect(glass ? .regular.interactive() : .identity, in: .circle)
        .contentShape(Circle())
        .onTapGesture(perform: action)
        .help(help)
    }
}

/// Обкладинка: однакова пропорція заокруглення для будь-якого розміру.
struct Artwork: View {
    let url: URL?
    var size: CGFloat
    var body: some View {
        AsyncImage(url: url) { $0.resizable().aspectRatio(contentMode: .fill) } placeholder: {
            ZStack {
                Color.white.opacity(0.07)
                Image(systemName: "music.note").font(.system(size: size * 0.36)).foregroundStyle(.tertiary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
    }
}

/// Блок на всю ширину вмісту (картки налаштувань, вибір на першому запуску): радіус паралельний краю панелі.
struct BlockBackground: ViewModifier {
    var glass = false
    func body(content: Content) -> some View {
        if glass {
            content.glassEffect(.regular.interactive(), in: .rect(cornerRadius: Design.blockRadius, style: .continuous))
        } else {
            content.background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Design.blockRadius, style: .continuous))
        }
    }
}

extension View {
    func block(glass: Bool = false) -> some View { modifier(BlockBackground(glass: glass)) }
}
