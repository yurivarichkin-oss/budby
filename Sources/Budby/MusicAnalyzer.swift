import Accelerate
import Foundation

/// Що аналізатор «чує» зараз. Передається на головний потік ~30 разів на секунду.
struct MusicSnapshot {
    var loudnessDb: Double = -100   // коротка гучність, дБ відносно повної шкали
    var level: Double = 0           // 0…1 — для світіння очей
    var bpm: Double = 0
    var beatStrength: Double = 0    // 0…1 — наскільки чіткий ритм
    var brightness: Double = 0      // частка високих частот (0…1)
    var beatTime: Date = .distantPast   // момент останньої долі
    var key = "?"                   // тональність, напр. «Am»
    var minorness: Double = 0       // >0 — мінор (сумніше), <0 — мажор
    var punchTime: Date = .distantPast  // останній сильний удар у треку
    var punch: Double = 0               // його сила 0…1
}

/// Аналіз у реальному часі на аудіочерзі.
/// Удари — спектральні сплески (FFT 1024, крок 512); темп — автокореляція ударів,
/// накопичена за кілька секунд, щоб не стрибав; фаза — гребінчастий фільтр.
final class MusicAnalyzer {
    var onSnapshot: ((MusicSnapshot) -> Void)?

    private let hop = 512
    private let fftN = 1024
    private var rate: Double = 48_000
    private var hopRate: Double { rate / Double(hop) }

    // гучність і «яскравість»
    private var lpMid: Float = 0
    private var accFull: Double = 0, accHigh: Double = 0, accN = 0

    // FFT для спектральних сплесків
    private let fft = vDSP_create_fftsetup(10, FFTRadix(kFFTRadix2))!
    private let window: [Float]
    private var ring: [Float]
    private var ringPos = 0
    private var prevLogMag: [Float]
    private var binWeight: [Float] = []
    // буфери FFT виділені заздалегідь — аудіопотік не має виділяти пам'ять щокадру
    private var fftIn = [Float](repeating: 0, count: 1024)
    private var fftRe = [Float](repeating: 0, count: 512)
    private var fftIm = [Float](repeating: 0, count: 512)
    private var fftMag = [Float](repeating: 0, count: 512)

    // історія ударів (~10 с) і накопичена «карта темпів»
    private var onset: [Double] = []
    private var onsetCap = 0
    private var tempoScore: [Double] = []
    private var onsetMean: Double = 0
    private var lastOnsets: (Double, Double) = (0, 0)
    private var framesTotal = 0

    // згладжування
    private var fastDb: Double = -100
    private var slowBright: Double = 0
    private var level: Double = 0
    private var snap = MusicSnapshot()
    private var lastTempoFrame = 0
    private var lastPublishFrame = 0
    private let keys = KeyDetector()
    private var silentFrames = 0

