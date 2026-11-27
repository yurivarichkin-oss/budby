import SwiftUI

/// Хмаринки думок довкола робота: настрої для перебудови добірки.
/// Плавають, а до голови тягнуться маленькі «думкові» кружечки. Натискається вся хмаринка.
struct ThoughtClouds: View {
    var visible: Bool
    var pick: (MixMood) -> Void

    /// Де хмаринка відносно центру обличчя (точки).
    private static let spots: [MixMood: CGPoint] = [
        .energy: CGPoint(x: -98, y: -40), .calm: CGPoint(x: 98, y: -40),
        .fun: CGPoint(x: -106, y: 36), .focus: CGPoint(x: 106, y: 36), .sad: CGPoint(x: 0, y: 90),
    ]

    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(Array(MixMood.allCases.enumerated()), id: \.element) { i, m in
                    let p = Self.spots[m]!
                    let bob = CGSize(width: 3 * sin(t * 0.9 + Double(i) * 1.7), height: 4 * sin(t * 1.3 + Double(i)))
                    ZStack {
                        // «думкові» кружечки від голови до хмаринки
                        ForEach(0..<2) { k in
                            Circle()
                                .fill(.white.opacity(0.55))
                                .frame(width: CGFloat(4 + k * 3), height: CGFloat(4 + k * 3))
                                .offset(x: p.x * (0.45 + 0.17 * Double(k)), y: p.y * (0.45 + 0.17 * Double(k)))
                        }
                        cloud(m)
                            .offset(x: p.x + bob.width, y: p.y + bob.height)
                    }
                    // з'являються по черзі, з пружинкою
                    .scaleEffect(visible ? 1 : 0.4)
                    .opacity(visible ? 1 : 0)
                    .animation(visible ? .spring(response: 0.5, dampingFraction: 0.62).delay(Double(i) * 0.07) : nil,
                               value: visible)
                }
            }
        }
        .blur(radius: visible ? 0 : 4)
        .allowsHitTesting(visible)
    }

    private func cloud(_ m: MixMood) -> some View {
        HStack(spacing: 4) {
            Text(m.emoji).font(.system(size: 13))
            Text(m.title).font(.system(size: 11, weight: .semibold, design: .rounded))
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Capsule().fill(Color.white.opacity(0.001)))
        .glassEffect(.regular.interactive(), in: .capsule)
        .contentShape(Capsule())
        .onTapGesture { pick(m) }
        .help("Перебудувати добірку: \(m.title.lowercased())")
    }
}
