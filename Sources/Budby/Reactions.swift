import Foundation

/// Поза-«накладка» поверх настрою: короткі сценки на події (новий трек, пауза…).
struct Pose {
    var dy: Double = 0        // зсув голови вниз (+) / вгору (−), частка висоти
    var dx: Double = 0
    var tilt: Double = 0      // градуси
    var scale: Double = 1     // розмір очей
    var lid: Double = 0
    var smile: Double = 0
    var droop: Double = 0
    var lookX: Double = 0, lookY: Double = 0
    var mute: Double = 0      // 0…1 — наскільки приглушити кивання під музику
    var peek: Double = 0      // 0…1 — ліве око розплющується саме (підглядає крізь сон)
    var anger: Double = 0     // 0…1 — злість: насуплені очі, червоне світіння
    var bubble: Double = 0    // 0…1 — видимість бульбашки

    static func lerp(_ a: Pose, _ b: Pose, _ k: Double) -> Pose {
        func l(_ x: Double, _ y: Double) -> Double { x + (y - x) * k }
        return Pose(dy: l(a.dy, b.dy), dx: l(a.dx, b.dx), tilt: l(a.tilt, b.tilt), scale: l(a.scale, b.scale),
                    lid: l(a.lid, b.lid), smile: l(a.smile, b.smile), droop: l(a.droop, b.droop),
                    lookX: l(a.lookX, b.lookX), lookY: l(a.lookY, b.lookY), mute: l(a.mute, b.mute),
                    peek: l(a.peek, b.peek), anger: l(a.anger, b.anger), bubble: l(a.bubble, b.bubble))
    }
}

enum Reaction: CaseIterable {
    // новий трек
    case whoa, curious, hmm, yes
    // пауза
    case huh, freeze, aww
    // музика знову грає
    case yay, letsGo
    // добірка: думає → «тримай!» або «не вийшло»
    case thinking, gotIt, oops
    // курсор шалено метається через край панелі — «ти в нормі?»
    case areYouOk
    // спав, а тут курсор: прокинувся / лише підглянув одним оком
    case wakeUp, peek
    // короткий коментар до дії користувача (текст — у FaceModel.commentText); кивки не зупиняє
    case comment
    // поставили на паузу саме на кульмінації — дуже злий
    case angry
    // пізно вночі — позіхає
    case yawn

    static let newTrack: [Reaction] = [.whoa, .whoa, .curious, .hmm, .yes]
    static let paused: [Reaction] = [.huh, .freeze, .aww]
    static let resumed: [Reaction] = [.yay, .letsGo]

    var bubbleText: String? {
        switch self {
        case .whoa: "?!"
        case .curious: "👀"
        case .hmm: L("хмм…")
        case .yes: L("йес!")
        case .huh: L("е?")
        case .freeze: nil
        case .aww: L("ну от…")
        case .yay: "♪"
        case .letsGo: L("давай!")
        case .thinking: L("хмм…")
        case .gotIt: L("тримай!")
        case .oops: L("не вийшло…")
        case .areYouOk: L("ти в нормі?")
        case .wakeUp: L("а? що?")
        case .comment, .angry: nil   // текст — у FaceModel.commentText
        case .yawn: L("аааа-ххх…")
        case .peek: L("ще хвилинку…")
        }
    }

