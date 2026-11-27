import Foundation

/// Як робот рухається під музику: живі, неоднакові рухи замість одного лупа.
/// Чиста функція від фази біту й часу — однаково в треї та в панелі.
struct GrooveMotion {
    var nod: Double = 0     // наскільки голова «внизу» (≈0…1.3); від'ємне — підскок угору
    var tilt: Double = 0    // -1…1 — нахил убік
    var dx: Double = 0      // -1…1 — зсув убік
    var lid: Double = 0     // 0…1 — додатково прикриті очі
    var lookX: Double = 0   // -1…1 — куди дивляться очі
    var squash: Double = 0  // 0…1 — «присідання» візора на ударі
    var depth: Double = 0   // -1…1 — голова вперед (+) / назад (−)

    static func + (a: Self, b: Self) -> Self {
        Self(nod: a.nod + b.nod, tilt: a.tilt + b.tilt, dx: a.dx + b.dx, lid: a.lid + b.lid,
             lookX: a.lookX + b.lookX, squash: a.squash + b.squash, depth: a.depth + b.depth)
    }

    static func * (a: Self, k: Double) -> Self {
        Self(nod: a.nod * k, tilt: a.tilt * k, dx: a.dx * k, lid: a.lid * k, lookX: a.lookX * k,
             squash: a.squash * k, depth: a.depth * k)
    }

    enum Style: CaseIterable {
        case nod, halfTime, sideTilt, sway, chill, bounce, headbang, doubleNod, offbeat, lookAround, lean, hitAndHold
        case peck, rock
    }

    /// phase — неперервна фаза біту (ціла частина = номер долі), t — секунди,
    /// level — гучність 0…1, energy — енергія треку 0…1, seed — «характер» треку,
    /// kind — група жанрів (реп, рок…), від неї залежить манера.
    static func at(phase: Double, t: Double, level: Double, energy: Double,
                   seed: Int = 0, kind: GenreKind = .other) -> GrooveMotion {
        // грубі рівні енергії — щоб стиль не перемикався посеред фрази від дрібних змін
        let plan = Plan(seed: seed, energy: (min(max(energy, 0), 1) * 3).rounded() / 3, kind: kind)
        let seg = plan.segment(at: phase)
        var m = motion(seg.style, phase: phase, level: level, segIndex: seg.index)
        // останні пів долі фрази — плавний перехід у наступну
        let toEnd = seg.end - phase
        if toEnd < 0.5 {
            let next = plan.segment(at: seg.end + 0.001)
            if next.style != seg.style {
                let w = smooth(1 - toEnd / 0.5)
                m = m * (1 - w) + motion(next.style, phase: phase, level: level, segIndex: next.index) * w
            }
        }
        // ледь помітний повільний дрейф — жива людина не буває ідеально рівною
        m.tilt += 0.18 * (noise(t * 0.27, 7) - 0.5) * 2
        m.dx += 0.12 * (noise(t * 0.21, 11) - 0.5) * 2
        m.lookX += 0.2 * (noise(t * 0.15, 13) - 0.5) * 2
        return m
    }

    // MARK: - Хореографія треку

    private struct Segment { var style: Style; var index: Int; var end: Double }

    /// У кожного треку — основна манера й запасна; час іде фразами по 8 тактів.
    /// Більшість фраз — основна манера, інколи в кінці фрази коротка варіація.
    private struct Plan {
        let primary: Style, secondary: Style
        let seed: Int, energy: Double, kind: GenreKind

        init(seed: Int, energy: Double, kind: GenreKind) {
            self.seed = seed; self.energy = energy; self.kind = kind
            primary = Plan.pick(Plan.mainWeights(energy, kind), hash(seed, 31))
            var sec = Plan.pick(Plan.mainWeights(energy, kind), hash(seed, 37))
            if sec == primary { sec = Plan.pick(Plan.mainWeights(energy, kind), hash(seed, 41)) }
            secondary = sec
        }

