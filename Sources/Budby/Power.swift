import Foundation

/// Сцена на кульмінації (коли розумна гучність підсилює).
enum ClimaxStyle {
    case fire    // енергійне, рок, реп (не сумне): вогняні очі й полум'я позаду
    case neon    // поп, R&B, електроніка: окуляри, промені світла згори, відблиски на скельцях
    case savor   // лірика, сум, спокій: підборіддя вгору, очі заплющені, повільно смакує
}

/// Стан «живлення» робота: пробудження під час запуску й вимкнення перед виходом.
enum PowerPhase: Equatable {
    case booting(start: Double)
    case on
    case shuttingDown(start: Double)
}

/// Що робить обличчя під час запуску/вимкнення. Накладається поверх звичайного стану.
struct PowerPose {
    var eyeSX: Double = 1                       // ширина очей (лінія-сканер ширша за очі)
    var leftOpen: Double = 1, rightOpen: Double = 1   // наскільки відкрите кожне око (0 — лінія)
    var eyeAlpha: Double = 1
    var visorAlpha: Double = 1                  // відблиск і обідок візора («увімкнений екран»)
    var visorGlow: Double = 0                   // підсвітка візора зсередини
    var scanY: Double = 0, scanAlpha: Double = 0     // лінія-сканер: позиція (-1 верх … 1 низ) і видимість
    var dot: Double = 0                         // індикатор живлення посередині
    var hueMix: Double = 0                      // 0…1 — колір очей «самоперевірки»
    var lookX: Double = 0, lookY: Double = 0
    var lid: Double = 0, smile: Double = 0
    var dy: Double = 0, tilt: Double = 0        // рух голови (частка висоти; градуси)
    var bubble: Double = 0
    var mute: Double = 0                        // 0…1 — приглушити все «живе» (кивки, погляд, кліпання)

    static func lerp(_ a: Self, _ b: Self, _ k: Double) -> Self {
        func l(_ x: Double, _ y: Double) -> Double { x + (y - x) * k }
        return Self(eyeSX: l(a.eyeSX, b.eyeSX), leftOpen: l(a.leftOpen, b.leftOpen), rightOpen: l(a.rightOpen, b.rightOpen),
                    eyeAlpha: l(a.eyeAlpha, b.eyeAlpha), visorAlpha: l(a.visorAlpha, b.visorAlpha),
                    visorGlow: l(a.visorGlow, b.visorGlow), scanY: l(a.scanY, b.scanY), scanAlpha: l(a.scanAlpha, b.scanAlpha),
                    dot: l(a.dot, b.dot), hueMix: l(a.hueMix, b.hueMix), lookX: l(a.lookX, b.lookX), lookY: l(a.lookY, b.lookY),
                    lid: l(a.lid, b.lid), smile: l(a.smile, b.smile), dy: l(a.dy, b.dy), tilt: l(a.tilt, b.tilt),
                    bubble: l(a.bubble, b.bubble), mute: l(a.mute, b.mute))
    }

    /// Поза з усім вимкненим (темний візор) — від неї стартує запуск і нею закінчується вимкнення.
    private static func dark(dot: Double = 0, visor: Double = 0.2) -> PowerPose {
        PowerPose(leftOpen: 0, rightOpen: 0, eyeAlpha: 0, visorAlpha: visor, dot: dot, mute: 1)
    }

    /// Лінія-сканер замість очей.
    private static func line(width: Double, alpha: Double = 1, visor: Double = 0.5, glow: Double = 0,
                             scanY: Double = 0, scan: Double = 0) -> PowerPose {
        PowerPose(eyeSX: width, leftOpen: 0, rightOpen: 0, eyeAlpha: alpha, visorAlpha: visor, visorGlow: glow,
                  scanY: scanY, scanAlpha: scan, mute: 1)
    }

    // MARK: - Запуск