    init() {
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: 1024, isHalfWindow: false)
        ring = [Float](repeating: 0, count: 1024)
        prevLogMag = [Float](repeating: 0, count: 512)
    }

    deinit { vDSP_destroy_fftsetup(fft) }

    func process(_ x: UnsafeBufferPointer<Float>, rate r: Double) {
        if r != rate || onsetCap == 0 { configure(rate: r) }
        let aMid = Float(1 - exp(-2 * Double.pi * 2500 / rate))
        for s in x {
            lpMid += aMid * (s - lpMid)
            let high = s - lpMid
            accFull += Double(s * s)
            accHigh += Double(high * high)
            accN += 1
            ring[ringPos] = s
            ringPos = (ringPos + 1) % fftN
            keys.push(s, rate: rate)
            if accN == hop { frame() }
        }
    }

    private func configure(rate r: Double) {
        rate = r
        onsetCap = Int(hopRate * 10)
        onset.removeAll(keepingCapacity: true)
        tempoScore = []
        // вага частот: бас і малий барабан важливіші за «шипіння»
        binWeight = (0..<fftN / 2).map { k in
            let f = Double(k) * rate / Double(fftN)
            if f < 30 || f > 10_000 { return 0 }
            return f < 250 ? 2.0 : (f < 4_000 ? 1.0 : 0.6)
        }
    }

    // MARK: - Кадр (~94 рази на секунду)

    private func frame() {
        let n = Double(accN)
        let full = accFull / n, high = accHigh / n
        accFull = 0; accHigh = 0; accN = 0
        framesTotal += 1

        let db = 10 * log10(full + 1e-12)
        // пауза ~2 с — найімовірніше, новий трек: усе рахуємо заново
        silentFrames = db < -55 ? silentFrames + 1 : 0
        if silentFrames == Int(hopRate * 2) { reset() }
        fastDb = db > fastDb ? fastDb + (db - fastDb) * 0.5 : fastDb + (db - fastDb) * 0.08
        if full > 1e-7 { slowBright += (min(high / full, 1) - slowBright) * 0.01 }
        let target = max(0, min(1, (fastDb + 30) / 24))
        level += (target - level) * (target > level ? 0.45 : 0.12)

        let o = db > -60 ? spectralFlux() : 0
        onset.append(o)
        if onset.count > onsetCap { onset.removeFirst(onset.count - onsetCap) }
        detectPunch(o)

        if framesTotal - lastTempoFrame >= Int(hopRate / 2) {   // темп — двічі на секунду
            lastTempoFrame = framesTotal
            estimateTempo()
        }
        if framesTotal - lastPublishFrame >= max(1, Int(hopRate / 30)) {
            lastPublishFrame = framesTotal
            snap.loudnessDb = fastDb
            snap.level = level
            snap.brightness = slowBright
            let k = keys.estimate()
            snap.key = k.name
            snap.minorness = k.minorness
            onSnapshot?(snap)
        }
    }

    private func reset() {
        keys.reset()
        snap.bpm = 0
        snap.beatStrength = 0
        tempoScore = []
    }

    /// Наскільки різко «спалахнув» спектр: сума зростань логарифмічних амплітуд.
    private func spectralFlux() -> Double {
        for i in 0..<fftN { fftIn[i] = ring[(ringPos + i) % fftN] * window[i] }
        fftRe.withUnsafeMutableBufferPointer { rp in
            fftIm.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                fftIn.withUnsafeMutableBufferPointer { xp in
                    xp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: fftN / 2) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(fftN / 2))
                    }
                }
                vDSP_fft_zrip(fft, &split, 1, 10, FFTDirection(FFT_FORWARD))
                fftMag.withUnsafeMutableBufferPointer { mp in vDSP_zvabs(&split, 1, mp.baseAddress!, 1, vDSP_Length(fftN / 2)) }
            }
        }
        let mags = fftMag
        var flux: Float = 0
        for k in 1..<fftN / 2 {
            let lm = log1pf(100 * mags[k] / Float(fftN))
            let d = lm - prevLogMag[k]
            if d > 0 { flux += d * binWeight[k] }
            prevLogMag[k] = lm
        }
        return Double(flux)
    }

    /// Сильний удар: локальний пік, помітно вищий за середній рівень ударів.
    private func detectPunch(_ o: Double) {
        onsetMean += (o - onsetMean) * 0.01
        let (a, b) = lastOnsets   // a — позаминулий, b — минулий кадр
        if b > a, b >= o, onsetMean > 0, b > onsetMean * 2.2 {
            snap.punchTime = Date().addingTimeInterval(-1 / hopRate)
            snap.punch = min(1, (b / onsetMean - 2.2) / 3 + 0.4)
        }
        lastOnsets = (b, o)
    }

    // MARK: - Темп і фаза

    private func estimateTempo() {
        let m = onset.count
        guard m > Int(hopRate * 4) else { return }
        let mean = onset.reduce(0, +) / Double(m)
        let o = onset.map { $0 - mean }
        var zero = 0.0
        for v in o { zero += v * v }
        guard zero > 1e-9 else { snap.beatStrength *= 0.7; return }

        let minLag = Int(hopRate * 60 / 185), maxLag = Int(hopRate * 60 / 62)
        let maxLag2 = min(m - 1, maxLag * 2)
        var acf = [Double](repeating: 0, count: maxLag2 + 1)
        for lag in minLag...maxLag2 {
            var s = 0.0
            for i in lag..<m { s += o[i] * o[i - lag] }
            acf[lag] = s / zero
        }
        if tempoScore.count != maxLag + 1 { tempoScore = [Double](repeating: 0, count: maxLag + 1) }

        // оцінка кожного темпу: сам період + підтримка подвійного (такт), з перевагою ~115 BPM
        for lag in minLag...maxLag {
            let support = lag * 2 <= maxLag2 ? 0.5 * max(0, acf[lag * 2]) : 0
            let bpm = 60 * hopRate / Double(lag)
            let prior = exp(-0.5 * pow(log2(bpm / 115) / 0.85, 2))
            let score = (max(0, acf[lag]) + support) * prior
            // накопичуємо: ~5 с пам'яті, тому темп не стрибає від окремих ударів
            tempoScore[lag] = tempoScore[lag] * 0.9 + score
        }
        var best = minLag
        for lag in minLag...maxLag where tempoScore[lag] > tempoScore[best] { best = lag }

        // уточнення між сусідніми лагами (парабола)
        var period = Double(best)
        if best > minLag, best < maxLag {
            let a = tempoScore[best - 1], b = tempoScore[best], c = tempoScore[best + 1]
            let d = a - 2 * b + c
            if d < 0 { period += 0.5 * (a - c) / d }
        }
        let bpm = 60 * hopRate / period
        let strength = max(0, min(1, acf[best] * 2.2))
        snap.beatStrength += (strength - snap.beatStrength) * 0.3
        snap.bpm = snap.bpm == 0 || abs(bpm - snap.bpm) / snap.bpm > 0.03 ? bpm : snap.bpm + (bpm - snap.bpm) * 0.3

        // фаза: зсув, на який найсильніше лягають удари (останні ~6 с)
        let p = 60 * hopRate / snap.bpm
        let span = min(m, Int(hopRate * 6))
        var bestPhase = 0.0, bestSum = -1.0
        let steps = Int(p.rounded())
        for ph in 0..<steps {
            var s = 0.0, k = 0.0
            while true {
                let idx = m - 1 - Int((Double(ph) + k * p).rounded())
                if idx < m - span || idx < 0 { break }
                // сусідні кадри теж рахуємо — удар рідко падає точно в кадр
                s += onset[idx] + 0.5 * (idx > 0 ? onset[idx - 1] : 0) + 0.5 * (idx < m - 1 ? onset[idx + 1] : 0)
                k += 1
            }
            if s > bestSum { bestSum = s; bestPhase = Double(ph) }
        }
        snap.beatTime = Date().addingTimeInterval(-bestPhase / hopRate)
    }
}
