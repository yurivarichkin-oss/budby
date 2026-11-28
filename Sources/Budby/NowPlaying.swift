import AppKit
import Foundation

struct NowPlayingTrack: Equatable {
    var title: String
    var artist: String?
    var source: String          // «YouTube Music», «Spotify»…
    var genre: String?          // з каталогу iTunes
    /// Музика (YouTube Music, Spotify…) чи невідомо (звичайне відео YouTube — перевіряємо в каталозі).
    var knownMusic = true

    // стан плеєра у вкладці браузера (для керування з Budby)
    var isPlaying = true
    var volume: Int?                 // 0…100
    var position: Double = 0         // секунди, на момент positionAt
    var duration: Double = 0
    var positionAt = Date()
    var artwork: URL?
    var browser: String?             // назва браузера для AppleScript; nil — керувати не можна
    var tabID: String?               // id вкладки (Chrome-подібні) або URL (Safari)
    var safari = false
    var appPlayer: String?           // «Spotify» / «Music», якщо грає там
    var videoID: String?             // id треку YouTube (з адреси вкладки) — для лайка

    var canControl: Bool { browser != nil || appPlayer != nil }

    var display: String { artist.map { "\(title) — \($0)" } ?? title }

    /// Те саме, що вже показано (позиція йде, як і очікувалось) — не варто оновлювати інтерфейс.
    func sameState(as o: NowPlayingTrack) -> Bool {
        title == o.title && artist == o.artist && isPlaying == o.isPlaying && volume == o.volume
            && genre == o.genre && knownMusic == o.knownMusic && artwork == o.artwork && duration == o.duration
            && abs(livePosition(at: o.positionAt) - o.position) < 1.5
    }

    /// Поточна позиція з урахуванням часу, що минув від останнього опитування.
    func livePosition(at now: Date = Date()) -> Double {
        guard duration > 0 else { return 0 }
        return min(duration, position + (isPlaying ? now.timeIntervalSince(positionAt) : 0))
    }
}

/// Команди для плеєра у вкладці браузера.
enum BrowserCommand {
    case toggle, next, previous
    case volume(Int)
    case seek(Double)

    /// JS для YouTube Music і YouTube. Браузер виконує його в ізольованому середовищі:
    /// внутрішній API плеєра недоступний, тому натискаємо кнопки й рухаємо повзунок сторінки.
    var js: String {
        let video = "const v=document.querySelector('video');"
        switch self {
        case .toggle:
            return "(()=>{const b=document.querySelector('ytmusic-player-bar #play-pause-button')||document.querySelector('.ytp-play-button');if(b){b.click();return}\(video)if(v){v.paused?v.play():v.pause()}})()"
        case .next:
            return "(()=>{const b=document.querySelector('ytmusic-player-bar .next-button')||document.querySelector('.ytp-next-button');b&&b.click()})()"
        case .previous:
            return "(()=>{const b=document.querySelector('ytmusic-player-bar .previous-button')||document.querySelector('.ytp-prev-button');if(b&&b.offsetParent!==null){b.click()}else{\(video)if(v)v.currentTime=0}})()"
        case .volume(let n):
            let n = max(0, min(100, n))
            // повзунок YouTube Music (щоб гучність не скинулась на наступному треку) + сам звук одразу
            return "(()=>{const s=document.querySelector('ytmusic-player-bar #volume-slider');if(s){s.setAttribute('value','\(n)');s.dispatchEvent(new CustomEvent('immediate-value-change',{bubbles:true}));s.dispatchEvent(new CustomEvent('change',{bubbles:true}))}\(video)if(v){v.muted=false;v.volume=\(Double(n) / 100)}})()"
        case .seek(let t):
            return "(()=>{\(video)if(v)v.currentTime=\(max(0, t))})()"
        }
    }
}

