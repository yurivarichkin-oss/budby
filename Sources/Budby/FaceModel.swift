import SwiftUI

/// Настрій робота. Пізніше його виставлятиме аналіз музики, зараз — демо-кнопки.
enum Mood: String, CaseIterable, Identifiable {
    case idle, happy, vibing, sad, sleepy, surprised

    var id: String { rawValue }

    var title: String {
        switch self {
        case .idle: L("Спокій")
        case .happy: L("Радість")
        case .vibing: L("Качає")
        case .sad: L("Сум")
        case .sleepy: L("Сонний")
        case .surprised: L("Здивування")
        }
    }

    var emoji: String {
        switch self {
        case .idle: "🙂"
        case .happy: "😊"
        case .vibing: "🎧"
        case .sad: "🥺"
        case .sleepy: "😴"
        case .surprised: "😮"
        }
    }

    /// Як виглядають очі в цьому настрої.
    var style: EyeStyle {
        switch self {
        case .idle:      EyeStyle(smile: 0,    droop: 0,   lid: 0,    scale: 1,    lift: 0,     color: .init(red: 0.45, green: 0.95, blue: 0.90))
        case .happy:     EyeStyle(smile: 0.85, droop: 0,   lid: 0,    scale: 1.02, lift: -0.03, color: .init(red: 1.00, green: 0.84, blue: 0.42))
        case .vibing:    EyeStyle(smile: 0.45, droop: 0,   lid: 0.15, scale: 1,    lift: 0,     color: .init(red: 1.00, green: 0.45, blue: 0.85))
        case .sad:       EyeStyle(smile: 0,    droop: 0.8, lid: 0.05, scale: 0.92, lift: 0.07,  color: .init(red: 0.45, green: 0.65, blue: 1.00))
        case .sleepy:    EyeStyle(smile: 0,    droop: 0,   lid: 0.78, scale: 0.95, lift: 0.06,  color: .init(red: 0.72, green: 0.62, blue: 1.00))
        case .surprised: EyeStyle(smile: 0,    droop: 0,   lid: 0,    scale: 1.22, lift: -0.04, color: .init(red: 0.92, green: 0.98, blue: 1.00))
        }
    }
}

struct EyeStyle {
    var smile: CGFloat   // 0…1 — «усмішка»: низ ока вигинається дугою вгору
    var droop: CGFloat   // 0…1 — сум: зовнішній край повіки опускається
    var lid: CGFloat     // 0…1 — прикриті повіки (сонний, кайфує)
    var scale: CGFloat   // розмір очей
    var lift: CGFloat    // зсув очей по вертикалі (частка висоти обличчя)
    var color: Color
}

/// Спільний стан обличчя: його показують і трей, і велика панель.
enum ListenState: Equatable {
    case off, listening
    case failed(String)
}

final class FaceModel: ObservableObject {
    @Published private(set) var mood: Mood = .idle
    /// true — настрій визначає музика; false — вибрано вручну демо-кнопкою.
    @Published var auto = true
    @Published var listenState: ListenState = .off
    /// Рядок для налаштування: що зараз «чує» аналізатор.
    @Published var debug = ""
    /// Що грає зараз (з браузера, Spotify чи Музики).
    @Published var nowPlaying: NowPlayingTrack?
    /// Яка вкладка плеєра показана в панелі.
    enum PlayerTab { case app, spotify, browser }   // app — власний плеєр YouTube Music
    @Published var playerTab: PlayerTab = FaceModel.startTab() {
        didSet { UserDefaults.standard.set(Self.name(playerTab), forKey: "lastTab") }
    }

    /// Вкладки, які зараз є (сервіс не під'єднаний — його вкладки нема).
    @Published var availableTabs: [PlayerTab] = [.app, .spotify, .browser]
    /// YouTube Music під'єднаний (інакше перша вкладка — «Бібліотека» на Mac).
    @Published var youtubeConnected = false

    /// Показати вкладку, якщо вона є; інакше — «Браузер».
    func show(_ t: PlayerTab) { playerTab = availableTabs.contains(t) ? t : .browser }

    /// Вкладка при запуску: з налаштувань «Відтворення» (або остання відкрита).
    private static func startTab() -> PlayerTab {
        let d = UserDefaults.standard
        let pick = d.string(forKey: "startTab") ?? "last"
        let name = pick == "last" ? (d.string(forKey: "lastTab") ?? "app") : pick
        return name == "spotify" ? .spotify : name == "browser" ? .browser : .app
    }

