import Foundation

/// Що слухали в Budby: скільки разів, що дослухали, що пропустили. Лише локально.
final class PlayHistory {
    struct Entry: Codable {
        var id: String, title: String, artist: String?
        var plays = 0, completes = 0, skips = 0
        var last = Date()
    }

    static let shared = PlayHistory()
    private let url = YTDLP.supportDir.appendingPathComponent("history.json")
    private(set) var entries: [String: Entry] = [:]

    init() {
        if let d = try? Data(contentsOf: url), let e = try? JSONDecoder().decode([String: Entry].self, from: d) { entries = e }
    }

    /// fraction — яку частину треку дослухали перед тим, як він змінився.
    func record(_ t: LibraryTrack, fraction: Double) {
        var e = entries[t.id] ?? Entry(id: t.id, title: t.title, artist: t.artist)
        e.plays += 1
        if fraction > 0.6 { e.completes += 1 }
        if fraction < 0.35 { e.skips += 1 }
        e.last = Date()
        entries[t.id] = e
        if let d = try? JSONEncoder().encode(entries) { try? d.write(to: url) }
    }
}

/// Настрій добірки — хмаринки довкола робота.
enum MixMood: String, CaseIterable, Identifiable {
    case energy, calm, fun, focus, sad
    var id: String { rawValue }
    var emoji: String { switch self { case .energy: "🔥"; case .calm: "😌"; case .fun: "🎉"; case .focus: "🎯"; case .sad: "🥺" } }
    var title: String { switch self { case .energy: L("Енергія"); case .calm: L("Спокій"); case .fun: L("Кайф"); case .focus: L("Фокус"); case .sad: L("Сум") } }
    /// Відповідні настрої в YouTube Music.
    var youtube: [String] {
        switch self {
        case .energy: ["Energize", "Workout"]
        case .calm: ["Chill"]
        case .fun: ["Feel good", "Party"]
        case .focus: ["Focus"]
        case .sad: ["Sad"]
        }
    }
}

