import SwiftUI

/// 🔥 Язики полум'я позаду голови: мерехтять, танцюють, здіймаються вгору.
struct FireBackdrop: View {
    var intensity: Double   // 0…1
    var t: Double

    var body: some View {
        Canvas { ctx, size in
            ctx.addFilter(.blur(radius: size.height * 0.02))
            ctx.blendMode = .plusLighter
            let base = size.height * 0.62
            // два шари: зовнішній червоно-помаранчевий і внутрішній жовтий
            for layer in 0..<2 {
                let count = layer == 0 ? 11 : 8
                for i in 0..<count {
                    let u = Double(i) / Double(count - 1) - 0.5
                    let seed = Double(i * 7 + layer * 31)
                    let flicker = 0.55 + 0.45 * noise(t * 2.6 + seed)
                    let edge = 1 - 0.55 * abs(u) * 2            // по краях нижче
                    let h = size.height * (layer == 0 ? 0.92 : 0.62) * flicker * edge * intensity
                    let w = size.width * (layer == 0 ? 0.13 : 0.09)
                    let x = size.width / 2 + u * size.width * (layer == 0 ? 0.92 : 0.7)
                    let sway = sin(t * 3.1 + seed) * w * 0.6
                    var p = Path()
                    p.move(to: CGPoint(x: x - w / 2, y: base))
                    p.addQuadCurve(to: CGPoint(x: x + sway, y: base - h),
                                   control: CGPoint(x: x - w * 0.7, y: base - h * 0.45))
                    p.addQuadCurve(to: CGPoint(x: x + w / 2, y: base),
                                   control: CGPoint(x: x + w * 0.7 + sway * 0.3, y: base - h * 0.4))
                    p.closeSubpath()
                    let colors: [Color] = layer == 0
                        ? [Color(red: 1, green: 0.45, blue: 0.1).opacity(0.95), Color(red: 1, green: 0.15, blue: 0.05).opacity(0.0)]
                        : [Color(red: 1, green: 0.92, blue: 0.5), Color(red: 1, green: 0.55, blue: 0.1).opacity(0.0)]
                    ctx.fill(p, with: .linearGradient(Gradient(colors: colors),
                                                      startPoint: CGPoint(x: x, y: base),
                                                      endPoint: CGPoint(x: x, y: base - h)))
                }
            }
        }
        .opacity(min(1, intensity * 1.5))
        .allowsHitTesting(false)
    }

    private func noise(_ x: Double) -> Double { GrooveMotion.noise(x, 41) }
}

/// 😎 Промені кольорового світла згори, що падають на робота.
struct LightBeams: View {
    var intensity: Double
    var t: Double