    private static func name(_ t: PlayerTab) -> String {
        switch t { case .app: "app"; case .spotify: "spotify"; case .browser: "browser" }
    }
    /// Надіслати команду плеєру, що зараз грає (браузер, Spotify, Музика).
    var sendCommand: ((BrowserCommand) -> Void)?

    /// Керування з панелі: одразу показуємо результат, не чекаючи наступного опитування.
    func control(_ cmd: BrowserCommand) {
        guard var t = nowPlaying else { return }
        switch cmd {
        case .toggle:
            t.position = t.livePosition(); t.positionAt = Date(); t.isPlaying.toggle()
        case .volume(let n): t.volume = n
        case .seek(let x): t.position = x; t.positionAt = Date()
        default: break
        }
        nowPlaying = t
        sendCommand?(cmd)
    }

    /// Підказка, як дозволити читати трек із браузера.
    @Published var nowPlayingHint: String?
    // MARK: - Курсор: стежить, а коли курсор підкрадається — дивиться з підозрою

    /// Куди дивиться на курсор (-1…1) і наскільки уважно (0…1). Оновлюється ~30 разів/с.
    private(set) var cursorLook: CGSize = .zero
    private(set) var attention: Double = 0
    /// 0…1 — підозра: курсор ведуть повільно й обережно.
    private(set) var suspicion: Double = 0
    private var lastCursor: (p: CGPoint, t: Double)?
    private var slowSince: Double?
    private var stillSince: Double?
    private var distractedUntil = 0.0
    private var nextDistraction = Date().timeIntervalSinceReferenceDate + .random(in: 6...12)
    /// Перетини краю панелі (час) — щоб помітити, коли курсор шалено метається туди-сюди.
    private var crossings: [Double] = []
    private var wasInside = false
    private var lastWorried = 0.0
    /// До цього часу не засинати (прокинувся через курсор, або курсор поруч).
    private(set) var awakeUntil = 0.0
    private var lastWakeTry = 0.0

    /// Робот вільний: нічого не грає, нема сценок, запуску чи вимкнення.
    var isIdleForCursor: Bool {
        reaction == nil && power == .on && groove < 0.05 && level < 0.02 && (mood == .idle || mood == .happy)
    }

    /// rel — курсор відносно центру обличчя (точки, y — вгору); nil — курсор поза панеллю.
    func cursorMoved(_ rel: CGPoint?) {
        let now = Date().timeIntervalSinceReferenceDate
        // спить, а курсор зайшов на панель — інколи прокидається, інколи підглядає, інколи спить далі
        if rel != nil, !wasInside, mood == .sleepy, reaction == nil, power == .on, now - lastWakeTry > 8 {
            lastWakeTry = now
            let r = Double.random(in: 0..<1)
            if r < 0.5 {
                awakeUntil = now + 45
                setMood(.idle)
                react(.wakeUp)
            } else if r < 0.85 {
                react(.peek)
            }
        }
        // поки курсор поруч і робот не спить — не засинає
        if rel != nil, mood != .sleepy { awakeUntil = max(awakeUntil, now + 20) }
        // курсор кілька разів швидко вилетів за край і повернувся — «ти в нормі?»
        if (rel != nil) != wasInside {
            wasInside = rel != nil
            crossings.append(now)
            crossings.removeAll { now - $0 > 1.5 }
            if crossings.count >= 3, isIdleForCursor, now - lastWorried > 15 {
                lastWorried = now
                crossings.removeAll()
                react(.areYouOk)
            }
        }
        var targetAttention = 0.0, targetSuspicion = 0.0
        if let rel, isIdleForCursor {
            let speed: Double = lastCursor.map { hypot(rel.x - $0.p.x, rel.y - $0.p.y) / max(now - $0.t, 0.001) } ?? 0
            lastCursor = (rel, now)
            // повільно й обережно (але рухається) — підозріло; різкий рух — підозра зникає
            if speed > 12 && speed < 160 { slowSince = slowSince ?? now } else if speed >= 160 { slowSince = nil }
            if speed > 3 { stillSince = nil } else { stillSince = stillSince ?? now }
            let still = stillSince.map { now - $0 } ?? 0
            // інколи на мить відволікається
            if now > nextDistraction {
                distractedUntil = now + .random(in: 1.0...2.2)
                nextDistraction = now + .random(in: 7...14)
            }
            targetAttention = now < distractedUntil ? 0 : (still > 3 ? 0.25 : 1)
            if let s = slowSince, now - s > 0.6, now >= distractedUntil { targetSuspicion = 1 }
            if still > 1.5 { slowSince = nil }
            let target = CGSize(width: max(-1, min(1, rel.x / 140)), height: max(-0.8, min(0.8, -rel.y / 110)))
            cursorLook.width += (target.width - cursorLook.width) * 0.25
            cursorLook.height += (target.height - cursorLook.height) * 0.25
        } else {
            lastCursor = nil; slowSince = nil; stillSince = nil
        }
        attention += (targetAttention - attention) * (targetAttention > attention ? 0.2 : 0.06)
        suspicion += (targetSuspicion - suspicion) * (targetSuspicion > suspicion ? 0.08 : 0.12)
    }

