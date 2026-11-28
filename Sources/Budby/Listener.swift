import AppKit
import CoreGraphics
import Foundation

/// Слухає системний звук і керує настроєм робота.
final class Listener {
    private let face: FaceModel
    private let tap = SystemAudioTap()
    private let analyzer = MusicAnalyzer()
    private let nowPlaying = NowPlaying()
    private var bias = GenreBias(genre: nil)

    // стан «мозку»
    private var silentSince: Date? = Date()
    private var candidate: Mood = .idle
    private var candidateSince = Date()
    private var playingSince: Date?
    /// Відколи тиша (для рідшого опитування браузера); читається з черги опитування.
    private(set) var quietSince: Date?
    private var lastReaction = Date.distantPast

    private let player: AppPlayer
    private var appTrack: LibraryTrack?
    let lyrics: Lyrics
    private var lastLine = -1

    init(face: FaceModel, player: AppPlayer, lyrics: Lyrics) {
        self.face = face
        self.player = player
        self.lyrics = lyrics
        tap.onSamples = { [analyzer] x, rate in analyzer.process(x, rate: rate) }
        analyzer.onSnapshot = { [weak self] s in
            DispatchQueue.main.async { self?.update(s) }
        }
        nowPlaying.onChange = { [weak self] t in self?.trackChanged(t) }
        nowPlaying.isQuiet = { [weak self] in
            guard let since = self?.quietSince else { return false }
            return Date().timeIntervalSince(since) > 15
        }
        nowPlaying.onHint = { [weak self] h in self?.face.nowPlayingHint = h }
        face.sendCommand = { [nowPlaying] cmd in nowPlaying.send(cmd) }
        // заграло в Budby — браузер на паузу, показуємо вкладку «Budby»
        MainActor.assumeIsolated {   // Listener створюється на головному потоці
            player.onStartedPlaying = { [weak self] in
                guard let self else { return }
                self.face.show(.app)
                if let np = self.face.nowPlaying, np.isPlaying, np.canControl { self.face.control(.toggle) }
            }
            player.onTrackChange = { [weak self] t in self?.appTrackChanged(t) }
            player.onEvent = { [weak self] e in
                if case .pausedAtClimax = e { self?.face.getAngry(); return }
                // лайк, перемішування, налаштування — частіше; пропуски й пошук — рідше
                let chance: Double = switch e { case .quickSkip, .search: 0.35; case .like, .connected: 0.7; default: 0.55 }
                self?.face.comment(e, chance: chance)
            }
            player.onBoost = { [weak self] b in self?.face.climax = b }
        }
    }

