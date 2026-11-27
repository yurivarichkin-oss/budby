import Foundation

/// Обгортка над yt-dlp: бібліотека YouTube Music і посилання на звук.
/// Вхід — через браузер, де користувач уже залогінений (cookies експортуються у файл раз на 12 год).
enum YTDLP {
    enum Failure: LocalizedError {
        case notFound, failed(String)
        var errorDescription: String? {
            switch self {
            case .notFound: "Не знайдено yt-dlp — без нього Budby не може грати музику з YouTube Music."
            case .failed(let m): m
            }
        }
    }

    /// Браузер, з якого беремо вхід у YouTube Music.
    static var browser: String {
        get { UserDefaults.standard.string(forKey: "cookieBrowser") ?? "chrome" }
        set {
            UserDefaults.standard.set(newValue, forKey: "cookieBrowser")
            // новий браузер — новий вхід
            try? FileManager.default.removeItem(at: supportDir.appendingPathComponent("cookies.txt"))
        }
    }

    static let supportDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Budby")
    private static var cookiesFile: URL { supportDir.appendingPathComponent("cookies.txt") }

    /// Де шукати yt-dlp: усередині застосунку, у теці підтримки, Homebrew, venv TapeSync (розробка).
    static var binary: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [
            Bundle.main.resourceURL?.appendingPathComponent("yt-dlp"),
            supportDir.appendingPathComponent("bin/yt-dlp"),
            URL(fileURLWithPath: "/opt/homebrew/bin/yt-dlp"),
            URL(fileURLWithPath: "/usr/local/bin/yt-dlp"),
            home.appendingPathComponent("Projects/tapesync/venv/bin/yt-dlp"),
        ]
        return candidates.compactMap { $0 }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// Запуск yt-dlp; повертає stdout.
    static func run(_ args: [String]) async throws -> Data {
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
                        .components(separatedBy: "\n").last { $0.contains("ERROR") } ?? "yt-dlp завершився з помилкою"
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
            _ = try await run(["--cookies-from-browser", browser, "--cookies", cookiesFile.path,
                               "--flat-playlist", "--playlist-items", "0", "-J",
                               "https://www.youtube.com/playlist?list=LM"])
            // лише власник може читати файл із cookies
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cookiesFile.path)
        }
        return ["--cookies", cookiesFile.path]
    }

    static func json(_ args: [String]) async throws -> [String: Any] {
        let data = try await run(try await authArgs() + args)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure.failed("Неочікувана відповідь від YouTube")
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
              let url = URL(string: String(s)) else { throw Failure.failed("Не вдалось отримати звук треку") }
        return url
    }
}