    static let bootDuration = 5.1
    private static let bootKeys: [(Double, PowerPose)] = [
        // 1. темрява, індикатор живлення пульсує (пульс — нижче, у boot())
        (0.0, dark()),
        (0.2, dark(dot: 1)),
        (1.0, dark(dot: 1, visor: 0.3)),
        // 2. точка розтягується в лінію
        (1.05, line(width: 0.08, visor: 0.3)),
        (1.4, line(width: 1.3, visor: 0.5)),
        // 3. сканер пробігає по візору згори донизу й повертається в центр, візор підсвічується
        (1.5, line(width: 1.3, alpha: 0.3, visor: 0.6, glow: 0.3, scanY: -1, scan: 1)),
        (1.8, line(width: 1.3, alpha: 0.3, visor: 0.8, glow: 0.5, scanY: 1, scan: 1)),
        (2.0, line(width: 1.3, alpha: 0.6, visor: 1, glow: 0.3, scanY: 0, scan: 0.6)),
        (2.1, line(width: 1.3, visor: 1, glow: 0.15)),
        // 4. очі відкриваються по одному, з «пружинкою»
        (2.25, PowerPose(eyeSX: 1.05, leftOpen: 1.2, rightOpen: 0, mute: 1)),
        (2.38, PowerPose(leftOpen: 1, rightOpen: 0, mute: 1)),
        (2.5, PowerPose(rightOpen: 1.2, mute: 1)),
        (2.62, PowerPose(mute: 1)),
        // 5. калібрування: вліво, вправо, вгору; колір пробігає веселкою
        (2.95, PowerPose(hueMix: 1, lookX: -0.9, mute: 1)),
        (3.3, PowerPose(hueMix: 1, lookX: 0.9, mute: 1)),
        (3.55, PowerPose(hueMix: 1, lookY: -0.7, mute: 1)),
        (3.75, PowerPose(mute: 1)),
        // 6. «фокусування»: примружився — розплющився
        (3.9, PowerPose(lid: 0.45, mute: 1)),
        (4.05, PowerPose(mute: 1)),
        // 7. двічі кліпнув
        (4.12, PowerPose(lid: 0.95, mute: 1)),
        (4.2, PowerPose(mute: 1)),
        (4.28, PowerPose(lid: 0.95, mute: 1)),
        (4.36, PowerPose(mute: 1)),
        // 8. «привіт!» з радісним підскоком
        (4.5, PowerPose(smile: 0.85, dy: -0.07, bubble: 1, mute: 1)),
        (4.65, PowerPose(smile: 0.85, bubble: 1, mute: 1)),
        (4.85, PowerPose(smile: 0.85, bubble: 1, mute: 0.8)),
        (5.1, PowerPose()),
    ]

    static func boot(_ tau: Double) -> PowerPose {
        var p = interpolate(bootKeys, tau)
        // індикатор пульсує тричі, як серцебиття
        if tau > 0.2, tau < 1.0 { p.dot *= 0.25 + 0.75 * pow(0.5 + 0.5 * cos(2 * .pi * (tau - 0.2) / (0.8 / 3)), 2) }
        // лінія мерехтить, як лампа, що розігрівається
        if tau > 1.05, tau < 1.5 { p.eyeAlpha *= sin(tau * 90) > -0.4 ? 1 : 0.25 }
        return p
    }

    // MARK: - Вимкнення

    static let shutdownDuration = 3.5
    private static let shutdownKeys: [(Double, PowerPose)] = [
        (0.0, PowerPose(mute: 1)),
        // 1. «бувай!» — помахав головою
        (0.25, PowerPose(smile: 0.85, tilt: 8, bubble: 1, mute: 1)),
        (0.5, PowerPose(smile: 0.85, tilt: -8, bubble: 1, mute: 1)),
        (0.75, PowerPose(smile: 0.85, tilt: 6, bubble: 1, mute: 1)),
        (1.0, PowerPose(smile: 0.85, bubble: 1, mute: 1)),
        // 2. сонно опускає голову, повіки важчають
        (1.35, PowerPose(lid: 0.5, dy: 0.04, mute: 1)),
        (1.8, PowerPose(lookY: 0.3, lid: 0.65, dy: 0.06, mute: 1)),
        // 3. очі закриваються по одному
        (2.0, PowerPose(leftOpen: 0, lid: 0.3, dy: 0.06, mute: 1)),
        (2.2, PowerPose(leftOpen: 0, rightOpen: 0, dy: 0.05, mute: 1)),
        // 4. лінії розтягуються, як кінескоп, і стискаються в точку
        (2.4, PowerPose(eyeSX: 1.3, leftOpen: 0, rightOpen: 0, visorAlpha: 0.9, visorGlow: 0.3, dy: 0.03, mute: 1)),
        (2.65, PowerPose(eyeSX: 0.06, leftOpen: 0, rightOpen: 0, visorAlpha: 0.7, visorGlow: 0.1, mute: 1)),
        (2.72, PowerPose(eyeSX: 0.06, leftOpen: 0, rightOpen: 0, eyeAlpha: 0, visorAlpha: 0.6, dot: 1, mute: 1)),
        // 5. точка поволі згасає
        (3.4, dark(visor: 0.2)),
        (3.5, dark(visor: 0.2)),
    ]

    static func shutdown(_ tau: Double) -> PowerPose { interpolate(shutdownKeys, tau) }

    private static func interpolate(_ k: [(Double, PowerPose)], _ tau: Double) -> PowerPose {
        guard tau > k[0].0 else { return k[0].1 }
        guard tau < k.last!.0 else { return k.last!.1 }
        var i = 0
        while i + 1 < k.count && k[i + 1].0 <= tau { i += 1 }
        let (t0, a) = k[i], (t1, b) = k[i + 1]
        return lerp(a, b, GrooveMotion.smooth((tau - t0) / (t1 - t0)))
    }
}
