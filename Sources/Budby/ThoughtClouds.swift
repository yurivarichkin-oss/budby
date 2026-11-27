import SwiftUI

/// Хмаринки думок довкола робота: настрої для перебудови добірки.
/// Щоразу інше розташування; плавають; розчиняються повільно й не одночасно. Натискається вся хмаринка.
struct ThoughtClouds: View {
    var visible: Bool
    /// Номер показу — від нього залежить розташування (кожен показ інакший).
    var seed: Int
    /// true — повільне «туманне» зникнення; false — швидке (обрали настрій).
    var slowFade: Bool
    var pick: (MixMood) -> Void

    private struct Spot { var mood: MixMood; var pos: CGPoint; var scale: Double; var phase: Double }

    /// Розкладка: точки на еліпсі довкола голови з випадковим поворотом і зсувом, настрої в довільному порядку.
    private var layout: [Spot] {
        var rng = SeededRandom(UInt64(truncatingIfNeeded: seed &* 7919 &+ 17))
        let moods = MixMood.allCases.shuffled(using: &rng)
        // лише верхня дуга й боки — нижче рівня очей не опускаються (там обкладинка й вкладки)
        let start = Double.random(in: 0.92...1.0, using: &rng) * .pi
        let span = Double.random(in: 1.05...1.12, using: &rng) * .pi
        return moods.enumerated().map { i, m in
            let a = start + span * Double(i) / Double(moods.count - 1) + Double.random(in: -0.08...0.08, using: &rng)
            let rx = Double.random(in: 96...106, using: &rng), ry = Double.random(in: 62...72, using: &rng)
            let x = max(-104, min(104, rx * cos(a)))
            let y = max(-74, min(30, ry * sin(a)))
            return Spot(mood: m, pos: CGPoint(x: x, y: y), scale: .random(in: 0.92...1.06, using: &rng),
                        phase: .random(in: 0..<(2 * .pi), using: &rng))
        }
    }

    var body: some View {
        let spots = layout
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(Array(spots.enumerated()), id: \.element.mood) { i, s in
                    let bob = CGSize(width: 3 * sin(t * 0.8 + s.phase), height: 4 * sin(t * 1.2 + s.phase * 1.3))
                    ZStack {
                        // «думкові» кружечки від голови до хмаринки
                        ForEach(0..<2) { k in
                            Circle()
                                .fill(.white.opacity(0.5))
                                .frame(width: CGFloat(4 + k * 3), height: CGFloat(4 + k * 3))
                                .offset(x: s.pos.x * (0.42 + 0.18 * Double(k)), y: s.pos.y * (0.42 + 0.18 * Double(k)))
                        }
                        cloud(s.mood)
                            .scaleEffect(s.scale)
                            .offset(x: s.pos.x + bob.width, y: s.pos.y + bob.height)
                    }
                    .scaleEffect(visible ? 1 : (slowFade ? 0.92 : 0.5))
                    .offset(y: visible ? 0 : (slowFade ? -12 : 0))
                    .blur(radius: visible ? 0 : (slowFade ? 6 : 2))
                    .opacity(visible ? 1 : 0)
                    // поява — по черзі з пружинкою; зникнення — повільно, кожна у свій момент (як туман)
                    .animation(visible
                               ? .spring(response: 0.5, dampingFraction: 0.62).delay(Double(i) * 0.08)
                               : (slowFade ? .easeInOut(duration: 4.5).delay(Double(i) * 0.4) : .easeOut(duration: 0.3)),
                               value: visible)
                }
            }
        }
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

/// Простий детермінований генератор — однаковий seed дає однакову розкладку протягом показу.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