/// Добірка «✨ Від Budby»: улюблені виконавці → «радіо» YouTube Music від їхніх треків → нове для тебе.
enum Recommender {
    static func mix(liked: [LibraryTrack], known: Set<String>, mood: MixMood? = nil) async -> [LibraryTrack] {
        let remote = (try? await YTMusicAPI.history()) ?? []

        // 1) вага виконавців: що слухав у Budby (з урахуванням пропусків), історія YouTube Music, лайки
        var artistScore: [String: Double] = [:]
        var bestTrack: [String: (LibraryTrack, Double)] = [:]
        func add(_ t: LibraryTrack, _ w: Double) {
            guard let a = t.artist?.lowercased(), !a.isEmpty, w > 0 else { return }
            artistScore[a, default: 0] += w
            if w > (bestTrack[a]?.1 ?? 0) { bestTrack[a] = (t, w) }
        }
        for e in PlayHistory.shared.entries.values {
            let days = Date().timeIntervalSince(e.last) / 86_400
            let w = (Double(e.plays) + Double(e.completes) - 1.5 * Double(e.skips)) * exp(-days / 30)
            add(LibraryTrack(id: e.id, title: e.title, artist: e.artist, duration: 0, thumbnail: nil), w)
        }
        for (i, t) in remote.prefix(150).enumerated() { add(t, 0.8 * exp(-Double(i) / 60)) }
        for (i, t) in liked.prefix(150).enumerated() { add(t, 1.0 * exp(-Double(i) / 50)) }
        guard !artistScore.isEmpty else { return [] }

        // 2) насіння: 5 виконавців із топ-10, щоразу трохи інші (щоб кожна добірка була новою)
        let top = artistScore.sorted { $0.value > $1.value }.prefix(10)
        var pool = Array(top), seeds: [LibraryTrack] = []
        while seeds.count < 5, !pool.isEmpty {
            let total = pool.reduce(0) { $0 + $1.value }
            var r = Double.random(in: 0..<total)
            let i = pool.firstIndex { r -= $0.value; return r < 0 } ?? 0
            if let t = bestTrack[pool[i].key]?.0 { seeds.append(t) }
            pool.remove(at: i)
        }

        // 3) «радіо» від кожного насіння паралельно
        let radios = await withTaskGroup(of: [LibraryTrack].self) { g in
            for s in seeds { g.addTask { (try? await YTMusicAPI.radio(s.id)) ?? [] } }
            var all: [[LibraryTrack]] = []
            for await r in g { all.append(r) }
            return all
        }

        let knownAll = known.union(remote.map(\.id)).union(liked.map(\.id))
        let knownTitles = Set((remote + liked).map { key($0) })

        // під настрій: треки з офіційних добірок YouTube Music для цього настрою, підлаштовані під твій смак
        if let mood {
            let pool = await moodPool(mood)
            let radioArtists = Set(radios.flatMap { $0 }.compactMap { $0.artist?.lowercased() })
            let maxTaste = artistScore.values.max() ?? 1
            var score: [String: (LibraryTrack, Double)] = [:]
            for t in pool where !knownAll.contains(t.id) && !knownTitles.contains(key(t)) {
                let a = t.artist?.lowercased() ?? ""
                let taste = 2.5 * (artistScore[a] ?? 0) / maxTaste + (radioArtists.contains(a) ? 1.5 : 0)
                score[key(t), default: (t, Double.random(in: 0..<0.5))].1 += 1 + taste
            }
            // радіо твоїх виконавців, якщо ці виконавці трапляються й у настрої
            let poolArtists = Set(pool.compactMap { $0.artist?.lowercased() })
            for t in radios.flatMap({ $0 }) where poolArtists.contains(t.artist?.lowercased() ?? "")
                && !knownAll.contains(t.id) && !knownTitles.contains(key(t)) {
                score[key(t), default: (t, 0)].1 += 2
            }
            return diverse(score.values.sorted { $0.1 > $1.1 }.map(\.0))
        }

        // 4) кандидати: що частіше трапляється в різних радіо — то краще; нове — ще краще
        var score: [String: (LibraryTrack, Double)] = [:]
        for radio in radios {
            var seen = Set<String>()
            for (pos, t) in radio.enumerated() where !knownAll.contains(t.id) && !knownTitles.contains(key(t)) {
                guard seen.insert(key(t)).inserted else { continue }
                let fresh = artistScore[t.artist?.lowercased() ?? ""] == nil ? 0.6 : 0
                let s = 1 + fresh + 0.5 * exp(-Double(pos) / 15) + Double.random(in: 0..<0.3)
                score[key(t), default: (t, 0)].1 += s
            }
        }

        return diverse(score.values.sorted { $0.1 > $1.1 }.map(\.0))
    }

    /// Не більше 2 треків одного виконавця, і не підряд; 30 треків.
    private static func diverse(_ sorted: [LibraryTrack]) -> [LibraryTrack] {
        var perArtist: [String: Int] = [:]
        let ranked = sorted.filter {
            let a = $0.artist?.lowercased() ?? ""
            perArtist[a, default: 0] += 1
            return perArtist[a]! <= 2
        }.prefix(30)
        var out: [LibraryTrack] = [], rest = Array(ranked)
        while !rest.isEmpty {
            let i = rest.firstIndex { $0.artist != out.last?.artist } ?? 0
            out.append(rest.remove(at: i))
        }
        return out
    }

    /// Треки з кількох випадкових офіційних добірок настрою (паралельно).
    private static func moodPool(_ mood: MixMood) async -> [LibraryTrack] {
        var ids: [String] = []
        for name in mood.youtube {
            ids += Array(((try? await YTMusicAPI.moodPlaylists(name)) ?? []).prefix(40).shuffled().prefix(6 / mood.youtube.count + 1))
        }
        return await withTaskGroup(of: [LibraryTrack].self) { g in
            for id in ids { g.addTask { (try? await YTMusicAPI.playlistTracks(id)) ?? [] } }
            var all: [LibraryTrack] = []
            for await r in g { all += r }
            return all
        }
    }

    private static func key(_ t: LibraryTrack) -> String {
        (t.title + "|" + (t.artist ?? "")).lowercased()
    }
}