    /// Коротка сценка поверх настрою (новий трек, пауза…).
    @Published private(set) var reaction: Reaction?
    private var reactionStart = 0.0
    private var reactionID = 0

    func react(_ r: Reaction) { react([r]) }

    // MARK: - Репліки: привітання, прощання, коментарі

    /// Що написано в бульбашці запуску/вимкнення (обирається щоразу нове).
    private(set) var powerText = L("привіт!")
    /// Текст коментаря (для реакції .comment).
    private(set) var commentText = ""
    private var lastComment = 0.0

    /// Інколи коментує дію: не частіше ніж раз на 8 с і не перебиваючи інших реакцій.
    func comment(_ e: Phrases.Event, chance: Double = 0.55, force: Bool = false) {
        let now = Date().timeIntervalSinceReferenceDate
        guard power == .on, reaction == nil || force else { return }
        guard force || (now - lastComment > 8 && Double.random(in: 0..<1) < chance) else { return }
        lastComment = now
        commentText = Phrases.line(for: e)
        react(.comment)
    }

    /// Панель відкрили: п'ятниця ввечері, понеділок (підсумок тижня), ранок — раз на день.
    func panelOpened() {
        let cal = Calendar.current, now = Date()
        let day = cal.startOfDay(for: now).timeIntervalSince1970
        let wd = cal.component(.weekday, from: now), h = cal.component(.hour, from: now)
        func once(_ key: String) -> Bool {
            let d = UserDefaults.standard
            guard d.double(forKey: key) < day else { return false }
            d.set(day, forKey: key)
            return true
        }
        if wd == 6, (17..<24).contains(h), once("saidFriday") { comment(.friday, force: true) }
        else if wd == 2, ListeningLog.shared.week().tracks > 5, once("saidWeekly") { comment(.weeklyReady, force: true) }
        else if (6..<11).contains(h), once("saidMorning") { comment(.morning, chance: 0.6) }
    }

    /// Дуже злий: поставили на паузу саме на кульмінації.
    func getAngry() {
        guard power == .on else { return }
        commentText = Phrases.line(for: .pausedAtClimax)
        lastComment = Date().timeIntervalSinceReferenceDate
        react(.angry)
    }

    /// Текст бульбашки, що зараз видно (запуск/вимкнення, коментар або реакція).
    func bubbleText() -> String? {
        if case .on = power {} else { return powerText }
        if reaction == .comment || reaction == .angry { return commentText }
        return reaction?.bubbleText
    }

    func react(_ options: [Reaction]) {
        guard let r = options.randomElement() else { return }
        reactionID += 1
        let id = reactionID
        reaction = r
        reactionStart = Date().timeIntervalSinceReferenceDate
        DispatchQueue.main.asyncAfter(deadline: .now() + r.duration) { [weak self] in
            if self?.reactionID == id { self?.reaction = nil }
        }
    }

    func pose(at t: Double) -> Pose {
        reaction?.pose(at: t - reactionStart) ?? Pose()
    }

    // MARK: - Запуск і вимкнення

    @Published private(set) var power: PowerPhase = .on

    var isBooting: Bool { if case .booting = power { return true } else { return false } }

    func powerPose(at t: Double) -> PowerPose {
        switch power {
        case .on: PowerPose()
        case .booting(let start): PowerPose.boot(t - start)
        case .shuttingDown(let start): PowerPose.shutdown(t - start)
        }
    }

    func boot() {
        powerText = Phrases.greeting()
        power = .booting(start: Date().timeIntervalSinceReferenceDate)
        DispatchQueue.main.asyncAfter(deadline: .now() + PowerPose.bootDuration) { [weak self] in
            if self?.isBooting == true { self?.power = .on }
        }
    }

