import AVFoundation
import Foundation

/// Де в треку кульмінації і наскільки їх підсилити.
struct ClimaxMap: Codable {
    struct Segment: Codable { var start: Double; var end: Double; var boostDb: Double }
    var segments: [Segment]
    var duration: Double

    static let rampIn = 2.5    // с — плавний підйом (починається трохи раніше за кульмінацію)
    static let lead = 1.0      // с — наскільки раніше почати
    static let rampOut = 4.0   // с — плавне повернення

    /// Підсилення в дБ у момент t (0 поза кульмінаціями).
    func boostDb(at t: Double) -> Double {
        var best = 0.0
        for s in segments {
            let a = s.start - Self.lead - Self.rampIn, b = s.start - Self.lead
            let c = s.end, d = s.end + Self.rampOut
            var k = 0.0
            if t >= b && t <= c { k = 1 }
            else if t > a && t < b { k = smooth((t - a) / (b - a)) }
            else if t > c && t < d { k = 1 - smooth((t - c) / (d - c)) }
            best = max(best, k * s.boostDb)
        }
        return best
    }

    private func smooth(_ x: Double) -> Double { x * x * (3 - 2 * x) }
}

/// Аналіз цілого файлу: гучність по ~3-секундних вікнах → найсильніші тривалі фрагменти після наростання.
enum ClimaxAnalyzer {
    static let maxBoostDb = 3.0

    /// Де зберігати аналіз: поруч із файлами Budby; для чужих файлів — у теці Budby (теки користувача не чіпаємо).
    static func cacheURL(for file: URL) -> URL {
        if file.path.hasPrefix(YTDLP.supportDir.path) {
            return file.deletingPathExtension().appendingPathExtension("climax.json")
        }
        let dir = YTDLP.supportDir.appendingPathComponent("climax")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let key = file.path.utf8.reduce(UInt64(5381)) { ($0 &* 33) &+ UInt64($1) }
        return dir.appendingPathComponent("\(key).json")
    }

