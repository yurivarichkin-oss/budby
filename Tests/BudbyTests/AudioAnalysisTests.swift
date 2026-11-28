import AVFoundation
import Foundation
import Testing
@testable import Budby

/// Синтетичний «трек»: бочка й малий на долі, хети на вісімках, випадкові збивки, акорд і шум.
private func drums(bpm: Double, seconds: Double = 20, rate: Double = 48_000) -> [Float] {
    let n = Int(rate * seconds), beat = rate * 60 / bpm
    var x = [Float](repeating: 0, count: n)
    var rng = SeededRandom(UInt64(bpm * 10))
    func hit(_ at: Int, _ f: Double, _ amp: Float, _ decay: Double, noise: Bool) {
        for k in 0..<Int(rate * 0.25) where at + k < n {
            let e = Float(exp(-Double(k) / (rate * decay)))
            x[at + k] += amp * e * (noise ? Float.random(in: -1...1, using: &rng) : Float(sin(2 * .pi * f * Double(k) / rate)))
        }
    }
    var b = 0
    while Double(b) * beat < Double(n) {
        let t = Int(Double(b) * beat)
        if b % 2 == 0 { hit(t, 55, 0.7, 0.05, noise: false) } else { hit(t, 0, 0.35, 0.03, noise: true) }
        hit(t, 0, 0.08, 0.004, noise: true)
        hit(t + Int(beat / 2), 0, 0.06, 0.004, noise: true)
        b += 1
    }
    for i in 0..<n { x[i] += 0.05 * Float(sin(2 * .pi * 220 * Double(i) / rate)) }
    return x
}

private func analyze(_ x: [Float], rate: Double = 48_000) -> MusicSnapshot {
    let a = MusicAnalyzer()
    var last = MusicSnapshot()
    a.onSnapshot = { last = $0 }
    var i = 0
    while i < x.count {
        let e = min(i + 512, x.count)
        x[i..<e].withUnsafeBufferPointer { a.process($0, rate: rate) }
        i = e
    }
    return last
}

@Suite("Аналіз звуку")
struct AudioAnalysisTests {
    @Test("Темп визначається точно", arguments: [78.0, 92, 115, 128, 137])
    func tempo(_ bpm: Double) {
        let s = analyze(drums(bpm: bpm))
        #expect(abs(s.bpm - bpm) < 2, "очікували \(bpm), отримали \(s.bpm)")
        #expect(s.beatStrength > 0.5)
    }

    @Test("Дуже швидкий біт — половина темпу або сам темп")
    func fastTempo() {
        let s = analyze(drums(bpm: 160))
        #expect(abs(s.bpm - 160) < 3 || abs(s.bpm - 80) < 2)
    }

    @Test("Тиша — гучність дуже низька, ритму нема")
    func silence() {
        let s = analyze([Float](repeating: 0, count: 48_000 * 6))
        #expect(s.loudnessDb < -55)
        #expect(s.beatStrength < 0.1)
    }

    private func chords(_ seq: [[Double]]) -> (name: String, minorness: Double) {
        let k = KeyDetector(), rate = 48_000.0
        for c in 0..<12 {
            let notes = seq[c % seq.count]
            for i in 0..<Int(rate) {
                let t = Double(i) / rate
                var s = 0.0
                for m in notes {
                    let f = 440 * pow(2, (m - 69) / 12)
                    s += sin(2 * .pi * f * t) + 0.3 * sin(4 * .pi * f * t)
                }
                k.push(Float(s * 0.1), rate: rate)
            }
        }
        return k.estimate()
    }

    @Test("Ля-мінор — мінор")
    func minorKey() {
        let r = chords([[57, 60, 64], [50, 53, 57], [52, 55, 59], [57, 60, 64]])
        #expect(r.minorness > 0.05)
        #expect(r.name == "Am")
    }

    @Test("До-мажор — мажор")
    func majorKey() {
        let r = chords([[48, 52, 55], [53, 57, 60], [55, 59, 62], [48, 52, 55]])
        #expect(r.minorness < -0.05)
        #expect(r.name == "C")
    }
}

@Suite("Кульмінації й розумна гучність")
struct ClimaxTests {
    /// Пишемо тимчасовий файл: тихий куплет → брейк → гучний приспів.
    private func writeTrack() throws -> URL {
        let rate = 44_100.0
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("budby-test-\(UUID()).caf")
        let fmt = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: fmt.settings)
        func section(_ seconds: Double, _ amp: Float, bright: Bool) throws {
            let n = AVAudioFrameCount(rate * seconds)
            let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: n)!
            buf.frameLength = n
            let p = buf.floatChannelData![0]
            for i in 0..<Int(n) {
                let t = Double(i) / rate
                var s = sin(2 * .pi * 110 * t) + 0.5 * sin(2 * .pi * 220 * t)
                if bright { s += 0.4 * sin(2 * .pi * 5_000 * t) }
                p[i] = amp * Float(s) / 2
            }
            try file.write(from: buf)
        }
        try section(40, 0.15, bright: false)   // куплет
        try section(10, 0.03, bright: false)   // брейк
        try section(25, 0.45, bright: true)    // приспів — кульмінація
        try section(10, 0.12, bright: false)   // кінець
        return url
    }

    @Test("Кульмінацію знайдено в приспіві після брейку")
    func findsClimax() async throws {
        let url = try writeTrack()
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: ClimaxAnalyzer.cacheURL(for: url))
        }
        let map = try #require(await ClimaxAnalyzer.analyze(url))
        #expect(!map.segments.isEmpty)
        let s = try #require(map.segments.first)
        #expect(s.start >= 45 && s.start <= 58, "початок \(s.start)")
        #expect(s.boostDb > 0 && s.boostDb <= ClimaxAnalyzer.maxBoostDb)
    }

    @Test("Підсилення плавно наростає й спадає")
    func boostRamp() {
        let map = ClimaxMap(segments: [.init(start: 60, end: 80, boostDb: 3)], duration: 120)
        #expect(map.boostDb(at: 30) == 0)
        #expect(map.boostDb(at: 70) == 3)
        #expect(map.boostDb(at: 100) == 0)
        // без стрибків: сусідні моменти відрізняються мало
        var prev = map.boostDb(at: 50)
        for i in 1...600 {
            let v = map.boostDb(at: 50 + Double(i) * 0.1)
            #expect(abs(v - prev) < 0.2)
            prev = v
        }
    }
}
