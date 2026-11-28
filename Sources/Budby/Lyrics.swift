import Foundation

/// Синхронізовані тексти пісень з LRCLIB (відкрита безкоштовна база, рядки з часом).
@MainActor
final class Lyrics: ObservableObject {
    struct Line: Identifiable, Hashable { let id: Int; let time: Double; let text: String }

    @Published private(set) var lines: [Line] = []
    @Published private(set) var loading = false
    @Published private(set) var key = ""
    /// Для якого треку (ключ) тексту немає — щоб показати «тексту не знайшлося».
    @Published private(set) var missing = false

    private let dir = YTDLP.supportDir.appendingPathComponent("lyrics")

    /// Завантажити текст для треку (з кешу або з LRCLIB).
    func load(title: String, artist: String?, duration: Double, key newKey: String) {
        guard newKey != key else { return }
        key = newKey
        lines = []; missing = false
        let cleanTitle = Self.clean(title)
        let file = dir.appendingPathComponent("\(Self.hash(newKey)).lrc")
        if let cached = try? String(contentsOf: file, encoding: .utf8) {
            lines = Self.parse(cached); missing = lines.isEmpty
            return
        }
        loading = true
        Task {
            let lrc = await Self.fetch(title: cleanTitle, artist: artist, duration: duration) ?? ""
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? lrc.write(to: file, atomically: true, encoding: .utf8)   // навіть «нема» — щоб не шукати щоразу
            guard key == newKey else { return }
            lines = Self.parse(lrc)
            missing = lines.isEmpty
            loading = false
        }
    }

    /// Рядок, що звучить у момент t (і чи справді там співають — не порожній рядок).
    func index(at t: Double) -> Int? {
        guard let i = lines.lastIndex(where: { $0.time <= t + 0.15 }) else { return nil }
        return i
    }

    func isSinging(at t: Double) -> Bool {
        guard let i = index(at: t) else { return false }
        let l = lines[i]
        let next = i + 1 < lines.count ? lines[i + 1].time : l.time + 6
        return !l.text.isEmpty && t < min(next, l.time + 8)
    }

    // MARK: - LRCLIB

    private static func fetch(title: String, artist: String?, duration: Double) async -> String? {
        // 1) точний запит: назва + виконавець + тривалість
        if let artist, duration > 0 {
            var c = URLComponents(string: "https://lrclib.net/api/get")!
            c.queryItems = [.init(name: "artist_name", value: artist), .init(name: "track_name", value: title),
                            .init(name: "duration", value: String(Int(duration.rounded())))]
            if let j = await json(c.url) as? [String: Any], let s = j["syncedLyrics"] as? String, !s.isEmpty { return s }
        }
        // 2) пошук — версія, найближча за тривалістю
        var c = URLComponents(string: "https://lrclib.net/api/search")!
        c.queryItems = [.init(name: "q", value: [artist, title].compactMap { $0 }.joined(separator: " "))]
        guard let arr = await json(c.url) as? [[String: Any]] else { return nil }
        let synced = arr.filter { ($0["syncedLyrics"] as? String)?.isEmpty == false }
        let best = synced.min { a, b in
            abs((a["duration"] as? Double ?? 0) - duration) < abs((b["duration"] as? Double ?? 0) - duration)
        }
        guard let best, duration == 0 || abs((best["duration"] as? Double ?? 0) - duration) < 8 else { return nil }
        return best["syncedLyrics"] as? String
    }

    private static func json(_ url: URL?) async -> Any? {
        guard let url else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Budby (macOS music companion)", forHTTPHeaderField: "User-Agent")
        guard let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: d)
    }

    /// «[01:23.45] текст» → рядки з часом.
    nonisolated static func parse(_ lrc: String) -> [Line] {
        var out: [Line] = []
        for raw in lrc.split(separator: "\n", omittingEmptySubsequences: false) {
            let s = String(raw)
            guard s.hasPrefix("["), let close = s.firstIndex(of: "]") else { continue }
            let stamp = s[s.index(after: s.startIndex)..<close].split(separator: ":")
            guard stamp.count == 2, let m = Double(stamp[0]), let sec = Double(stamp[1]) else { continue }
            out.append(Line(id: out.count, time: m * 60 + sec,
                            text: String(s[s.index(after: close)...]).trimmingCharacters(in: .whitespaces)))
        }
        return out
    }

    /// Без «(Remastered 2011)», «(Official Video)», «[Live]», «- Remaster» тощо.
    nonisolated static func clean(_ t: String) -> String {
        var s = t.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*(remaster|official|video|audio|lyric|live|version|edit|mix|feat|ft\.)[^\)\]]*[\)\]]"#,
                                       with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"\s+-\s+.*(remaster|version|edit).*$"#, with: "", options: [.regularExpression, .caseInsensitive])
        return s.trimmingCharacters(in: .whitespaces)
    }

    nonisolated private static func hash(_ s: String) -> UInt64 { s.utf8.reduce(UInt64(5381)) { ($0 &* 33) &+ UInt64($1) } }
}
