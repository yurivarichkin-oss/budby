import Accelerate
import Foundation

/// Визначає тональність (мажор/мінор) за хромаграмою: які ноти звучать найчастіше.
/// Мінор — головна підказка «сумного» треку, мажор — «світлого».
final class KeyDetector {
    private let log2n: vDSP_Length = 12
    private var n: Int { 1 << Int(log2n) }
    private let fft: FFTSetup
    private var buf: [Float]
    private var fill = 0
    private let window: [Float]
    private var binPC: [Int] = []      // номер ноти (0…11) для кожного біна, -1 — поза діапазоном
    private var rate: Double = 0
    // буфери FFT виділені заздалегідь
    private var fftIn = [Float](repeating: 0, count: 1 << 12)
    private var fftRe = [Float](repeating: 0, count: 1 << 11)
    private var fftIm = [Float](repeating: 0, count: 1 << 11)
    private var fftMag = [Float](repeating: 0, count: 1 << 11)

    /// Накопичена хрома з повільним «забуванням» (~12 с), щоб стежити за поточним треком.
    private(set) var chroma = [Double](repeating: 0, count: 12)
    private var energy: Double = 0

    private static let major: [Double] = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
    private static let minor: [Double] = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]
    private static let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    init() {
        fft = vDSP_create_fftsetup(12, FFTRadix(kFFTRadix2))!
        buf = [Float](repeating: 0, count: 1 << 12)
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: 1 << 12, isHalfWindow: false)
    }

    deinit { vDSP_destroy_fftsetup(fft) }

    func reset() {
        chroma = [Double](repeating: 0, count: 12)
        energy = 0
    }

    func push(_ s: Float, rate r: Double) {
        if r != rate { rate = r; buildMap() }
        buf[fill] = s
        fill += 1
        if fill == n { fill = 0; analyze() }
    }

    private func buildMap() {
        binPC = (0..<n / 2).map { k in
            let f = Double(k) * rate / Double(n)
            guard f > 80, f < 2_500 else { return -1 }
            let midi = 12 * log2(f / 440) + 69
            return (Int(midi.rounded()) % 12 + 12) % 12
        }
    }

    private func analyze() {
        vDSP.multiply(buf, window, result: &fftIn)
        let half = n / 2
        fftRe.withUnsafeMutableBufferPointer { rp in
            fftIm.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                fftIn.withUnsafeMutableBufferPointer { xp in
                    xp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(fft, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                fftMag.withUnsafeMutableBufferPointer { mp in vDSP_zvabs(&split, 1, mp.baseAddress!, 1, vDSP_Length(half)) }
            }
        }
        let mags = fftMag
        var frame = [Double](repeating: 0, count: 12)
        var total = 0.0
        for k in 1..<n / 2 where binPC[k] >= 0 {
            let m = Double(mags[k])
            frame[binPC[k]] += m
            total += m
        }
        guard total > 1e-3 else { return }   // тиша — не впливає на тональність
        let decay = 0.993   // ~12 с пам'яті при ~12 кадрах/с
        for i in 0..<12 { chroma[i] = chroma[i] * decay + frame[i] / total }
        energy = energy * decay + 1
    }

    /// (назва тональності, «мінорність»: >0 — мінор, <0 — мажор, 0 — не ясно)
    func estimate() -> (name: String, minorness: Double) {
        guard energy > 30 else { return ("?", 0) }   // ще замало даних (~2,5 с)
        var bestMaj = -2.0, bestMin = -2.0, kMaj = 0, kMin = 0
        for k in 0..<12 {
            let rot = (0..<12).map { chroma[($0 + k) % 12] }
            let cMaj = Self.corr(rot, Self.major), cMin = Self.corr(rot, Self.minor)
            if cMaj > bestMaj { bestMaj = cMaj; kMaj = k }
            if cMin > bestMin { bestMin = cMin; kMin = k }
        }
        let minorness = bestMin - bestMaj
        let name = minorness > 0 ? Self.names[kMin] + "m" : Self.names[kMaj]
        return (name, minorness)
    }

    private static func corr(_ a: [Double], _ b: [Double]) -> Double {
        let ma = a.reduce(0, +) / 12, mb = b.reduce(0, +) / 12
        var num = 0.0, da = 0.0, db = 0.0
        for i in 0..<12 {
            num += (a[i] - ma) * (b[i] - mb)
            da += (a[i] - ma) * (a[i] - ma)
            db += (b[i] - mb) * (b[i] - mb)
        }
        return num / (sqrt(da * db) + 1e-12)
    }
}