    func start() {
        nowPlaying.start()
        // ритм дня: нічне позіхання, засинання, коли Mac довго без руху, «о, ти повернувся!»
        rhythmTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.dayRhythm() }
        do {
            try tap.start()
            face.listenState = .listening
        } catch {
            face.listenState = .failed(error.localizedDescription)
        }
    }

    static func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Від звуку до настрою

    private var rhythmTimer: Timer?
    private var idleSlept = false
    private var lastHabit = ""
    private var lastBeatTime = Date.distantPast
    private var energy = 0.3
    private var trackStart = Date()
    private var lastLog = Date.distantPast
    private var lastLatencyLog = Date.distantPast
    private lazy var logFile: FileHandle? = Self.openLog()

    private func update(_ s: MusicSnapshot) {
        let now = Date()
        let silent = s.loudnessDb < -55
        let rhythmic = s.beatStrength > 0.15 && s.bpm > 0

        face.level = silent ? 0 : s.level
        updateSinging(silent: silent)
        // лише справді сильні удари і не частіше ніж раз на ~0,3 с
        if s.punch > 0.6, s.punchTime.timeIntervalSinceReferenceDate > face.punchTime + 0.3 {
            face.punchTime = s.punchTime.timeIntervalSinceReferenceDate + tap.outputLatency + 0.02
            face.punch = s.punch
        }
        if rhythmic {
            face.beatTime = s.beatTime
            if s.beatTime != lastBeatTime {   // новий вимір біту (двічі на секунду)
                lastBeatTime = s.beatTime
                // реп, хіп-хоп, рок, метал — киваємо через долю; дуже швидкий біт — теж
                // через долю — лише на швидкому біті (реп на 85–100 BPM киваємо на кожну долю)
                let half = (bias.halfTime && s.bpm >= 110) || s.bpm > 150
                // звук доходить до вух пізніше, ніж ми його чуємо (особливо Bluetooth) — зсуваємо долю
                let heard = s.beatTime.addingTimeInterval(tap.outputLatency + 0.02)
                face.syncBeat(bpm: half ? s.bpm / 2 : s.bpm, beatTime: heard)
                if abs(face.bpm - s.bpm) >= 1 { face.bpm = s.bpm.rounded() }
            }
        } else {
            face.beatTime = nil
        }

        // енергія треку 0…1: гучність, чіткість ритму, темп
        // звук приходить до регулятора гучності: мастеринг зазвичай −6…−20 дБ
        let loud = clamp((s.loudnessDb + 22) / 14)
        let tempo = clamp((s.bpm - 70) / 80)
        let rawEnergy = 0.5 * loud + 0.35 * clamp(s.beatStrength / 0.6) + 0.15 * tempo
        // усереднення ~6 с: настрій тримається за характер фрагмента, а не за окремий удар
        if !silent {
            let fresh = silentSince == nil && now.timeIntervalSince(trackStart) < 6
            energy += (rawEnergy - energy) * (fresh ? 0.03 : 0.006)
        }
        face.energy = energy

        // гістерезис: увійти в «качає» важче, ніж у ньому лишитися
        let next: Mood
        let vibeLine = face.mood == .vibing ? 0.42 : 0.5
        if energy + bias.energy > vibeLine {
            next = .vibing   // енергійний трек «качає» навіть у мінорі (фонк, реп, рок)
        } else if s.minorness > 0.03 + bias.valence {
            next = .sad      // спокійний і мінорний
        } else {
            next = .happy
        }

        // журнал аналізу — лише для налаштування (defaults write app.budby.player debugLog -bool YES)
        if Self.debugLog, now.timeIntervalSince(lastLog) >= 1 {
            lastLog = now
            writeLog(String(format: "db=%.1f bpm=%.1f rhythm=%.2f bright=%.3f key=%@ minor=%+.3f raw=%.2f energy=%.2f next=%@ mood=%@ auto=%@ track=%@ genre=%@",
                            s.loudnessDb, s.bpm, s.beatStrength, s.brightness, s.key, s.minorness, rawEnergy, energy,
                            silent ? "silence" : next.rawValue, face.mood.rawValue, face.auto ? "1" : "0",
                            face.nowPlaying?.display ?? "-", face.nowPlaying?.genre ?? "-"))
            if now.timeIntervalSince(lastLatencyLog) > 30 {
                lastLatencyLog = now
                writeLog(String(format: "output latency %.0f ms", tap.outputLatency * 1000))
            }
        }

        quietSince = silent ? (quietSince ?? now) : nil   // для рідшого опитування браузера — завжди, не лише в авто
        guard face.auto else { return }

        // тиша: коротка сценка «пауза», далі спокій, згодом сон
        if silent {
            if silentSince == nil { silentSince = now }
            let quiet = now.timeIntervalSince(silentSince!)
            if quiet > 0.7, let since = playingSince, silentSince!.timeIntervalSince(since) > 4 {
                playingSince = nil
                ListeningLog.shared.finish()
                reactIfFree(Reaction.paused, now: now)
            }
            // засинає після 40 с тиші — якщо його щойно не розбудили й курсор не поруч
            let awake = Date().timeIntervalSinceReferenceDate < face.awakeUntil
            if quiet > 40 && !awake { face.setMood(.sleepy) } else if quiet > 2.5 && face.mood != .sleepy {
                // вранці бадьорий: замість спокою — радісний
                let h = Calendar.current.component(.hour, from: Date())
                face.setMood((6..<11).contains(h) ? .happy : .idle)
            }
            if quiet > 2.5 { energy = 0.3 }
            return
        }

        // музика знову грає після паузи
        if let since = silentSince {
            trackStart = now
            if now.timeIntervalSince(since) > 1.5 {
                // якщо одразу ж зміниться назва треку — trackChanged покаже реакцію на новий трек
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                    guard let self, self.playingSince != nil else { return }
                    self.reactIfFree(Reaction.resumed, now: Date())
                }
            }
            silentSince = nil
        }
        if playingSince == nil { playingSince = now }
        if face.reaction != nil { return }   // поки триває сценка — настрій не перемикаємо

        // змінюємо настрій, лише якщо новий тримається ~3 с
        if next != candidate {
            candidate = next
            candidateSince = now
        }
        let hold: TimeInterval = face.mood == .idle || face.mood == .sleepy || face.mood == .surprised ? 1.5 : 3
        if now.timeIntervalSince(candidateSince) > hold { face.setMood(candidate) }
    }

    private func clamp(_ x: Double) -> Double { min(1, max(0, x)) }

    private static let debugLog = UserDefaults.standard.bool(forKey: "debugLog")

    // MARK: - Підспівування (за таймінгом тексту пісні)

    private func updateSinging(silent: Bool) {
        let (pos, active): (Double, Bool) = MainActor.assumeIsolated {
            if player.isPlaying { return (player.currentTime(), true) }
            if let np = face.nowPlaying, np.isPlaying { return (np.livePosition(), true) }
            return (0, false)
        }
        let on = MainActor.assumeIsolated { active && !silent && lyrics.isSinging(at: pos) }
        face.singing += ((on ? 1 : 0) - face.singing) * 0.12
        if on, let i = MainActor.assumeIsolated({ lyrics.index(at: pos) }), i != lastLine {
            lastLine = i
            face.lineStart = Date().timeIntervalSinceReferenceDate   // новий рядок — легенько піднімає голову
        }
    }

    // MARK: - Ритм дня

    private var musicOn: Bool { (face.nowPlaying?.isPlaying ?? false) || MainActor.assumeIsolated { player.isPlaying } }

    private func dayRhythm() {
        let h = Calendar.current.component(.hour, from: Date())
        // скільки секунд Mac без руху (миша, клавіатура)
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        if idle > 300, !musicOn, face.power == .on {
            if face.mood != .sleepy { face.setMood(.sleepy) }
            idleSlept = true
        } else if idleSlept, idle < 5 {
            idleSlept = false
            if face.mood == .sleepy {
                face.setMood(.idle)
                face.react(.wakeUp)
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { [weak self] in self?.face.comment(.welcomeBack, chance: 0.8) }
            }
        }
        // пізно вночі інколи позіхає (не під час музики)
        if (h >= 23 || h < 5), !musicOn, face.reaction == nil, face.power == .on, face.mood != .sleepy,
           Double.random(in: 0..<1) < 0.08 {
            face.react(.yawn)
        }
    }

    // MARK: - Звички

    /// Новий трек: у журнал, і, можливо, коментар про звичку.
    private func noteTrack(title: String, artist: String?, genre: String?, source: String) {
        ListeningLog.shared.started(title: title, artist: artist, genre: genre, source: source)
        let n = ListeningLog.shared.timesToday(title, artist)
        if n >= 3 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.face.comment(.repeatToday(n), chance: 0.75) }
        }
    }

    /// Жанр став відомий — якщо це твоя звичка в цю частину доби, інколи підмічає.
    private func noteGenre(_ g: String?) {
        ListeningLog.shared.updateGenre(g)
        guard let g, g == ListeningLog.shared.habitGenre() else { return }
        let part = ListeningLog.part(Date())
        let key = "\(Calendar.current.startOfDay(for: Date()))|\(part.rawValue)|\(g)"
        guard key != lastHabit else { return }
        lastHabit = key
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            self?.face.comment(.habit(part.rawValue, g), chance: 0.5)
        }
    }

    /// Новий трек: швидше «забуваємо» попередній і враховуємо жанр.
    private func trackChanged(_ t: NowPlayingTrack?) {
        let prev = face.nowPlaying
        let newTrack = t != nil && (t?.title != prev?.title || t?.artist != prev?.artist)
        face.nowPlaying = t
        // зовнішнє джерело заграло — Budby на паузу, показуємо вкладку «Браузер»
        if let t, t.isPlaying, newTrack {
            noteTrack(title: t.title, artist: t.artist, genre: t.genre, source: t.source)
            MainActor.assumeIsolated {
                lyrics.load(title: t.title, artist: t.artist, duration: t.duration, key: "ext:" + t.title + "|" + (t.artist ?? ""))
            }
        } else if let t, newTrack == false, t.genre != nil, prev?.genre == nil, t.isPlaying {
            noteGenre(t.genre)
        }
        if let t, t.isPlaying, newTrack || prev?.isPlaying != true {
            face.show(t.appPlayer == "Spotify" ? .spotify : .browser)
            MainActor.assumeIsolated { player.pauseForExternal() }
        }
        // настрій беремо від того джерела, що грає
        let appPlaying = MainActor.assumeIsolated { player.isPlaying }
        guard t?.isPlaying == true || !appPlaying else { return }
        bias = GenreBias(genre: t?.genre)
        face.genreKind = bias.kind
        if newTrack, let t {
            // стабільний номер треку: той самий трек завжди з тією самою манерою
            face.trackSeed = (t.title + (t.artist ?? "")).utf8.reduce(5381) { ($0 &* 33 &+ Int($1)) & 0xFFFFFF }
        }
        if newTrack {
            trackStart = Date()
            // перемкнули трек під час музики (або щойно після неї) — «Щооо!?»
            if face.auto, prev != nil || playingSince != nil {
                let energetic = bias.energy > 0.05
                reactIfFree(energetic ? Reaction.newTrack + [.yes] : Reaction.newTrack, now: Date(), force: true)
            }
        }
    }

    /// Новий трек у власному плеєрі: реакція, «характер» рухів і жанр.
    private func appTrackChanged(_ t: LibraryTrack?) {
        let had = appTrack != nil
        appTrack = t
        guard let t else { return }
        trackStart = Date()
        noteTrack(title: t.title, artist: t.artist, genre: nil, source: t.file == nil ? "YouTube Music" : L("Бібліотека"))
        MainActor.assumeIsolated { lyrics.load(title: t.title, artist: t.artist, duration: t.duration, key: "app:" + t.id) }
        face.trackSeed = (t.title + (t.artist ?? "")).utf8.reduce(5381) { ($0 &* 33 &+ Int($1)) & 0xFFFFFF }
        if had || playingSince != nil { reactIfFree(Reaction.newTrack, now: Date(), force: true) }
        bias = GenreBias(genre: nil)
        face.genreKind = .other
        Task { @MainActor in
            let g = await NowPlaying.genre(title: t.title, artist: t.artist)
            guard self.appTrack?.id == t.id else { return }
            self.bias = GenreBias(genre: g)
            self.face.genreKind = self.bias.kind
            self.noteGenre(g)
        }
    }

    private func reactIfFree(_ options: [Reaction], now: Date, force: Bool = false) {
        guard face.auto else { return }
        // не перебиваємо злість чи іншу «ручну» сценку (коментар, добірку…)
        if let r = face.reaction, [.angry, .comment, .thinking, .gotIt, .areYouOk].contains(r) { return }
        // не частіше, ніж раз на 3 с; реакція на новий трек може перебити «знову грає»
        if !force && now.timeIntervalSince(lastReaction) < 3 { return }
        if force && now.timeIntervalSince(lastReaction) < 1 { return }
        lastReaction = now
        face.react(options)
    }

    // MARK: - Журнал аналізу (лише локально) — для налаштування порогів

    static let logURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Budby/analysis.log")

    private static func openLog() -> FileHandle? {
        let fm = FileManager.default
        try? fm.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        // не даємо журналу розростатися: понад 2 МБ — починаємо заново
        if let size = try? fm.attributesOfItem(atPath: logURL.path)[.size] as? Int, size > 2_000_000 {
            try? fm.removeItem(at: logURL)
        }
        if !fm.fileExists(atPath: logURL.path) { fm.createFile(atPath: logURL.path, contents: nil) }
        let h = try? FileHandle(forWritingTo: logURL)
        h?.seekToEndOfFile()
        return h
    }

    private static let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private func writeLog(_ line: String) {
        logFile?.write(Data((Self.timeFmt.string(from: Date()) + " " + line + "\n").utf8))
    }
}