    /// Ключові кадри: (час у секундах, поза). Між ними — плавна інтерполяція.
    private var keys: [(Double, Pose)] {
        switch self {
        case .whoa:   // «Щооо!?» — підскочив, затрусився, прислухався, схвально кивнув
            return [
                (0, Pose(mute: 1)),
                (0.12, Pose(dy: -0.12, scale: 1.35, mute: 1, bubble: 1)),
                (0.5, Pose(dy: -0.05, scale: 1.3, mute: 1, bubble: 1)),
                (0.85, Pose(tilt: 11, scale: 1.05, lid: 0.25, lookX: 0.8, lookY: -0.6, mute: 1, bubble: 1)),
                (1.7, Pose(tilt: 13, scale: 1.02, lid: 0.3, lookX: 0.6, lookY: -0.4, mute: 1, bubble: 0)),
                (1.95, Pose(dy: 0.05, mute: 0.8)),
                (2.1, Pose(mute: 0.7)),
                (2.25, Pose(dy: 0.04, mute: 0.6)),
                (2.6, Pose()),
            ]
        case .curious:   // «О, що це?» — подався вперед, роззирнувся, нахилив голову
            return [
                (0, Pose(mute: 1)),
                (0.2, Pose(dy: -0.03, scale: 1.15, mute: 1, bubble: 1)),
                (0.55, Pose(scale: 1.12, lookX: -0.9, mute: 1, bubble: 1)),
                (0.95, Pose(scale: 1.12, lookX: 0.9, mute: 1, bubble: 1)),
                (1.4, Pose(tilt: -9, scale: 1.05, lid: 0.2, mute: 1, bubble: 0.4)),
                (2.0, Pose(mute: 0.5)),
                (2.3, Pose()),
            ]
        case .hmm:   // «Хмм…» — примружився, подумав, повільно кивнув
            return [
                (0, Pose(mute: 1)),
                (0.35, Pose(tilt: 9, lid: 0.45, lookY: -0.5, mute: 1, bubble: 1)),
                (1.4, Pose(tilt: 10, lid: 0.45, lookY: -0.5, mute: 1, bubble: 1)),
                (1.7, Pose(dy: 0.06, lid: 0.3, mute: 1, bubble: 0.5)),
                (1.9, Pose(lid: 0.2, mute: 1)),
                (2.1, Pose(dy: 0.06, lid: 0.2, mute: 0.8)),
                (2.35, Pose(mute: 0.5)),
                (2.6, Pose()),
            ]
        case .yes:   // «Йес!» — радісно підстрибнув двічі
            return [
                (0, Pose(mute: 1)),
                (0.12, Pose(dy: -0.09, scale: 1.1, smile: 0.9, mute: 1, bubble: 1)),
                (0.3, Pose(dy: 0.02, smile: 0.9, mute: 1, bubble: 1)),
                (0.45, Pose(dy: -0.07, scale: 1.08, smile: 0.9, mute: 1, bubble: 1)),
                (0.65, Pose(smile: 0.9, mute: 0.6, bubble: 0.6)),
                (1.3, Pose(smile: 0.6, mute: 0.3)),
                (1.6, Pose()),
            ]
        case .huh:   // «Е?» — здивовано завмер, роззирається
            return [
                (0, Pose(mute: 1)),
                (0.12, Pose(scale: 1.18, mute: 1, bubble: 1)),
                (0.45, Pose(tilt: -12, scale: 1.1, lookX: -0.6, lookY: -0.6, mute: 1, bubble: 1)),
                (1.6, Pose(tilt: -12, scale: 1.08, lookX: -0.5, lookY: -0.5, mute: 1, bubble: 0.6)),
                (2.2, Pose(mute: 1)),
            ]
        case .freeze:   // завмер на півкивку й двічі кліпнув
            return [
                (0, Pose(mute: 1)),
                (0.05, Pose(dy: 0.03, mute: 1)),
                (0.3, Pose(dy: 0.03, mute: 1)),
                (0.36, Pose(dy: 0.03, lid: 0.95, mute: 1)),
                (0.46, Pose(dy: 0.03, mute: 1)),
                (0.6, Pose(dy: 0.03, lid: 0.95, mute: 1)),
                (0.7, Pose(dy: 0.03, scale: 1.1, mute: 1)),
                (1.6, Pose(scale: 1.05, mute: 1)),
                (2.0, Pose(mute: 1)),
            ]
        case .aww:   // «ну от…» — засмутився й опустив голову
            return [
                (0, Pose(mute: 1)),
                (0.5, Pose(dy: 0.06, scale: 0.95, droop: 0.65, mute: 1, bubble: 1)),
                (1.8, Pose(dy: 0.07, scale: 0.95, droop: 0.7, lookY: 0.4, mute: 1, bubble: 1)),
                (2.4, Pose(dy: 0.03, droop: 0.3, mute: 1)),
                (2.8, Pose(mute: 1)),
            ]
        case .yay:   // «О, знову!» — підстрибнув від радості
            return [
                (0, Pose(mute: 1)),
                (0.12, Pose(dy: -0.08, scale: 1.12, smile: 0.9, mute: 1, bubble: 1)),
                (0.35, Pose(smile: 0.9, mute: 0.7, bubble: 1)),
                (1.0, Pose(smile: 0.6, mute: 0.3, bubble: 0.3)),
                (1.4, Pose()),
            ]
        case .thinking:   // думає: очі бігають, голова нахилена (цикл — див. pose(at:))
            return [
                (0, Pose(mute: 1)),
                (0.3, Pose(tilt: 8, lid: 0.3, lookX: -0.8, lookY: -0.5, mute: 1, bubble: 1)),
                (0.9, Pose(tilt: 8, lid: 0.3, lookX: 0.8, lookY: -0.5, mute: 1, bubble: 1)),
                (1.5, Pose(tilt: 8, lid: 0.3, lookX: -0.8, lookY: -0.5, mute: 1, bubble: 1)),
                (60, Pose(tilt: 8, lid: 0.3, lookX: -0.8, lookY: -0.5, mute: 1, bubble: 1)),
            ]
        case .gotIt:   // «тримай!» — радісний підскок
            return [
                (0, Pose(mute: 1)),
                (0.12, Pose(dy: -0.09, scale: 1.15, smile: 0.9, mute: 1, bubble: 1)),
                (0.35, Pose(smile: 0.9, mute: 0.8, bubble: 1)),
                (1.3, Pose(smile: 0.7, mute: 0.3, bubble: 0.4)),
                (1.7, Pose()),
            ]
        case .oops:
            return [
                (0, Pose(mute: 1)),
                (0.4, Pose(dy: 0.05, droop: 0.6, mute: 1, bubble: 1)),
                (1.6, Pose(dy: 0.05, droop: 0.6, mute: 1, bubble: 1)),
                (2.0, Pose()),
            ]
        case .areYouOk:   // дивиться прямо на тебе з турботою, двічі кліпає — чекає відповіді
            return [
                (0, Pose(mute: 1)),
                (0.2, Pose(dy: -0.02, scale: 1.18, droop: 0.35, mute: 1, bubble: 1)),
                (0.5, Pose(tilt: 8, scale: 1.16, droop: 0.35, mute: 1, bubble: 1)),
                (1.6, Pose(tilt: 9, scale: 1.16, droop: 0.35, mute: 1, bubble: 1)),
                (1.68, Pose(tilt: 9, scale: 1.16, lid: 0.95, droop: 0.35, mute: 1, bubble: 1)),
                (1.78, Pose(tilt: 9, scale: 1.16, droop: 0.35, mute: 1, bubble: 1)),
                (1.86, Pose(tilt: 9, scale: 1.16, lid: 0.95, droop: 0.35, mute: 1, bubble: 1)),
                (1.96, Pose(tilt: 9, scale: 1.16, droop: 0.35, mute: 1, bubble: 1)),
                (2.6, Pose(tilt: 6, scale: 1.08, droop: 0.2, mute: 0.8, bubble: 0.3)),
                (3.0, Pose()),
            ]
        case .yawn:   // повільно примружується, голова відкидається назад, потім кліпає
            return [
                (0, Pose(mute: 1)),
                (0.5, Pose(dy: -0.02, tilt: -3, lid: 0.55, mute: 1)),
                (1.3, Pose(dy: -0.05, tilt: -5, scale: 1.06, lid: 0.95, mute: 1, bubble: 1)),
                (2.0, Pose(dy: -0.04, tilt: -4, scale: 1.04, lid: 0.9, mute: 1, bubble: 1)),
                (2.35, Pose(lid: 0.3, mute: 0.8, bubble: 0.3)),
                (2.45, Pose(lid: 0.95, mute: 0.8)),
                (2.6, Pose(lid: 0.2, mute: 0.5)),
                (3.0, Pose()),
            ]
        case .angry:   // насупився, почервонів, затрусив головою — і поволі відходить
            return [
                (0, Pose(mute: 1)),
                (0.12, Pose(dy: -0.03, scale: 1.08, mute: 1, anger: 1, bubble: 1)),
                (0.9, Pose(scale: 1.04, mute: 1, anger: 1, bubble: 1)),
                (1.8, Pose(dy: 0.02, scale: 0.98, mute: 1, anger: 0.9, bubble: 1)),
                (2.5, Pose(dy: 0.02, mute: 1, anger: 0.5, bubble: 0.4)),
                (3.0, Pose()),
            ]
        case .comment:   // легкий нахил голови й усмішка — кивки під музику тривають
            return [
                (0, Pose()),
                (0.2, Pose(tilt: 6, smile: 0.35, bubble: 1)),
                (1.9, Pose(tilt: 4, smile: 0.25, bubble: 1)),
                (2.5, Pose()),
            ]
        case .wakeUp:   // повільно розплющується, кліпає, потягується
            return [
                (0, Pose(dy: 0.04, lid: 0.8, mute: 1)),
                (0.6, Pose(dy: 0.03, lid: 0.55, mute: 1)),
                (1.2, Pose(tilt: -6, lid: 0.1, mute: 1, bubble: 1)),
                (1.32, Pose(tilt: -6, lid: 0.95, mute: 1, bubble: 1)),
                (1.45, Pose(tilt: -6, mute: 1, bubble: 1)),
                (1.9, Pose(dy: -0.04, tilt: 10, scale: 1.08, mute: 1, bubble: 1)),   // потягується
                (2.5, Pose(dy: -0.02, tilt: -4, scale: 1.04, mute: 1, bubble: 0.6)),
                (3.0, Pose()),
            ]
        case .peek:   // одне око ледь розплющилось, покосилось на курсор — і знову спить
            return [
                (0, Pose(mute: 1)),
                (0.5, Pose(lookX: 0.5, mute: 1, peek: 0.7)),
                (1.6, Pose(lookX: 0.6, mute: 1, peek: 0.75, bubble: 1)),
                (2.2, Pose(lookX: 0.3, mute: 1, peek: 0.2, bubble: 1)),
                (2.8, Pose(mute: 1, bubble: 0)),
            ]
        case .letsGo:   // «давай!» — два швидкі рішучі кивки
            return [
                (0, Pose(mute: 1)),
                (0.12, Pose(dy: 0.07, lid: 0.2, smile: 0.4, mute: 1, bubble: 1)),
                (0.26, Pose(smile: 0.4, mute: 1, bubble: 1)),
                (0.4, Pose(dy: 0.07, lid: 0.2, smile: 0.4, mute: 1, bubble: 1)),
                (0.6, Pose(smile: 0.3, mute: 0.5, bubble: 0.5)),
                (1.0, Pose()),
            ]
        }
    }

    var duration: Double { keys.last!.0 }

    func pose(at tau: Double) -> Pose {
        // «думає» — очі бігають туди-сюди, доки не скасують
        let tau = self == .thinking && tau > 0.3 ? 0.3 + (tau - 0.3).truncatingRemainder(dividingBy: 1.2) : tau
        let k = keys
        guard tau > 0 else { return k[0].1 }
        guard tau < duration else { return k.last!.1 }
        var i = 0
        while i + 1 < k.count && k[i + 1].0 <= tau { i += 1 }
        let (t0, a) = k[i], (t1, b) = k[i + 1]
        var p = Pose.lerp(a, b, GrooveMotion.smooth((tau - t0) / (t1 - t0)))
        // «Щооо!?» — коротке тремтіння від несподіванки
        if self == .whoa, tau > 0.12, tau < 0.55 {
            p.tilt += 6 * sin(tau * 48) * (1 - (tau - 0.12) / 0.43)
        }
        // злість — сердите трусіння головою
        if self == .angry, tau > 0.12, tau < 1.0 {
            p.tilt += 8 * sin(tau * 42) * (1 - (tau - 0.12) / 0.88)
        }
        return p
    }
}
