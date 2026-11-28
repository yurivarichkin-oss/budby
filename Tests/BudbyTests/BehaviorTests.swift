import Foundation
import Testing
@testable import Budby

@Suite("Рухи й реакції робота")
struct MotionTests {
    @Test("Кивки без стрибків між кадрами", arguments: [GenreKind.other, .rap, .rock, .electronic, .calm])
    func grooveIsSmooth(_ kind: GenreKind) {
        for (seed, energy) in [(11, 0.3), (2024, 0.9), (777, 0.6)] {
            var prev = GrooveMotion.at(phase: 0, t: 0, level: 0.8, energy: energy, seed: seed, kind: kind)
            for i in 1..<(60 * 240) {   // 4 хв при 120 BPM, 60 кадрів/с
                let t = Double(i) / 60
                let m = GrooveMotion.at(phase: t * 2, t: t, level: 0.8, energy: energy, seed: seed, kind: kind)
                #expect(abs(m.nod - prev.nod) < 0.3)
                #expect(abs(m.tilt - prev.tilt) < 0.2)
                #expect(abs(m.depth - prev.depth) < 0.3)
                prev = m
            }
        }
    }

    @Test("Кожна сценка закінчується спокійною позою", arguments: Reaction.allCases.filter { $0 != .thinking && $0 != .huh && $0 != .freeze && $0 != .aww })
    func reactionEndsNeutral(_ r: Reaction) {
        let end = r.pose(at: r.duration + 0.01)
        #expect(abs(end.dy) < 0.001 && abs(end.tilt) < 0.001 && abs(end.scale - 1) < 0.001)
        #expect(end.bubble < 0.01)
        #expect(r.duration > 0.5 && r.duration < 61)
    }

    @Test("Запуск і вимкнення: з темряви — до звичайного стану, і назад")
    func powerSequences() {
        let bootStart = PowerPose.boot(0), bootEnd = PowerPose.boot(PowerPose.bootDuration + 0.1)
        #expect(bootStart.eyeAlpha == 0 && bootStart.mute == 1)
        #expect(bootEnd.eyeAlpha == 1 && bootEnd.mute == 0)
        let off = PowerPose.shutdown(PowerPose.shutdownDuration)
        #expect(off.eyeAlpha == 0)
    }

    @Test("Детермінований випадок: однаковий seed — однакова послідовність")
    func seededRandom() {
        var a = SeededRandom(42), b = SeededRandom(42), c = SeededRandom(43)
        let x = (0..<5).map { _ in a.next() }, y = (0..<5).map { _ in b.next() }, z = (0..<5).map { _ in c.next() }
        #expect(x == y)
        #expect(x != z)
    }
}

@Suite("Треки, тексти, добірки")
struct ContentTests {
    @Test("Назви вкладок YouTube розбираються правильно")
    func parseTitles() {
        let a = NowPlaying.parseTitle("(3) Eminem - Stan (Long Version) ft. Dido - YouTube")
        #expect(a?.artist == "Eminem")
        #expect(a?.title.hasPrefix("Stan") == true)
        let b = NowPlaying.parseTitle("How You Remind Me • Nickelback • Silver Side Up - YouTube Music")
        #expect(b?.title == "How You Remind Me" && b?.artist == "Nickelback")
        let c = NowPlaying.parseTitle("Nickelback - How You Remind Me [OFFICIAL VIDEO] - YouTube")
        #expect(c?.title == "How You Remind Me")
        #expect(NowPlaying.parseTitle("YouTube Music") == nil)
    }

    @Test("Текст пісні: розбір LRC, очищення назви, «співають зараз»")
    func lyrics() {
        let lines = Lyrics.parse("[00:11.43] And this is how\n[00:15.89] \n[00:16.99] This is how you remind me\nnot a line")
        #expect(lines.count == 3)
        #expect(abs(lines[0].time - 11.43) < 0.001)
        #expect(lines[1].text.isEmpty)
        #expect(Lyrics.clean("How You Remind Me (Official Video)") == "How You Remind Me")
        #expect(Lyrics.clean("Song - 2011 Remaster") == "Song")
        #expect(Lyrics.clean("Без бою") == "Без бою")
    }