        func segment(at phase: Double) -> Segment {
            let phrase = Int(floor(phase / 32))             // 8 тактів по 4 долі
            let bar = Int(floor(phase / 4)) - phrase * 8
            let r = hash(phrase &+ seed &* 7919, 43)
            let base = phrase * 4
            func seg(_ s: Style, _ i: Int, endBar: Int) -> Segment {
                Segment(style: s, index: base + i, end: Double(phrase * 32 + endBar * 4))
            }
            switch r {
            case ..<0.45:   // уся фраза в основній манері
                return seg(primary, 0, endBar: 8)
            case ..<0.75:   // 6 тактів основна + 2 такти варіація («збивка» в кінці фрази)
                let fill = Plan.pick(Plan.fillWeights(energy, kind), hash(phrase &+ seed, 47))
                return bar < 6 ? seg(primary, 0, endBar: 6) : seg(fill, 1, endBar: 8)
            case ..<0.92:   // пів фрази основна, пів — запасна
                return bar < 4 ? seg(primary, 0, endBar: 4) : seg(secondary, 2, endBar: 8)
            default:
                return seg(secondary, 0, endBar: 8)
            }
        }

        static func mainWeights(_ e: Double, _ kind: GenreKind) -> [(Style, Double)] {
            switch kind {
            case .rap:   // спокійний упевнений кивок на долю, «клює», без хедбенгу й підскоків
                return [(.nod, 3), (.peck, 2.5), (.halfTime, 1), (.sideTilt, 1), (.lookAround, 1), (.lean, 1), (.chill, 0.5)]
            case .rock:
                return [(.nod, 3), (.halfTime, 2), (.headbang, 2.5 * max(0, e - 0.4)), (.sideTilt, 1), (.lean, 0.6), (.bounce, 0.4)]
            case .electronic:
                return [(.nod, 3), (.bounce, 1 + 1.5 * e), (.sideTilt, 1.2), (.lookAround, 0.8), (.sway, 1 - e), (.peck, 0.6)]
            case .calm:
                return [(.sway, 2.5), (.rock, 2), (.chill, 2), (.lean, 1.2), (.nod, 1), (.lookAround, 0.8)]
            case .other:
                return [
                    (.nod, 3), (.halfTime, 1), (.sideTilt, 1.2), (.sway, 1.6 - 1.2 * e), (.chill, 1.2 - 1.2 * e),
                    (.bounce, 0.2 + 1.0 * e), (.lookAround, 0.8), (.lean, 0.8 - 0.4 * e), (.peck, 0.6), (.rock, 1.2 - 0.6 * e),
                ]
            }
        }

        static func fillWeights(_ e: Double, _ kind: GenreKind) -> [(Style, Double)] {
            switch kind {
            case .rap: return [(.offbeat, 1), (.sideTilt, 1), (.lookAround, 1), (.lean, 1), (.peck, 1)]
            case .calm: return [(.lookAround, 1), (.lean, 1), (.rock, 1), (.sideTilt, 0.6)]
            default:
                return [(.doubleNod, 0.5 + e), (.offbeat, 1), (.hitAndHold, 0.5 + e), (.sideTilt, 1), (.lookAround, 1),
                        (.lean, 1), (.rock, 1 - 0.5 * e)]
            }
        }

        static func pick(_ weights: [(Style, Double)], _ r: Double) -> Style {
            let total = weights.reduce(0) { $0 + max(0, $1.1) }
            var x = r * total
            for (s, w) in weights where w > 0 {
                x -= w
                if x <= 0 { return s }
            }
            return .nod
        }
    }

    // MARK: - Стилі

