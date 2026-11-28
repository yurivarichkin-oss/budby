import SwiftUI

/// Одне око: «пігулка», яку обрізають повіки (сум/сон) і дуга знизу (усмішка).
/// Усі параметри анімуються — тому настрої плавно перетікають один в один.
struct EyeShape: Shape {
    var smile: CGFloat
    var droop: CGFloat
    var lid: CGFloat
    var outerIsLeft: Bool
    /// Злість: внутрішні кутики опускаються (насуплені «брови»).
    var anger: CGFloat = 0

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(smile, AnimatablePair(droop, lid)) }
        set { smile = newValue.first; droop = newValue.second.first; lid = newValue.second.second }
    }

    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        var eye = Path(roundedRect: r, cornerRadius: min(w, h) / 2)

        // Повіка: прибираємо все над лінією від внутрішнього краю до зовнішнього.
        let innerY = r.minY + (lid * 0.5 + anger * 0.6) * h
        let outerY = r.minY + (lid * 0.5 + droop * 0.55) * h
        if innerY > r.minY + 0.01 || outerY > r.minY + 0.01 || anger > 0.01 {
            let (innerX, outerX) = outerIsLeft ? (r.maxX, r.minX) : (r.minX, r.maxX)
            func y(at x: CGFloat) -> CGFloat { innerY + (outerY - innerY) * (x - innerX) / (outerX - innerX) }
            let x0 = r.minX - w, x1 = r.maxX + w
            var cut = Path()
            cut.move(to: CGPoint(x: x0, y: y(at: x0)))
            cut.addLine(to: CGPoint(x: x1, y: y(at: x1)))
            cut.addLine(to: CGPoint(x: x1, y: r.minY - h))
            cut.addLine(to: CGPoint(x: x0, y: r.minY - h))
            cut.closeSubpath()
            eye = eye.subtracting(cut)
        }

        // Усмішка: вирізаємо знизу еліпс — низ ока стає дугою «^».
        if smile > 0.01 {
            let ell = CGRect(x: r.minX - w * 0.35, y: r.maxY - smile * h * 0.6,
                             width: w * 1.7, height: h * 1.3)
            eye = eye.subtracting(Path(ellipseIn: ell))
        }
        return eye
    }
}

/// Обличчя-візор з двома очима. compact — крихітна версія для трею.
struct FaceView: View {
    @ObservedObject var face: FaceModel
    var compact = false

    var body: some View {
        // у треї: 30 кадрів/с, коли щось рухається; спокійний робот — без покадрового малювання
        TimelineView(.animation(minimumInterval: compact ? 1 / 30 : nil, paused: compact && !face.lively)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            GeometryReader { geo in
                content(t: t, size: geo.size)
            }
        }
    }