    @Test("Добірка: не більше 2 треків виконавця і не підряд")
    func diverseMix() {
        let input = (0..<40).map { i in
            LibraryTrack(id: "\(i)", title: "T\(i)", artist: ["A", "B", "C", "D"][i % 3 == 0 ? 0 : i % 4], duration: 200, thumbnail: nil)
        }
        let out = Recommender.diverse(input)
        #expect(out.count <= 30)
        let counts = Dictionary(grouping: out, by: { $0.artist ?? "" }).mapValues(\.count)
        #expect(counts.values.allSatisfy { $0 <= 2 })
        for (a, b) in zip(out, out.dropFirst()) where out.count > 1 && counts.count > 1 {
            #expect(a.artist != b.artist)
        }
    }

    @Test("Команди браузера: гучність обмежена 0…100")
    func browserCommands() {
        #expect(BrowserCommand.volume(150).js.contains("'100'"))
        #expect(BrowserCommand.volume(-5).js.contains("'0'"))
        #expect(BrowserCommand.seek(-3).js.contains("currentTime=0"))
    }

    @Test("Жанр → манера рухів")
    func genres() {
        #expect(GenreBias(genre: "Hip-Hop/Rap").kind == .rap)
        #expect(GenreBias(genre: "Hard Rock").kind == .rock)
        #expect(GenreBias(genre: "Dance").kind == .electronic)
        #expect(GenreBias(genre: "Soundtrack").kind == .calm)
        #expect(GenreBias(genre: nil).kind == .other)
    }
}

@Suite("Звички й підсумок тижня")
struct ListeningTests {
    private func play(_ daysAgo: Double, _ hour: Int, _ title: String, _ artist: String, _ genre: String, _ secs: Double = 200) -> ListeningLog.Play {
        let day = Calendar.current.startOfDay(for: Date().addingTimeInterval(-daysAgo * 86_400))
        return .init(at: day.addingTimeInterval(Double(hour) * 3600), title: title, artist: artist, genre: genre,
                     seconds: secs, source: "test")
    }

    @Test("Підсумок тижня: години, топ виконавців, нові треки")
    func week() {
        // час — відносно «зараз», щоб тест не залежав від того, о котрій його запускають
        func ago(_ days: Double, _ title: String, _ artist: String, _ genre: String) -> ListeningLog.Play {
            .init(at: Date().addingTimeInterval(-days * 86_400 - 3600), title: title, artist: artist, genre: genre,
                  seconds: 200, source: "test")
        }
        var plays: [ListeningLog.Play] = []
        for d in 0..<5 { plays.append(ago(Double(d), "Change", "Deftones", "Rock")) }
        plays.append(ago(1, "Stan", "Eminem", "Hip-Hop/Rap"))
        plays.append(ago(30, "Old", "Someone", "Pop"))   // місяць тому — не в тижні
        let w = ListeningLog(plays: plays).week()
        #expect(w.tracks == 6)
        #expect(w.topArtists.first?.0 == "Deftones")
        #expect(w.topGenre == "Rock")
        #expect(abs(w.hours - 6 * 200 / 3600) < 0.01)
        #expect(w.discoveries == 2)
    }

    @Test("Звичка: улюблений жанр у цю частину доби")
    func habit() {
        let evening = Calendar.current.date(bySettingHour: 20, minute: 0, second: 0, of: Date())!
        let plays = (0..<7).map { play(Double($0), 20, "S\($0)", "Nirvana", "Rock") }
        #expect(ListeningLog(plays: plays).habitGenre(at: evening) == "Rock")
        #expect(ListeningLog(plays: Array(plays.prefix(3))).habitGenre(at: evening) == nil)   // ще не звичка
    }