    var body: some View {
        Canvas { ctx, size in
            ctx.addFilter(.blur(radius: 6))
            ctx.blendMode = .plusLighter
            let colors: [Color] = [Color(red: 1, green: 0.25, blue: 0.75), Color(red: 0.3, green: 0.8, blue: 1),
                                   Color(red: 1, green: 0.75, blue: 0.3)]
            for i in 0..<3 {
                let top = size.width * (0.2 + 0.3 * Double(i)) + sin(t * 0.7 + Double(i) * 2) * size.width * 0.06
                let bottom = size.width * 0.5 + (Double(i) - 1) * size.width * 0.22
                let flicker = 0.55 + 0.45 * GrooveMotion.noise(t * 1.8 + Double(i) * 5, 77)
                var p = Path()
                p.move(to: CGPoint(x: top - 6, y: 0))
                p.addLine(to: CGPoint(x: top + 6, y: 0))
                p.addLine(to: CGPoint(x: bottom + size.width * 0.16, y: size.height))
                p.addLine(to: CGPoint(x: bottom - size.width * 0.16, y: size.height))
                p.closeSubpath()
                ctx.fill(p, with: .linearGradient(Gradient(colors: [colors[i].opacity(0.75 * flicker), colors[i].opacity(0.05)]),
                                                  startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            }
        }
        .opacity(intensity)
        .allowsHitTesting(false)
    }
}

/// 😎 Окуляри як в емодзі: суцільні чорні скельця «вейфарер», товста верхня планка, білий глянцевий відблиск.
struct Sunglasses: View {
    var eyeW: CGFloat, eyeH: CGFloat, gap: CGFloat
    var t: Double
    var compact: Bool

    var body: some View {
        let lensW = eyeW * 2.25, lensH = eyeH * 1.05
        let bar = max(1.2, lensH * 0.17)
        ZStack(alignment: .top) {
            HStack(spacing: gap * 0.3) {
                lens(w: lensW, h: lensH, side: 0)
                lens(w: lensW, h: lensH, side: 1)
            }
            // верхня планка через обидва скельця + короткі дужки по боках
            Capsule()
                .fill(LinearGradient(colors: [Color(white: 0.22), Color(white: 0.05)], startPoint: .top, endPoint: .bottom))
                .overlay(Capsule().strokeBorder(Color(white: 0.5).opacity(0.6), lineWidth: compact ? 0.4 : 0.8))
                .frame(width: lensW * 2 + gap * 0.3 + lensW * 0.3, height: bar)
                .offset(y: -bar * 0.15)
        }
        .shadow(color: .black.opacity(0.45), radius: compact ? 0.5 : 2, y: compact ? 0.3 : 1.5)
    }

    private func lens(w: CGFloat, h: CGFloat, side: Int) -> some View {
        // зверху майже прямо, знизу — округло (як 😎)
        let shape = UnevenRoundedRectangle(topLeadingRadius: h * 0.12, bottomLeadingRadius: h * 0.55,
                                           bottomTrailingRadius: h * 0.55, topTrailingRadius: h * 0.12,
                                           style: .continuous)
        return shape
            .fill(LinearGradient(colors: [Color(white: 0.1), Color(white: 0.02)], startPoint: .top, endPoint: .bottom))
            .overlay(alignment: .topLeading) {
                // білий глянцевий відблиск, як в емодзі
                Capsule()
                    .fill(.white.opacity(0.85))
                    .frame(width: w * 0.32, height: max(1, h * 0.11))
                    .rotationEffect(.degrees(-28))
                    .offset(x: w * 0.12, y: h * 0.3)
            }
            .overlay {
                if !compact {
                    // кольорові вогники від неонового світла — тихо, в межах скла
                    ZStack {
                        ForEach(0..<3) { k in
                            let c: Color = [Color(red: 1, green: 0.3, blue: 0.8), Color(red: 0.3, green: 0.85, blue: 1),
                                            Color(red: 1, green: 0.8, blue: 0.35)][k]
                            Circle().fill(c)
                                .frame(width: h * 0.14, height: h * 0.14)
                                .blur(radius: 1.2)
                                .offset(x: w * 0.28 * sin(t * 0.6 + Double(k * 2 + side)),
                                        y: h * 0.1 + h * 0.12 * cos(t * 0.8 + Double(k)))
                                .opacity(0.35 + 0.3 * sin(t * 2 + Double(k * 3)))
                        }
                    }
                    .frame(width: w, height: h)
                    .mask(shape)
                    .compositingGroup()
                    .blendMode(.plusLighter)
                }
            }
            // тонка світліша кромка — щоб чорні скельця читалися на темному візорі
            .overlay(shape.strokeBorder(LinearGradient(colors: [Color(white: 0.55), Color(white: 0.2)],
                                                       startPoint: .top, endPoint: .bottom),
                                        lineWidth: compact ? 0.5 : 1.1))
            .frame(width: w, height: h)
    }
}

/// 🌙 М'які світлинки, що повільно спливають, поки робот смакує момент.
struct SoftMotes: View {
    var intensity: Double
    var t: Double
    var color: Color

    var body: some View {
        Canvas { ctx, size in
            ctx.addFilter(.blur(radius: 2))
            for i in 0..<10 {
                let seed = Double(i) * 1.37
                let p = (t / 7 + seed).truncatingRemainder(dividingBy: 1)          // 0…1 — від низу до верху
                let x = size.width * (0.1 + 0.8 * GrooveMotion.hash(i, 9)) + sin(t * 0.5 + seed) * 8
                let y = size.height * (1 - p)
                let r = 2 + 2.5 * GrooveMotion.hash(i, 3)
                let a = sin(.pi * p) * intensity * 0.8
                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(color.opacity(a)))
            }
        }
        .allowsHitTesting(false)
    }
}
