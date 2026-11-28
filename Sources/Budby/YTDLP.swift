import AppKit
import Foundation

/// Обгортка над yt-dlp: бібліотека YouTube Music і посилання на звук.
/// Вхід — через браузер, де користувач уже залогінений (cookies експортуються у файл раз на 12 год).
enum YTDLP {
    enum Failure: LocalizedError {
        case notFound, failed(String)
        var errorDescription: String? {
            switch self {
            case .notFound: L("Не знайдено yt-dlp — без нього Budby не може грати музику з YouTube Music.")
            case .failed(let m): m
            }
        }
    }

    /// Браузер, з якого взято вхід у YouTube Music (визначається автоматично).
    static var browser: String? {
        get { UserDefaults.standard.string(forKey: "cookieBrowser") }
        set { UserDefaults.standard.set(newValue, forKey: "cookieBrowser") }
    }

    /// Браузери, які розуміє yt-dlp: (назва для yt-dlp, назва для людей, bundle id).
    static let browsers: [(id: String, name: String, bundle: String)] = [
        ("chrome", "Chrome", "com.google.Chrome"), ("brave", "Brave", "com.brave.Browser"),
        ("edge", "Edge", "com.microsoft.edgemac"), ("firefox", "Firefox", "org.mozilla.firefox"),
        ("vivaldi", "Vivaldi", "com.vivaldi.Vivaldi"), ("opera", "Opera", "com.operasoftware.Opera"),
        ("chromium", "Chromium", "org.chromium.Chromium"), ("safari", "Safari", "com.apple.Safari"),
    ]

    static func displayName(_ id: String?) -> String? { browsers.first { $0.id == id }?.name }

    static let supportDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Budby")
    private static var cookiesFile: URL { supportDir.appendingPathComponent("cookies.txt") }

