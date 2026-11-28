import Foundation

/// Журнал прослуховувань: що, коли й скільки слухав (Budby, браузер, Spotify). Лише локально.
/// Потрібен для звичок («третій раз за день») і підсумку тижня.
final class ListeningLog {
    struct Play: Codable {
        var at: Date
        var title: String
        var artist: String?
        var genre: String?
        var seconds: Double      // скільки реально грало
        var source: String
    }

    static let shared = ListeningLog()
    private let url = YTDLP.supportDir.appendingPathComponent("listening.json")
    private(set) var plays: [Play] = []
    private var persist = true

    /// Для тестів: журнал у пам'яті, без читання й запису на диск.
    init(plays: [Play]) {
        self.plays = plays
        persist = false
    }
    private var current: (play: Play, started: Date)?

    init() {
        if let d = try? Data(contentsOf: url), let p = try? JSONDecoder().decode([Play].self, from: d) { plays = p }
    }

    /// Почав грати новий трек (попередній — зараховуємо зі справжньою тривалістю).
    func started(title: String, artist: String?, genre: String?, source: String) {
        finish()
        current = (Play(at: Date(), title: title, artist: artist, genre: genre, seconds: 0, source: source), Date())
    }

    /// Жанр став відомий пізніше (каталог iTunes).
    func updateGenre(_ g: String?) { if let g { current?.play.genre = g } }

    func finish() {
        guard var c = current else { return }
        c.play.seconds = min(Date().timeIntervalSince(c.started), 20 * 60)
        current = nil
        guard c.play.seconds >= 20 else { return }   // кілька секунд — не прослуховування
        plays.append(c.play)
        // зберігаємо останні ~90 днів
        let cutoff = Date().addingTimeInterval(-90 * 86_400)
        plays.removeAll { $0.at < cutoff }
        if persist, let d = try? JSONEncoder().encode(plays) { try? d.write(to: url) }
    }

    // MARK: - Звички

    /// Скільки разів цей трек грав сьогодні (разом із поточним).
    func timesToday(_ title: String, _ artist: String?) -> Int {
        let start = Calendar.current.startOfDay(for: Date())
        return plays.filter { $0.at >= start && $0.title == title && $0.artist == artist }.count + 1
    }

    enum DayPart: String { case morning = "ранковий", day = "денний", evening = "вечірній", night = "нічний" }

    static func part(_ d: Date) -> DayPart {
        switch Calendar.current.component(.hour, from: d) {
        case 5..<12: .morning
        case 12..<18: .day
        case 18..<23: .evening
        default: .night
        }
    }

    /// Улюблений жанр саме в цю частину доби (якщо звичка вже є — ≥ 6 прослуховувань).
    func habitGenre(at d: Date = Date()) -> String? {
        let part = Self.part(d)
        let counts = Dictionary(grouping: plays.filter { Self.part($0.at) == part && $0.genre != nil }, by: { $0.genre! })
            .mapValues(\.count)
        guard let top = counts.max(by: { $0.value < $1.value }), top.value >= 6 else { return nil }
        return top.key
    }

    // MARK: - Підсумок тижня

    struct Week {
        var hours: Double
        var tracks: Int
        var topArtists: [(String, Int)]
        var topGenre: String?
        var busiestDay: String?
        var discoveries: Int
    }

    func week(ending end: Date = Date()) -> Week {
        let start = end.addingTimeInterval(-7 * 86_400)
        let w = plays.filter { $0.at >= start && $0.at <= end }
        let earlier = Set(plays.filter { $0.at < start }.map { $0.title + "|" + ($0.artist ?? "") })
        let artists = Dictionary(grouping: w.compactMap(\.artist), by: { $0 }).mapValues(\.count)
            .sorted { $0.value > $1.value }.prefix(3).map { ($0.key, $0.value) }
        let genre = Dictionary(grouping: w.compactMap(\.genre), by: { $0 }).mapValues(\.count).max { $0.value < $1.value }?.key
        let f = DateFormatter()
        f.locale = Locale(identifier: AppLanguage.isEnglish ? "en_US" : "uk_UA")
        f.dateFormat = "EEEE"
        let day = Dictionary(grouping: w, by: { f.string(from: $0.at) }).mapValues { $0.reduce(0) { $0 + $1.seconds } }
            .max { $0.value < $1.value }?.key
        let fresh = Set(w.map { $0.title + "|" + ($0.artist ?? "") }).subtracting(earlier).count
        return Week(hours: w.reduce(0) { $0 + $1.seconds } / 3600, tracks: w.count, topArtists: Array(artists),
                    topGenre: genre, busiestDay: day, discoveries: fresh)
    }
}