    private func content(t: Double, size: CGSize) -> some View {
        let W = size.width, H = size.height
        let st = face.mood.style
        let pose = face.pose(at: t)
        let pp = face.powerPose(at: t)
        let live = 1 - pp.mute   // під час запуску/вимкнення «живі» рухи вимкнені
        let hype = face.climax   // кульмінація: сміливіші рухи, яскравіші очі
        let groove = face.groove * (1 - pose.mute) * live * (1 + 0.35 * hype)
        let level = face.level
        let g = GrooveMotion.at(phase: face.beatPhase(at: t), t: t, level: level, energy: face.energy,
                                seed: face.trackSeed, kind: face.genreKind)
        // м'який «поштовх» на справжньому сильному ударі: плавно наростає й спадає (~70 мс до піку)
        let x = (t - face.punchTime) / 0.07
        let punch = x > 0 && x < 8 ? face.punch * x * exp(1 - x) : 0
        let nod = groove * (g.nod + 0.15 * punch)
        let breathe = sin(t * (face.mood == .sleepy ? 0.9 : 1.6))
        // підспівує: очі «дихають» із гучністю голосу, на початку рядка — легкий підйом голови
        let sing = face.singing * live
        let singPulse = 1 + sing * (0.12 * level - 0.04)
        let lineLift = sing * exp(-max(0, t - face.lineStart) / 0.25)

        let eyeH = H * 0.58 * st.scale
        let eyeW = eyeH * 0.6
        let gap = W * (compact ? 0.14 : 0.16)
        var glow = pp.hueMix > 0.001
            ? Self.mix(st.color, Color(hue: (t * 1.3).truncatingRemainder(dividingBy: 1), saturation: 0.55, brightness: 1), pp.hueMix)
            : st.color
        // злість — очі наливаються червоним
        if pose.anger > 0.01 { glow = Self.mix(glow, Color(red: 1, green: 0.22, blue: 0.18), min(1, pose.anger * 1.1)) }
        // курсор: уважність змішує звичний погляд із поглядом на курсор
        let att = compact ? 0 : face.attention
        let sus = compact ? 0 : face.suspicion
        let idleLook = CGSize(width: face.look.width * (1 - att) + face.cursorLook.width * att * 1.15,
                              height: face.look.height * (1 - att) + face.cursorLook.height * att)
        let lookX = (idleLook.width + groove * g.lookX + pose.lookX) * live + pp.lookX
        let lookY = (idleLook.height + pose.lookY) * live + pp.lookY

        return ZStack {
            // візор
            Capsule(style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.13), Color(white: 0.03)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.05)],
                                                     startPoint: .top, endPoint: .bottom),
                                      lineWidth: compact ? 0.6 : 1.2)
                        .opacity(pp.visorAlpha)
                )
                // легкий відблиск зверху — «скло» візора
                .overlay(alignment: .top) {
                    Capsule(style: .continuous)
                        .fill(LinearGradient(colors: [.white.opacity(0.14), .clear],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(width: W * 0.8, height: H * 0.35)
                        .padding(.top, H * 0.05)
                        .opacity(pp.visorAlpha)
                }

            // підсвітка візора зсередини (під час запуску)
            if pp.visorGlow > 0.01 {
                Capsule(style: .continuous)
                    .fill(RadialGradient(colors: [glow.opacity(0.35), .clear], center: .center,
                                         startRadius: 0, endRadius: W * 0.5))
                    .opacity(pp.visorGlow)
            }
            // лінія-сканер
            if pp.scanAlpha > 0.01 {
                Capsule()
                    .fill(glow)
                    .frame(width: W * 0.82, height: max(1, H * 0.025))
                    .shadow(color: glow, radius: compact ? 1.5 : H * 0.06)
                    .offset(y: pp.scanY * H * 0.36)
                    .opacity(pp.scanAlpha)
            }
            // індикатор живлення
            if pp.dot > 0.01 {
                Circle()
                    .fill(glow)
                    .frame(width: H * 0.09, height: H * 0.09)
                    .shadow(color: glow, radius: compact ? 1.5 : H * 0.08)
                    .opacity(pp.dot)
            }

            HStack(spacing: gap) {
                // підозра: обидва ока мружаться, а одне — сильніше
                // pose.peek — ліве око підглядає крізь сон
                eye(outerIsLeft: true, st: st, pose: pose, power: pp,
                    extraLid: groove * g.lid + sus * 0.55 - pose.peek * 0.75 + face.drowsy * 0.65)
                    .scaleEffect(x: 1, y: 0.05 + 0.95 * pp.leftOpen)
                eye(outerIsLeft: false, st: st, pose: pose, power: pp,
                    extraLid: groove * g.lid + sus * 0.3 + face.drowsy * 0.65)
                    .scaleEffect(x: 1, y: 0.05 + 0.95 * pp.rightOpen)
            }
            .frame(width: eyeW * 2 + gap, height: eyeH)
            .foregroundStyle(glow)
            // сяйво — лише у великій панелі (у треї на 18 pt його не видно, а малювати найдорожче)
            .shadow(color: glow.opacity(compact ? 0 : min(1, 0.75 + 0.25 * level + 0.3 * punch)), radius: compact ? 0 : H * (0.06 + 0.04 * level + 0.03 * punch))
            .shadow(color: glow.opacity(compact ? 0 : min(1, 0.35 + 0.4 * level + 0.3 * hype)), radius: compact ? 0 : H * (0.14 + 0.12 * level + 0.1 * hype))
            .scaleEffect((1 + 0.04 * level + 0.07 * hype) * pose.scale)
            .scaleEffect(x: 1, y: face.blink && live > 0.5 ? 0.08 : 1)
            .scaleEffect(x: pp.eyeSX, y: singPulse)
            .opacity(pp.eyeAlpha)
            .offset(x: lookX * W * 0.09 + groove * g.dx * W * 0.03,
                    y: lookY * H * 0.08 + st.lift * H * live + nod * H * 0.045 + breathe * H * 0.012 * live)
            .animation(.spring(response: 0.45, dampingFraction: 0.62), value: face.mood)

            if face.mood == .sleepy && !compact && live > 0.99 {
                Zzz(t: t).offset(x: W * 0.36, y: -H * 0.42)
            }
        }
        .frame(width: W, height: H)
        // «присідання» на ударі
        .scaleEffect(x: 1 + 0.03 * groove * g.squash, y: 1 - 0.05 * groove * g.squash, anchor: .bottom)
        // вперед-назад: голова наближається й нахиляється «носом» у перспективі
        .scaleEffect(1 + 0.04 * groove * g.depth)
        .rotation3DEffect(.degrees(-groove * g.depth * 8), axis: (x: 1, y: 0, z: 0),
                          anchor: .center, perspective: 0.5)
        .rotationEffect(.degrees(groove * g.tilt * (compact ? 5 : 7) + (pose.tilt + pp.tilt) * (compact ? 0.6 : 1)
                                 + face.cursorLook.width * (att * 3 + sus * 5)))   // ледь повертає голову до курсора
        .offset(x: groove * g.dx * (compact ? 0.8 : W * 0.025) + pose.dx * W,
                y: nod * (compact ? 0.9 : H * 0.035) + groove * g.depth * (compact ? 0.4 : H * 0.015)
                    + (pose.dy + pp.dy) * (compact ? H * 0.5 : H) - lineLift * H * 0.025)
        .overlay(alignment: .topLeading) {
            // «♪», що спливають, коли підспівує
            if !compact && sing > 0.05 { SingNotes(t: t, amount: sing).offset(x: W * 0.06, y: -H * 0.05) }
        }
        .overlay(alignment: .top) {
            // бульбашка — завжди в межах панелі (над правим оком, не вище за край), контрастна на будь-якому фоні
            let alpha = pp.bubble > 0.01 ? pp.bubble : pose.bubble
            if !compact, alpha > 0.01, let text = face.bubbleText() {
                Text(text)
                    .lineLimit(2)
                    .frame(maxWidth: 160)
                    .fixedSize(horizontal: false, vertical: true)
                    .speechBubble()
                    .scaleEffect(0.6 + 0.4 * alpha)
                    .opacity(alpha)
                    .offset(x: W * 0.2, y: -H * 0.12)
            }
        }
    }

    private func eye(outerIsLeft: Bool, st: EyeStyle, pose: Pose, power: PowerPose, extraLid: Double) -> some View {
        let live = 1 - power.mute
        return EyeShape(smile: min(1, st.smile * live + pose.smile + power.smile),
                        droop: min(1, st.droop * live + pose.droop),
                        lid: max(0, min(0.95, (st.lid + extraLid) * live + pose.lid + power.lid)),
                        outerIsLeft: outerIsLeft,
                        anger: pose.anger)
    }

    /// Змішування двох кольорів (для «самоперевірки» під час запуску).
    static func mix(_ a: Color, _ b: Color, _ k: Double) -> Color {
        let env = EnvironmentValues()
        let x = a.resolve(in: env), y = b.resolve(in: env)
        let f = Float(min(max(k, 0), 1))
        return Color(red: Double(x.red + (y.red - x.red) * f),
                     green: Double(x.green + (y.green - x.green) * f),
                     blue: Double(x.blue + (y.blue - x.blue) * f))
    }
}

/// Маленькі «♪», що спливають від робота, поки він підспівує.
struct SingNotes: View {
    let t: Double
    let amount: Double
    var body: some View {
        ZStack {
            ForEach(0..<3) { k in
                let p = (t / 2.6 + Double(k) / 3).truncatingRemainder(dividingBy: 1)
                Text(k == 1 ? "♫" : "♪")
                    .font(.system(size: 12 + 4 * p, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.85 * sin(.pi * p) * amount))
                    .offset(x: -14 * p + 6 * sin(t * 2 + Double(k)), y: -26 * p)
            }
        }
        .allowsHitTesting(false)
    }
}

/// «z z z», що спливають над сонним роботом.
private struct Zzz: View {
    let t: Double
    var body: some View {
        ZStack {
            ForEach(0..<3) { i in
                let p = (t / 2.4 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                Text("z")
                    .font(.system(size: 10 + 6 * p, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.8 * (1 - p)))
                    .offset(x: 10 * p, y: -26 * p)
            }
        }
    }
}