    @Test("«N-й раз за день» рахує сьогоднішні прослуховування")
    func timesToday() {
        let h = Calendar.current.component(.hour, from: Date())
        let plays = [play(0, max(0, h - 1), "X", "A", "Pop"), play(0, max(0, h - 1), "X", "A", "Pop"), play(1, 10, "X", "A", "Pop")]
        #expect(ListeningLog(plays: plays).timesToday("X", "A") == 3)
    }
}

@Suite("Мова й репліки")
struct LanguageTests {
    @Test("Переклад: у кожному рядку стільки ж підстановок, скільки в оригіналі, і без кирилиці")
    func dictionary() {
        let cyrillic = try! Regex("[А-Яа-яЇїІіЄєҐґ]")
        for (k, v) in English.strings {
            #expect(k.components(separatedBy: "%@").count == v.components(separatedBy: "%@").count, "\(k)")
            if v != "Українська" { #expect(v.firstMatch(of: cyrillic) == nil, "\(v)") }
        }
    }

    @Test("Підстановки в L() заповнюються по черзі")
    func substitution() {
        UserDefaults.standard.set("uk", forKey: "language")
        #expect(L("%@ з %@ треків · %@", "3", "10", "5 МБ") == "3 з 10 треків · 5 МБ")
        UserDefaults.standard.set("en", forKey: "language")
        #expect(L("%@ з %@ треків · %@", "3", "10", "5 MB") == "3 of 10 tracks · 5 MB")
        UserDefaults.standard.removeObject(forKey: "language")
    }

    @Test("Репліки є для кожної події обома мовами")
    func phrases() {
        let events: [Phrases.Event] = [.like, .unlike, .quickSkip, .shuffleOn, .shuffleOff, .repeatOne, .repeatAll, .louder,
                                       .quieter, .offline, .settings, .search, .connected, .smartVolumeOn, .pausedAtClimax,
                                       .sleepTimer, .goodNight, .repeatToday(3), .habit("вечірній", "Rock"), .friday,
                                       .welcomeBack, .weeklyReady, .morning] + MixMood.allCases.map { .moodPicked($0) }
        for lang in ["uk", "en"] {
            UserDefaults.standard.set(lang, forKey: "language")
            for e in events { #expect(!Phrases.line(for: e).isEmpty) }
            for h in [7, 14, 20, 2] {
                let d = Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: Date())!
                #expect(!Phrases.greeting(d).isEmpty)
            }
            #expect(!Phrases.farewells.isEmpty)
        }
        UserDefaults.standard.removeObject(forKey: "language")
    }

    @Test("Нещодавні налаштування: розбір і порядок")
    func recentSettings() {
        #expect(RecentSettings.list("smartVolume,cacheLimit,bogus") == [.smartVolume, .cacheLimit])
    }
}

@Suite("Оновлення")
struct UpdaterTests {
    @Test("Порівняння версій Budby і yt-dlp")
    func versions() {
        #expect(Updater.isNewer("1.0.1", than: "1.0.0"))
        #expect(Updater.isNewer("1.0.10", than: "1.0.9"))
        #expect(Updater.isNewer("2.0", than: "1.9.9"))
        #expect(!Updater.isNewer("1.0.0", than: "1.0.0"))
        #expect(!Updater.isNewer("1.0", than: "1.0.0"))
        #expect(Updater.isNewer("2026.12.01", than: "2026.11.23"))
        #expect(!Updater.isNewer("2026.11.23", than: "2026.11.23"))
    }

    @Test("Контрольна сума файлу (SHA-256)")
    func checksum() throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("budby-sum-\(UUID())")
        try Data("budby".utf8).write(to: f)
        defer { try? FileManager.default.removeItem(at: f) }
        #expect(try Updater.sha256(f) == "3d17a083e635cc8204a4fe456ccc28c37dbd9618f743a15fe12f6563f757e4d6")
    }
}