    static func cached(for file: URL) -> ClimaxMap? {
        let url = cacheURL(for: file)
        guard let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ClimaxMap.self, from: d)
    }

    static func analyze(_ file: URL) async -> ClimaxMap? {
        if let c = cached(for: file) { return c }
        return await Task.detached(priority: .utility) {
            guard let map = compute(file) else { return nil }
            if let d = try? JSONEncoder().encode(map) {
                try? d.write(to: cacheURL(for: file))
            }
            return map
        }.value
    }

    private static func compute(_ file: URL) -> ClimaxMap? {
        guard let af = try? AVAudioFile(forReading: file) else { return nil }
        let fmt = af.processingFormat
        let rate = fmt.sampleRate
        let hop = Int(rate / 10)          // 0,1 с
        guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(hop * 20)) else { return nil }

        // 1) енергія (повна і високих частот) кожні 0,1 с
        var energy: [Double] = [], high: [Double] = []
        var acc = 0.0, accH = 0.0, n = 0
        var lp: Float = 0
        let aLP = Float(1 - exp(-2 * Double.pi * 3_000 / rate))
        while af.framePosition < af.length {
            do { try af.read(into: buf) } catch { break }
            let frames = Int(buf.frameLength)
            guard frames > 0, let ch = buf.floatChannelData else { break }
            let chans = Int(fmt.channelCount)
            for i in 0..<frames {
                var s: Float = 0
                for c in 0..<chans { s += ch[c][i] }
                s /= Float(chans)
                lp += aLP * (s - lp)
                let h = s - lp
                acc += Double(s * s)
                accH += Double(h * h)
                n += 1
                if n == hop { energy.append(acc / Double(n)); high.append(accH / Double(n)); acc = 0; accH = 0; n = 0 }
            }
        }
        let count = energy.count
        let duration = Double(count) / 10
        let empty = ClimaxMap(segments: [], duration: duration)
        guard count > 300 else { return empty }   // < 30 с

        // 2) коротка гучність і «яскравість» — середнє у 3-секундному вікні, дБ
        func shortTerm(_ x: [Double]) -> [Double] {
            var prefix = [0.0]
            for e in x { prefix.append(prefix.last! + e) }
            return (0..<x.count).map { i in
                let a = max(0, i - 15), b = min(x.count, i + 15)
                return 10 * log10((prefix[b] - prefix[a]) / Double(b - a) + 1e-12)
            }
        }
        let st = shortTerm(energy), hi = shortTerm(high)
        let audible = st.filter { $0 > -50 }.sorted()
        guard audible.count > 100 else { return empty }
        func pct(_ a: [Double], _ q: Double) -> Double { a[min(a.count - 1, Int(Double(a.count) * q))] }
        let median = pct(audible, 0.5), p80 = pct(audible, 0.8), p95 = pct(audible, 0.95)
        let hiSorted = hi.enumerated().filter { st[$0.offset] > -50 }.map(\.element).sorted()
        let hiMedian = pct(hiSorted, 0.5)

        if ProcessInfo.processInfo.environment["BUDBY_DEBUG"] != nil {
            print(String(format: "median %.1f p80 %.1f p95 %.1f  hiMedian %.1f", median, p80, p95, hiMedian))
            for k in stride(from: 0, to: count, by: 50) {
                print(String(format: "%4ds %6.1f hi %+5.1f ", k / 10, st[k], hi[k] - hiMedian)
                      + String(repeating: "#", count: max(0, Int((st[k] - median + 8) * 4))))
            }
        }

        // кандидати: (початок, кінець, наскільки виразна, вага)
        var cands: [(Int, Int, Double, Double)] = []
        let minStart = Int(Double(count) * 0.2), maxStart = Int(Double(count) * 0.9)

        // A) повернення після брейку: затишшя ≥ 4 с на 4+ дБ тихіше, потім знову гучно
        var i = minStart
        while i < maxStart {
            if st[i] < median - 4 {
                var j = i
                while j < count && st[j] < median - 1.5 { j += 1 }
                if j - i >= 40, j < maxStart {
                    var k = j
                    while k < count && k - j < 300 && st[k] >= median - 2 { k += 1 }   // до 30 с
                    if k - j >= 60 {
                        let depth = median - (st[i..<j].min() ?? median)
                        cands.append((j, k, min(depth, 10), 1.5))
                    }
                }
                i = j + 1
            } else { i += 1 }
        }

        // B) найгучніші тривалі фрагменти (якщо в треку є динаміка)
        if p95 - median > 1.2 {
            cands += segments(where: { st[$0] >= max(median + 1.5, p80) }, count: count, min: 60, from: 150)
                .map { seg in (seg.0, seg.1, st[seg.0..<seg.1].reduce(0, +) / Double(seg.1 - seg.0) - median, 1.0) }
        }

        // C) «яскраві» гучні фрагменти: приспів насиченіший навіть за однакової гучності
        cands += segments(where: { hi[$0] >= hiMedian + 1.5 && st[$0] >= median - 1 }, count: count, min: 80, from: minStart)
            .map { seg in (seg.0, seg.1, hi[seg.0..<seg.1].reduce(0, +) / Double(seg.1 - seg.0) - hiMedian, 0.8) }

        // оцінка: виразність × тривалість × ближче до кінця — краще
        let scored = cands.map { c -> (Int, Int, Double, Double) in
            let pos = Double(c.0) / Double(count)
            return (c.0, c.1, c.2, c.2 * sqrt(Double(c.1 - c.0) / 10) * (0.6 + pos) * c.3)
        }.sorted { $0.3 > $1.3 }
        var chosen: [(Int, Int, Double, Double)] = []
        for c in scored where chosen.count < 2 {
            if chosen.allSatisfy({ c.1 < $0.0 - 50 || c.0 > $0.1 + 50 }) { chosen.append(c) }
        }
        let result = chosen.sorted { $0.0 < $1.0 }.map {
            ClimaxMap.Segment(start: Double($0.0) / 10, end: Double($0.1) / 10,
                              boostDb: min(maxBoostDb, max(1.5, 1.2 + 0.35 * $0.2)))
        }
        return ClimaxMap(segments: result, duration: duration)
    }

    /// Неперервні фрагменти, де виконується умова (розриви < 2 с зливаються).
    private static func segments(where ok: (Int) -> Bool, count: Int, min: Int, from: Int) -> [(Int, Int)] {
        var out: [(Int, Int)] = []
        var i = from
        while i < count {
            if ok(i) {
                var j = i
                var gap = 0
                while j < count && gap < 20 { if ok(j) { gap = 0 } else { gap += 1 }; j += 1 }
                let end = j - gap
                if end - i >= min { out.append((i, end)) }
                i = j
            } else { i += 1 }
        }
        return out
    }
}