/// Дізнається, що зараз грає: вкладки браузера з YouTube, Spotify, Apple Music.
/// Без приватних API — лише AppleScript (macOS один раз попросить дозвіл).
final class NowPlaying {
    var onChange: ((NowPlayingTrack?) -> Void)?
    /// Довго тиша (від аналізатора звуку) — тоді опитуємо рідше: кожен запит — окремий процес osascript.
    var isQuiet: () -> Bool = { false }
    private var tick = 0
    /// Підказка користувачу, якщо браузер не дає прочитати трек.
    var onHint: ((String?) -> Void)?

    private let queue = DispatchQueue(label: "budby.nowplaying", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var current: NowPlayingTrack?
    private var genreCache: [String: String] = [:]
    private var notMusic: Set<String> = []
    private var hint: String?
    private var misses = 0
    /// Вкладка, якою керували останньою: якщо на паузі — все одно показуємо її.
    private var lastTab: (browser: String, id: String)?

    private static let browsers: [(bundle: String, name: String, safari: Bool)] = [
        ("com.google.Chrome", "Google Chrome", false),
        ("company.thebrowser.Browser", "Arc", false),
        ("com.brave.Browser", "Brave Browser", false),
        ("com.microsoft.edgemac", "Microsoft Edge", false),
        ("com.apple.Safari", "Safari", true),
    ]

    func start() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 2)
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.tick += 1
            // тиша і нічого не грає — раз на 6 с замість 2
            if self.current == nil, self.isQuiet(), self.tick % 3 != 0 { return }
            self.poll()
        }
        t.resume()
        timer = t
    }

    // MARK: - Опитування

    private func poll() {
        // спершу те, що справді грає; якщо ніде — те, що на паузі
        let candidates = [playerApp("Spotify", bundle: "com.spotify.client"),
                          playerApp("Music", bundle: "com.apple.Music"),
                          browserTab()].compactMap { $0 }
        let found = candidates.first { $0.isPlaying } ?? candidates.first

        guard var track = found else {
            // під час перемикання треку чи паузи сторінка на мить «порожня» —
            // прибираємо трек, лише якщо його нема кілька опитувань поспіль (~4 с)
            misses += 1
            if current != nil, misses >= 3 { current = nil; publish(nil) }
            return
        }
        misses = 0
        let key = cacheKey(track)
        let same = current.map { $0.title == track.title && $0.artist == track.artist } ?? false
        track.genre = genreCache[key] ?? (same ? current?.genre : nil)
        if track.genre != nil || (same && current?.knownMusic == true) { track.knownMusic = true }
        current = track
        if notMusic.contains(key) || !track.knownMusic {
            publish(nil)   // не музика (або ще не підтвердили в каталозі) — ігноруємо
        } else {
            publish(track)
        }
        if !same, track.genre == nil, !notMusic.contains(key) { lookupGenre(track) }
    }

    /// Надсилає команду у вкладку, де грає трек, і одразу оновлює стан.
    func send(_ cmd: BrowserCommand) {
        queue.async { [weak self] in
            guard let self, let t = self.current else { return }
            if let app = t.appPlayer {
                let cmdText: String
                switch cmd {
                case .toggle: cmdText = "playpause"
                case .next: cmdText = "next track"
                case .previous: cmdText = "previous track"
                case .volume(let n): cmdText = "set sound volume to \(max(0, min(100, n)))"
                case .seek(let x): cmdText = "set player position to \(Int(max(0, x)))"
                }
                _ = Self.osascript("tell application \"\(app)\" to \(cmdText)")
                self.queue.asyncAfter(deadline: .now() + 0.25) { self.poll() }
                return
            }
            guard let browser = t.browser, let id = t.tabID else { return }
            let js = cmd.js.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let match = t.safari ? "(URL of t) is \"\(id)\"" : "(id of t as text) is \"\(id)\""
            let exec = t.safari ? "do JavaScript \"\(js)\" in t" : "execute t javascript \"\(js)\""
            _ = Self.osascript("""
            tell application "\(browser)"
                repeat with w in windows
                    repeat with t in tabs of w
                        if \(match) then
                            \(exec)
                            return "ok"
                        end if
                    end repeat
                end repeat
            end tell
            """)
            // дати плеєру мить зреагувати й оновити картинку
            self.queue.asyncAfter(deadline: .now() + 0.25) { self.poll() }
        }
    }

    private func setHint(_ h: String?) {
        guard h != hint else { return }
        hint = h
        DispatchQueue.main.async { [weak self] in self?.onHint?(h) }
    }

    private var lastPublished: NowPlayingTrack?

    private func publish(_ t: NowPlayingTrack?) {
        // нічого не змінилось — інтерфейс не чіпаємо
        if let t, let last = lastPublished, last.sameState(as: t) { return }
        if t == nil && lastPublished == nil { return }
        lastPublished = t
        DispatchQueue.main.async { [weak self] in self?.onChange?(t) }
    }

    private func isRunning(_ bundle: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty
    }

    /// Spotify / Apple Music — лише якщо застосунок уже запущений і в ньому є трек.
    private func playerApp(_ app: String, bundle: String) -> NowPlayingTrack? {
        guard isRunning(bundle) else { return nil }
        let duration = app == "Spotify" ? "((duration of current track) / 1000)" : "(duration of current track)"
        let art = app == "Spotify" ? "(artwork url of current track)" : "\"\""
        let script = """
        tell application "\(app)"
            if player state is stopped then return ""
            return (player state as text) & linefeed & (name of current track) & linefeed & (artist of current track) & linefeed & (sound volume as text) & linefeed & (player position as text) & linefeed & (\(duration) as text) & linefeed & \(art)
        end tell
        """
        guard let out = Self.osascript(script), !out.isEmpty else { return nil }
        let f = out.components(separatedBy: "\n")
        guard f.count >= 6, !f[1].isEmpty else { return nil }
        func num(_ x: String) -> Double { Double(x.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        var t = NowPlayingTrack(title: f[1], artist: f[2].isEmpty ? nil : f[2],
                                source: app == "Music" ? "Apple Music" : app)
        t.isPlaying = f[0] == "playing"
        t.volume = Int(num(f[3]))
        t.position = num(f[4])
        t.duration = num(f[5])
        t.artwork = f.count > 6 && !f[6].isEmpty ? URL(string: f[6]) : nil
        t.appPlayer = app
        return t
    }

    /// JS, що читає стан сторінки: медіасесію (як у Пункті керування) і плеєр YouTube.
    private static let mediaJS = #"(()=>{const m=navigator.mediaSession&&navigator.mediaSession.metadata;const v=document.querySelector('video');const on=[...document.querySelectorAll('video,audio')].some(e=>!e.paused&&!e.muted);const sl=document.querySelector('ytmusic-player-bar #volume-slider');const vol=sl&&sl.getAttribute('value')!==null?Math.round(Number(sl.getAttribute('value'))):(v?Math.round(v.volume*100):-1);const a=m&&m.artwork&&m.artwork.length?m.artwork[m.artwork.length-1].src:'';return [on?'1':'0',m?m.title:'',m?m.artist:'',vol,v?v.currentTime:0,v&&isFinite(v.duration)?v.duration:0,a].join('\u001f')})()"#

    /// Вкладка YouTube / YouTube Music: та, де грає звук; якщо ніде — остання, якою керували (на паузі).
    private func browserTab() -> NowPlayingTrack? {
        var jsBlocked = false
        defer { setHint(jsBlocked ? L("Щоб бачити трек із браузера, увімкни в Chrome: «Перегляд» → «Для розробників» → «Дозволити JavaScript від подій Apple».") : nil) }
        var paused: NowPlayingTrack?
        for b in Self.browsers where isRunning(b.bundle) {
            let js = Self.mediaJS.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let exec = b.safari ? "do JavaScript \"\(js)\" in t" : "execute t javascript \"\(js)\""
            let tabID = b.safari ? "u" : "(id of t as text)"
            let script = """
            set out to ""
            tell application "\(b.name)"
                repeat with w in windows
                    repeat with t in tabs of w
                        set u to URL of t
                        if (u contains "music.youtube.com") or (u contains "youtube.com/watch") then
                            try
                                set r to \(exec)
                            on error errMsg
                                set r to "ERR"
                            end try
                            set out to out & u & (ASCII character 30) & \(tabID) & (ASCII character 30) & r & linefeed
                        end if
                    end repeat
                end repeat
            end tell
            return out
            """
            guard let out = Self.osascript(script), !out.isEmpty else { continue }
            for line in out.components(separatedBy: "\n") where !line.isEmpty {
                let parts = line.components(separatedBy: "\u{1e}")
                guard parts.count == 3 else { continue }
                if parts[2] == "ERR" { jsBlocked = true; continue }
                let f = parts[2].components(separatedBy: "\u{1f}")
                guard f.count == 7, !f[1].isEmpty else { continue }
                var track = makeTrack(url: parts[0], title: f[1], artist: f[2])
                track.isPlaying = f[0] == "1"
                track.volume = Int(f[3]).flatMap { $0 >= 0 ? $0 : nil }
                track.position = Double(f[4]) ?? 0
                track.duration = Double(f[5]) ?? 0
                track.positionAt = Date()
                track.artwork = f[6].isEmpty ? nil : URL(string: f[6])
                track.browser = b.name
                track.tabID = parts[1]
                track.videoID = URLComponents(string: parts[0])?.queryItems?.first { $0.name == "v" }?.value
                track.safari = b.safari
                if track.isPlaying {
                    lastTab = (b.name, parts[1])
                    return track
                }
                // на паузі: пріоритет — вкладка, якою керували; інакше перша з YouTube Music
                if let last = lastTab, last.browser == b.name, last.id == parts[1] {
                    paused = track
                } else if paused == nil || (paused?.source != "YouTube Music" && track.source == "YouTube Music"),
                          lastTab == nil || paused == nil {
                    paused = track
                }
            }
        }
        return paused
    }

    private func makeTrack(url: String, title: String, artist: String) -> NowPlayingTrack {
        if url.contains("music.youtube.com") {
            return NowPlayingTrack(title: title, artist: artist.isEmpty ? nil : artist, source: "YouTube Music")
        }
        // звичайне відео: «Artist - Song (Official Video)», канал — «ArtistVEVO» / «Artist - Topic»
        let channel = artist.replacingOccurrences(of: #"(VEVO| - Topic|Official)$"#, with: "",
                                                  options: .regularExpression).trimmingCharacters(in: .whitespaces)
        let parsed = Self.parseTitle(title)
        return NowPlayingTrack(title: parsed?.title ?? title,
                               artist: parsed?.artist ?? (channel.isEmpty ? nil : channel),
                               source: "YouTube", knownMusic: false)
    }

    /// «(2) Artist - Song (Official Video) - YouTube» → (Song, Artist)
    static func parseTitle(_ raw: String) -> (title: String, artist: String?)? {
        var s = raw
        s = s.replacingOccurrences(of: #"^\(\d+\)\s*"#, with: "", options: .regularExpression)
        for suffix in [" - YouTube Music", " – YouTube Music", " - YouTube", " – YouTube"] where s.hasSuffix(suffix) {
            s.removeLast(suffix.count)
        }
        s = s.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*(official|video|audio|lyric|lyrics|visualizer|mv|клип|кліп|премьера|прем'єра)[^\)\]]*[\)\]]"#,
                                   with: "", options: [.regularExpression, .caseInsensitive])
        s = s.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty, s != "YouTube Music", s != "YouTube" else { return nil }
        // YouTube Music: «Song • Artist»; звичайне відео: «Artist - Song»
        if let r = s.range(of: " • ") {
            return (String(s[..<r.lowerBound]), String(s[r.upperBound...]).components(separatedBy: " • ").first)
        }
        for sep in [" - ", " – ", " — "] {
            if let r = s.range(of: sep) {
                return (String(s[r.upperBound...]).trimmingCharacters(in: .whitespaces),
                        String(s[..<r.lowerBound]).trimmingCharacters(in: .whitespaces))
            }
        }
        return (s, nil)
    }

    // MARK: - Жанр з каталогу iTunes (безкоштовно, без ключа)

    private func cacheKey(_ t: NowPlayingTrack) -> String { "\(t.artist ?? "")|\(t.title)".lowercased() }

    private func lookupGenre(_ track: NowPlayingTrack) {
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [
            .init(name: "term", value: [track.artist, track.title].compactMap { $0 }.joined(separator: " ")),
            .init(name: "entity", value: "song"),
            .init(name: "limit", value: "1"),
        ]
        guard let url = c.url else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let self else { return }
            let first = data
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                .flatMap { ($0["results"] as? [[String: Any]])?.first }
            let genre = first?["primaryGenreName"] as? String
            // для звичайного відео вимагаємо, щоб назва з каталогу справді збіглася
            let matches = first.map { Self.sameSong(track, catalogTitle: $0["trackName"] as? String ?? "") } ?? false
            self.queue.async {
                let key = self.cacheKey(track)
                guard var cur = self.current, self.cacheKey(cur) == key else { return }
                if let genre, track.knownMusic || matches {
                    self.genreCache[key] = genre
                    cur.genre = genre
                    cur.knownMusic = true
                    self.current = cur
                    self.publish(cur)
                } else if !track.knownMusic && data != nil {
                    self.notMusic.insert(key)     // не знайшли в каталозі — найімовірніше, не музика
                }
            }
        }.resume()
    }

    /// Жанр треку з каталогу iTunes (для треків власного плеєра).
    static func genre(title: String, artist: String?) async -> String? {
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [.init(name: "term", value: [artist, title].compactMap { $0 }.joined(separator: " ")),
                        .init(name: "entity", value: "song"), .init(name: "limit", value: "1")]
        guard let url = c.url, let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let first = (json["results"] as? [[String: Any]])?.first else { return nil }
        return first["primaryGenreName"] as? String
    }

    private static func norm(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: #"\(.*?\)|\[.*?\]|feat\..*|ft\..*"#, with: "", options: .regularExpression)
            .filter { $0.isLetter || $0.isNumber }
    }

    private static func sameSong(_ t: NowPlayingTrack, catalogTitle: String) -> Bool {
        let a = norm(t.title), b = norm(catalogTitle)
        guard !a.isEmpty, !b.isEmpty else { return false }
        return a.contains(b) || b.contains(a)
    }

    // MARK: -

    private static func osascript(_ source: String) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", source]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        return String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Як жанр зсуває настрій: енергія (+ — частіше «качає») і світлість (+ — радісніше).
struct GenreBias {
    var energy: Double = 0
    var valence: Double = 0
    /// Жанри, під які людина на швидкому біті киває «через долю».
    var halfTime = false
    var kind: GenreKind = .other

    init(genre: String?) {
        guard let g = genre?.lowercased() else { return }
        func has(_ words: String...) -> Bool { words.contains { g.contains($0) } }
        halfTime = has("hip-hop", "rap", "phonk", "trap", "drill", "metal", "punk", "rock", "alternative", "grunge")
        if has("hip-hop", "rap", "phonk", "trap", "drill") { energy = 0.12; valence = 0.03; kind = .rap }
        else if has("metal", "punk", "hard rock") { energy = 0.15; valence = 0.03; kind = .rock }
        else if has("electronic", "dance", "house", "techno", "edm", "drum", "dubstep", "electronica") { energy = 0.12; valence = 0.05; kind = .electronic }
        else if has("rock", "alternative", "grunge") { energy = 0.06; kind = .rock }
        else if has("pop", "k-pop", "latin", "reggaeton", "disco", "funk") { energy = 0.03; valence = 0.06 }
        else if has("soundtrack", "classical", "ambient", "new age", "singer/songwriter", "piano") { energy = -0.12; valence = -0.03; kind = .calm }
        else if has("blues", "soul", "r&b") { energy = -0.04; valence = -0.02 }
        else if has("children", "comedy") { valence = 0.08 }
    }
}

/// Група жанрів — від неї залежить манера рухів.
enum GenreKind { case other, rap, rock, electronic, calm }