    /// Програє вимкнення й викликає done, коли екран згас.
    func shutdown(_ done: @escaping () -> Void) {
        reaction = nil
        powerText = Phrases.farewells.randomElement()!
        power = .shuttingDown(start: Date().timeIntervalSinceReferenceDate)
        DispatchQueue.main.asyncAfter(deadline: .now() + PowerPose.shutdownDuration, execute: done)
    }
    // Оновлюються ~30 разів/с і читаються щокадру — тому без @Published.
    /// Гучність 0…1 для світіння очей.
    var level: Double = 0
    /// Момент останньої долі (для кивка точно в такт); nil — чіткого ритму нема.
    var beatTime: Date?
    @Published var bpm: Double = 112 {
        didSet { if !auto || beatTime == nil { setBeatRate(bpm / 60, at: Date().timeIntervalSinceReferenceDate) } }
    }
    /// 0…1 — наскільки сильно зараз качаємо головою (плавно наростає й спадає).
    var groove: Double = 0
    /// Усереднена енергія треку 0…1 (у ручному режимі — помірна).
    var energy: Double = 0.7
    /// Номер треку для «характеру» рухів: той самий трек — та сама манера.
    var trackSeed = 0
    /// Група жанрів поточного треку — від неї залежить манера рухів.
    var genreKind: GenreKind = .other
    /// 0…1 — підспівує (звучить рядок тексту); lineStart — коли почався рядок.
    var singing: Double = 0
    var lineStart: Double = 0
    /// 0…1 — таймер сну: робот куняє в останню хвилину.
    var drowsy: Double = 0
    /// 0…1 — триває кульмінація (розумна гучність підсилює): робот збуджується.
    var climax: Double = 0
    /// Останній сильний удар у треку (час) і його сила — короткий «поштовх» голови.
    var punchTime: Double = 0
    var punch: Double = 0

    // Внутрішній «метроном»: фаза безперервна, лише швидкість м'яко підлаштовується під біт.
    private var anchorT = Date().timeIntervalSinceReferenceDate
    private var anchorPhase = 0.0
    private var beatRate = 112.0 / 60

    func beatPhase(at t: Double) -> Double { anchorPhase + (t - anchorT) * beatRate }

    private func setBeatRate(_ hz: Double, at t: Double) {
        anchorPhase = beatPhase(at: t)
        anchorT = t
        beatRate = hz
    }

    /// Підтягує метроном до виміряного біту: без стрибків, за ~1 с.
    func syncBeat(bpm: Double, beatTime: Date) {
        let t = Date().timeIntervalSinceReferenceDate
        let hz = bpm / 60
        let measured = (t - beatTime.timeIntervalSinceReferenceDate) * hz
        var err = measured - beatPhase(at: t)
        err -= err.rounded()   // у межах -0,5…0,5 долі
        setBeatRate(hz + 0.4 * err / 0.5, at: t)
    }
    /// Голова «відлипла» з трею у велику панель.
    @Published var isDetached = false
    @Published private(set) var blink = false
    /// Куди дивиться: -1…1 по обох осях.
    @Published private(set) var look: CGSize = .zero

    init() {
        scheduleBlink()
        scheduleLook()
        // плавний вхід і вихід із «качання»
        Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] _ in
            guard let self else { return }
            // стримано на середніх треках, сміливо на енергійних
            let strength = self.auto ? 0.55 + 0.6 * min(1, max(0, (self.energy - 0.4) / 0.4)) : 1
            let target: Double = self.mood == .vibing ? strength : 0
            self.groove += (target - self.groove) * 0.06
        }
    }

    func setMood(_ m: Mood) {
        guard m != mood else { return }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.62)) { mood = m }
        if m != .idle && m != .happy {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) { look = .zero }
        }
    }

    // MARK: - Живі дрібниці: кліпання й погляд

    private func scheduleBlink() {
        let delay = Double.random(in: 2.2...5.5)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.doBlink(twice: Double.random(in: 0...1) < 0.2)
        }
    }

    private func doBlink(twice: Bool) {
        // сонний кліпає повільно й рідко
        let close = mood == .sleepy ? 0.25 : 0.07
        let open = mood == .sleepy ? 0.45 : 0.13
        withAnimation(.easeIn(duration: close)) { blink = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + close + 0.04) { [weak self] in
            guard let self else { return }
            withAnimation(.easeOut(duration: open)) { self.blink = false }
            if twice {
                DispatchQueue.main.asyncAfter(deadline: .now() + open + 0.08) { [weak self] in
                    self?.doBlink(twice: false)
                }
            } else {
                self.scheduleBlink()
            }
        }
    }

    private func scheduleLook() {
        let delay = Double.random(in: 1.8...5)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            if self.mood == .idle || self.mood == .happy {
                let target: CGSize = Double.random(in: 0...1) < 0.35
                    ? .zero
                    : CGSize(width: .random(in: -1...1), height: .random(in: -0.6...0.6))
                withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { self.look = target }
            }
            self.scheduleLook()
        }
    }
}
