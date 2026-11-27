import AppKit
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
    private var lastReaction = Date.distantPast

    private let player: AppPlayer
    private var appTrack: LibraryTrack?

    init(face: FaceModel, player: AppPlayer) {
        self.face = face
        self.player = player
        tap.onSamples = { [analyzer] x, rate in analyzer.process(x, rate: rate) }
        analyzer.onSnapshot = { [weak self] s in
            DispatchQueue.main.async { self?.update(s) }
        }
        nowPlaying.onChange = { [weak self] t in self?.trackChanged(t) }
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
            player.onBoost = { [weak self] b in
                guard let self else { return }
                // кульмінація почалась — обираємо сцену під характер треку
                if b > 0.02 && self.face.climax <= 0.02 { self.face.climaxStyle = self.climaxStyle() }
                self.face.climax = b
            }
        }
    }

    func start() {
        nowPlaying.start()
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

    private var lastBeatTime = Date.distantPast
    private var energy = 0.3
    private var trackStart = Date()
    private var lastDebug = Date.distantPast
    private var lastLog = Date.distantPast
    private var lastLatencyLog = Date.distantPast
    private lazy var logFile: FileHandle? = Self.openLog()

    private func update(_ s: MusicSnapshot) {
        let now = Date()
        let silent = s.loudnessDb < -55
        let rhythmic = s.beatStrength > 0.15 && s.bpm > 0
        if !silent { lastMinorness = s.minorness }

        face.level = silent ? 0 : s.level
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

        if now.timeIntervalSince(lastDebug) > 0.25 {
            lastDebug = now
            face.debug = silent ? "тиша" : String(
                format: "♩ %.0f BPM · ритм %.2f · %@ · енергія %.2f · %.0f дБ",
                s.bpm, s.beatStrength, s.key, energy, s.loudnessDb)
        }
        if now.timeIntervalSince(lastLog) >= 1 {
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

        guard face.auto else { return }

        // тиша: коротка сценка «пауза», далі спокій, згодом сон
        if silent {
            if silentSince == nil { silentSince = now }
            let quiet = now.timeIntervalSince(silentSince!)
            if quiet > 0.7, let since = playingSince, silentSince!.timeIntervalSince(since) > 4 {
                playingSince = nil
                reactIfFree(Reaction.paused, now: now)
            }
            // засинає після 40 с тиші — якщо його щойно не розбудили й курсор не поруч
            let awake = Date().timeIntervalSinceReferenceDate < face.awakeUntil
            if quiet > 40 && !awake { face.setMood(.sleepy) } else if quiet > 2.5 && face.mood != .sleepy { face.setMood(.idle) }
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

    private var lastMinorness = 0.0

    /// Сцена кульмінації: сумне/лірика → смакує; енергійне, рок/реп → вогонь; решта (поп, електроніка) → неон.
    private func climaxStyle() -> ClimaxStyle {
        let sad = face.mood == .sad || (energy < 0.45 && lastMinorness > 0.03) || bias.kind == .calm
        if sad { return .savor }
        if bias.kind == .rock || bias.kind == .rap || energy > 0.72 { return .fire }
        return .neon
    }

    /// Новий трек: швидше «забуваємо» попередній і враховуємо жанр.
    private func trackChanged(_ t: NowPlayingTrack?) {
        let prev = face.nowPlaying
        let newTrack = t != nil && (t?.title != prev?.title || t?.artist != prev?.artist)
        face.nowPlaying = t
        // зовнішнє джерело заграло — Budby на паузу, показуємо вкладку «Браузер»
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
        face.trackSeed = (t.title + (t.artist ?? "")).utf8.reduce(5381) { ($0 &* 33 &+ Int($1)) & 0xFFFFFF }
        if had || playingSince != nil { reactIfFree(Reaction.newTrack, now: Date(), force: true) }
        bias = GenreBias(genre: nil)
        face.genreKind = .other
        Task { @MainActor in
            let g = await NowPlaying.genre(title: t.title, artist: t.artist)
            guard self.appTrack?.id == t.id else { return }
            self.bias = GenreBias(genre: g)
            self.face.genreKind = self.bias.kind
        }
    }

    private func reactIfFree(_ options: [Reaction], now: Date, force: Bool = false) {
        guard face.auto else { return }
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