    /// Де шукати yt-dlp: копія, вкладена в Budby (у теці підтримки), Homebrew (якщо свіжіший у користувача),
    /// venv TapeSync (розробка).
    static var binary: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [
            supportDir.appendingPathComponent("yt-dlp/yt-dlp_macos"),
            URL(fileURLWithPath: "/opt/homebrew/bin/yt-dlp"),
            URL(fileURLWithPath: "/usr/local/bin/yt-dlp"),
            home.appendingPathComponent("Projects/tapesync/venv/bin/yt-dlp"),
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// yt-dlp, вкладений у Budby.app, — копіюємо в теку підтримки (якщо його версія новіша) і знімаємо
    /// позначку «завантажено з інтернету»: тоді macOS не питає про кожен його внутрішній файл.
    /// Рівно один раз і потокобезпечно (статичні let у Swift ініціалізуються ліниво й атомарно).
    static let ensureInstalled: Void = installBundled()

    private static func installBundled() {
        let fm = FileManager.default
        guard let src = Bundle.main.resourceURL?.appendingPathComponent("yt-dlp"),
              fm.fileExists(atPath: src.appendingPathComponent("yt-dlp_macos").path) else { return }
        let dst = supportDir.appendingPathComponent("yt-dlp")
        let version = { (dir: URL) in try? String(contentsOf: dir.appendingPathComponent("VERSION"), encoding: .utf8) }
        // лише якщо вкладений новіший — інакше не затираємо вже оновлений автоматично
        if let installed = version(dst), let bundled = version(src), !Updater.isNewer(bundled, than: installed) { return }
        try? fm.createDirectory(at: supportDir, withIntermediateDirectories: true)
        try? fm.removeItem(at: dst)
        guard (try? fm.copyItem(at: src, to: dst)) != nil else { return }
        if let e = fm.enumerator(atPath: dst.path) {
            removexattr(dst.path, "com.apple.quarantine", 0)
            for case let rel as String in e { removexattr(dst.appendingPathComponent(rel).path, "com.apple.quarantine", 0) }
        }
    }

    /// Версія yt-dlp у теці підтримки (вкладений або оновлений).
    static var installedVersion: String? {
        try? String(contentsOf: supportDir.appendingPathComponent("yt-dlp/VERSION"), encoding: .utf8)
    }

    /// Замінити yt-dlp новою офіційною збіркою (zip «onedir»): розпаковуємо поруч і підміняємо одним кроком.
    static func replace(withZip zip: URL, version: String) -> Bool {
        let fm = FileManager.default
        let dst = supportDir.appendingPathComponent("yt-dlp"), tmp = supportDir.appendingPathComponent("yt-dlp.new")
        let old = supportDir.appendingPathComponent("yt-dlp.old")
        try? fm.removeItem(at: tmp); try? fm.removeItem(at: old)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", zip.path, tmp.path]
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        guard p.terminationStatus == 0, fm.isExecutableFile(atPath: tmp.appendingPathComponent("yt-dlp_macos").path) else { return false }
        try? version.write(to: tmp.appendingPathComponent("VERSION"), atomically: true, encoding: .utf8)
        if fm.fileExists(atPath: dst.path) { try? fm.moveItem(at: dst, to: old) }
        guard (try? fm.moveItem(at: tmp, to: dst)) != nil else {
            try? fm.moveItem(at: old, to: dst)   // не вдалось — повертаємо як було
            return false
        }
        try? fm.removeItem(at: old)
        try? fm.removeItem(at: zip)
        return true
    }

    /// Запуск yt-dlp; повертає stdout.
    static func run(_ args: [String]) async throws -> Data {
        _ = ensureInstalled   // перший виклик дочекається копіювання вкладеного yt-dlp
        guard let bin = binary else { throw Failure.notFound }
        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = bin
                p.arguments = args
                let out = Pipe(), err = Pipe()
                p.standardOutput = out
                p.standardError = err
                do { try p.run() } catch { cont.resume(throwing: error); return }
                // читаємо до завершення — інакше великий JSON заблокує канал
                let data = out.fileHandleForReading.readDataToEndOfFile()
                let errData = err.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                if p.terminationStatus == 0 {
                    cont.resume(returning: data)
                } else {
                    let msg = String(data: errData, encoding: .utf8)?
                        .components(separatedBy: "\n").last { $0.contains("ERROR") } ?? L("yt-dlp завершився з помилкою")
                    cont.resume(throwing: Failure.failed(msg.replacingOccurrences(of: "ERROR: ", with: "")))
                }
            }
        }
    }

    /// Аргументи авторизації: свіжий файл cookies (за потреби — оновлюємо з браузера).
    static func authArgs() async throws -> [String] {
        try FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        let attrs = try? FileManager.default.attributesOfItem(atPath: cookiesFile.path)
        let age = (attrs?[.modificationDate] as? Date).map { Date().timeIntervalSince($0) } ?? .infinity
        if age > 12 * 3600 {
            // спершу браузер, у якому знайшли вхід минулого разу; не вийшло — шукаємо заново
            if let b = browser, await export(from: b) {} else if await detectBrowser() == nil {
                throw Failure.failed(L("Не знайшов входу в YouTube Music у жодному браузері. Увійди на music.youtube.com у своєму браузері й спробуй ще раз."))
            }
        }
        return ["--cookies", cookiesFile.path]
    }

    /// Шукає браузер, де користувач залогінений у YouTube Music: спершу браузер за замовчуванням, далі решта встановлених.
    @discardableResult
    static func detectBrowser() async -> String? {
        let installed = browsers.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundle) != nil }
        let defaultBundle = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://music.youtube.com")!)
            .flatMap { Bundle(url: $0)?.bundleIdentifier }
        let ordered = installed.sorted { a, _ in a.bundle == defaultBundle }
        for b in ordered where await export(from: b.id) {
            browser = b.id
            return b.id
        }
        return nil
    }

    /// Експортує cookies із браузера; true — якщо там справді є вхід у YouTube.
    private static func export(from b: String) async -> Bool {
        let tmp = supportDir.appendingPathComponent(".cookies-\(b).txt")
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard (try? await run(["--cookies-from-browser", b, "--cookies", tmp.path,
                                "--flat-playlist", "--playlist-items", "0", "-J",
                                "https://www.youtube.com/playlist?list=LM"])) != nil,
              let text = try? String(contentsOf: tmp, encoding: .utf8),
              text.contains("youtube.com"), text.contains("SAPISID") else { return false }
        try? FileManager.default.removeItem(at: cookiesFile)
        guard (try? FileManager.default.moveItem(at: tmp, to: cookiesFile)) != nil else { return false }
        // лише власник може читати файл із cookies
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cookiesFile.path)
        return true
    }

    /// Перепідключення: забути старий вхід і знайти його заново.
    static func resetLogin() {
        try? FileManager.default.removeItem(at: cookiesFile)
        browser = nil
    }

    static func json(_ args: [String]) async throws -> [String: Any] {
        let data = try await run(try await authArgs() + args)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure.failed(L("Неочікувана відповідь від YouTube"))
        }
        return obj
    }

    /// Пряме посилання на звук (m4a/AAC — його нативно грає macOS). Діє кілька годин.
    static func streamURL(videoID: String) async throws -> URL {
        let data = try await run(try await authArgs() + [
            "-f", "bestaudio[ext=m4a]/bestaudio", "--print", "urls", "--no-playlist",
            "https://music.youtube.com/watch?v=\(videoID)",
        ])
        guard let s = String(data: data, encoding: .utf8)?.split(separator: "\n").first,
              let url = URL(string: String(s)) else { throw Failure.failed(L("Не вдалось отримати звук треку")) }
        return url
    }
}