    private static func motion(_ style: Style, phase: Double, level: Double, segIndex: Int) -> GrooveMotion {
        // людський таймінг: доля «пливе» трохи раніше чи пізніше — плавно, без стрибків
        let wp = phase - (noise(phase * 0.5, 5) - 0.5) * 0.1
        let beat = Int(floor(wp))
        let p = wp - floor(wp)
        let inBar = ((beat % 4) + 4) % 4
        let curve = nodCurve(p)
        var amp = 0.75 + 0.35 * hash(beat, 1)
        if inBar == 0 { amp *= 1.2 }
        amp = min(1.25, amp * (0.55 + 0.6 * level))
        let side: Double = hash(segIndex, 9) < 0.5 ? 1 : -1   // у який бік цей відрізок
        let slow2 = sin(.pi * phase / 2), slow4 = sin(.pi * phase / 4)

        var m = GrooveMotion()
        switch style {
        case .nod:
            m.nod = amp * curve
            m.tilt = 0.25 * slow2
            m.depth = 0.3 * amp * curve
        case .halfTime:
            m.nod = amp * curve * (beat % 2 == 0 ? 1.1 : 0.25)
            m.tilt = 0.45 * slow2
        case .sideTilt:
            m.nod = 0.7 * amp * curve
            m.tilt = (beat % 2 == 0 ? 1 : -1) * 0.8 * curve
        case .sway:
            m.nod = 0.3 * amp * curve
            m.tilt = 0.9 * slow2
            m.dx = 0.8 * slow2
        case .chill:
            m.nod = 0.15 * amp * curve
            m.tilt = 0.35 * slow4
            m.lid = 0.45 * sin(.pi * (phase / 8 - floor(phase / 8)))
        case .bounce:
            // підскок угору між ударами, «присідання» на удар
            m.nod = amp * (0.6 * curve - 0.5 * sin(.pi * p))
            m.squash = 0.6 * curve
            m.depth = -0.3 * amp * sin(.pi * p)
        case .headbang:
            // сильний кивок на 1 і 3, очі примружені
            m.nod = min(1.35, amp * 1.3) * curve * (inBar % 2 == 0 ? 1 : 0.35)
            m.lid = 0.3 * curve
            m.squash = 0.3 * curve
            m.depth = 0.55 * min(1.35, amp * 1.3) * curve * (inBar % 2 == 0 ? 1 : 0.35)
        case .doubleNod:
            // два коротші кивки на долю (вісімки)
            m.nod = 0.6 * amp * nodCurve((p * 2).truncatingRemainder(dividingBy: 1))
            m.tilt = 0.2 * slow2
        case .offbeat:
            // кивок на «і» — між ударами
            // сила береться від «зсунутої» долі — інакше на межі долі був би стрибок
            let wo = wp + 0.5
            let ampO = min(1.25, (0.75 + 0.35 * hash(Int(floor(wo)), 1)) * (0.55 + 0.6 * level))
            m.nod = 0.85 * ampO * nodCurve(wo - floor(wo))
            m.tilt = -0.3 * slow2
        case .lookAround:
            m.nod = 0.6 * amp * curve
            m.lookX = 0.9 * slow4
            m.tilt = 0.3 * slow4
        case .lean:
            // нахилився в один бік і киває звідти
            let barP = phase / 4 - floor(phase / 4)
            m.tilt = side * 0.9 * sin(.pi * barP)
            m.dx = side * 0.6 * sin(.pi * barP)
            m.nod = 0.6 * amp * curve
        case .peck:
            // хіп-хоп: один плавний рух на долю — уперед і повільно назад
            m.depth = 0.85 * amp * curve
            m.nod = 0.4 * amp * curve
            m.tilt = 0.15 * slow4
        case .rock:
            // повільне погойдування вперед-назад на дві долі
            m.depth = 0.8 * (0.55 + 0.6 * level) * sin(.pi * phase)
            m.nod = 0.25 * amp * curve
            m.tilt = 0.2 * slow4
        case .hitAndHold:
            // майже нерухомо, а на першу долю такту — сильний «удар»
            m.nod = inBar == 0 ? min(1.3, amp * 1.25) * curve : 0.1 * amp * curve
            m.squash = inBar == 0 ? 0.5 * curve : 0
            m.tilt = 0.2 * slow4
        }
        return m
    }

    /// 0 на межах долі, найнижче ~0.3 долі після удару (~150 мс), плавне повернення.
    private static func nodCurve(_ p: Double) -> Double {
        let a = 0.3, r = 0.62
        if p < a { return smooth(p / a) }
        return 1 - smooth(min(1, (p - a) / r))
    }

    static func smooth(_ x: Double) -> Double {
        let c = min(max(x, 0), 1)
        return c * c * (3 - 2 * c)
    }

    /// Детермінований «випадок» 0…1 для цілого числа.
    static func hash(_ i: Int, _ salt: UInt64) -> Double {
        var z = UInt64(bitPattern: Int64(i)) &+ salt &* 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / Double(1 << 53)
    }

    /// Плавний шум 0…1.
    static func noise(_ x: Double, _ salt: UInt64) -> Double {
        let i = Int(floor(x)), f = x - floor(x)
        return hash(i, salt) + (hash(i + 1, salt) - hash(i, salt)) * smooth(f)
    }
}
