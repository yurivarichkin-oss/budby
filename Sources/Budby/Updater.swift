import AppKit
import CryptoKit
import Foundation

/// Автооновлення Budby з релізів GitHub і yt-dlp з його офіційних релізів.
/// Завантажене Budby саме не отримує позначки «з інтернету», тож після оновлення macOS не блокує запуск.
@MainActor
final class Updater: ObservableObject {
    static let repo = "yurivarichkin-oss/budby"

    struct Release: Equatable {
        let version: String
        let notes: String
        let dmg: URL
        let sha256: URL?
    }

    enum State: Equatable {
        case idle, checking, upToDate
        case available(Release)
        case downloading(Double)
        case installing
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var lastCheck: Date? = UserDefaults.standard.object(forKey: "updateLastCheck") as? Date
    @Published var automatic = UserDefaults.standard.object(forKey: "updateAutomatic") as? Bool ?? true {
        didSet { UserDefaults.standard.set(automatic, forKey: "updateAutomatic") }
    }
    @Published private(set) var ytdlpVersion = YTDLP.installedVersion ?? "—"

    /// Сказати роботу «є оновлення!».
    var onAvailable: ((String) -> Void)?
    private var timer: Timer?

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// Раз на добу (і через хвилину після запуску) — якщо автоматичні оновлення увімкнені.
    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in self?.dailyCheck() }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.dailyCheck() }
        }
    }

    private func dailyCheck() {
        guard automatic, Date().timeIntervalSince(lastCheck ?? .distantPast) > 20 * 3600 else { return }
        Task {
            await check(silent: true)
            await updateYTDLP()
        }
    }

    // MARK: - Budby

    func check(silent: Bool = false) async {
        if case .downloading = state { return }
        state = .checking
        lastCheck = Date()
        UserDefaults.standard.set(lastCheck, forKey: "updateLastCheck")
        do {
            let j = try await Self.json("https://api.github.com/repos/\(Self.repo)/releases/latest")
            guard let tag = j["tag_name"] as? String else { throw Failure.message(L("Не вдалось перевірити оновлення")) }
            let version = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            let assets = j["assets"] as? [[String: Any]] ?? []
            func asset(_ suffix: String) -> URL? {
                (assets.first { ($0["name"] as? String)?.hasSuffix(suffix) == true }?["browser_download_url"] as? String)
                    .flatMap(URL.init(string:))
            }
            guard Self.isNewer(version, than: Self.currentVersion), let dmg = asset(".dmg") else {
                state = .upToDate
                return
            }
            let r = Release(version: version, notes: Self.firstSection(j["body"] as? String ?? ""), dmg: dmg, sha256: asset(".sha256"))
            state = .available(r)
            if silent { onAvailable?(version) }
        } catch {
            state = silent ? .idle : .failed(error.localizedDescription)
        }
    }

    /// Завантажити, перевірити й встановити — і перезапуститися новою версією.
    func install() async {
        guard case .available(let r) = state else { return }
        let target = Bundle.main.bundleURL
        guard FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
            state = .failed(L("Немає доступу до теки з Budby — перенеси його в «Програми»"))
            return
        }
        do {
            state = .downloading(0)
            let dmg = try await download(r.dmg)
            if let sumURL = r.sha256 {
                let expected = try await Self.text(sumURL).split(separator: " ").first.map(String.init) ?? ""
                guard try Self.sha256(dmg) == expected else { throw Failure.message(L("Контрольна сума не збігається — оновлення скасовано")) }
            }
            state = .installing
            let staged = try await Task.detached { try Self.stage(dmg: dmg, next: target) }.value
            Self.relaunch(replacing: target, with: staged)
            // завершуємось поза цією async-задачею: інакше вихід (з анімацією вимкнення) чекав би
            // на головний потік, який зайнятий самою задачею, — взаємне блокування
            // через цикл подій (як «Вийти» з меню), а не через чергу головного потоку: анімація вимкнення
            // сама завершується блоком цієї черги, і вкладений у неї вихід ніколи б його не дочекався
            RunLoop.main.perform(inModes: [.default]) { NSApp.terminate(nil) }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Монтуємо DMG, копіюємо Budby.app поруч із поточним (Budby.app.update) і перевіряємо підпис.
    nonisolated private static func stage(dmg: URL, next target: URL) throws -> URL {
        let mount = FileManager.default.temporaryDirectory.appendingPathComponent("budby-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        try shell("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, dmg.path])
        defer { _ = try? shell("/usr/bin/hdiutil", ["detach", "-quiet", mount.path]) }
        let staged = target.deletingLastPathComponent().appendingPathComponent("Budby.app.update")
        try? FileManager.default.removeItem(at: staged)
        try shell("/usr/bin/ditto", [mount.appendingPathComponent("Budby.app").path, staged.path])
        try shell("/usr/bin/codesign", ["--verify", "--strict", staged.path])
        return staged
    }

    /// Невеликий помічник: дочекатися виходу Budby, замінити застосунок і запустити нову версію.
    private static func relaunch(replacing target: URL, with staged: URL) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = """
        while kill -0 \(pid) 2>/dev/null; do sleep 0.3; done
        rm -rf "\(target.path)" && mv "\(staged.path)" "\(target.path)" && open "\(target.path)"
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script]
        try? p.run()
    }

    // MARK: - yt-dlp

    /// Свіжий yt-dlp з офіційних релізів (з перевіркою контрольної суми) — у теку підтримки.
    func updateYTDLP() async {
        guard let installed = YTDLP.installedVersion,
              let j = try? await Self.json("https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest"),
              let tag = j["tag_name"] as? String, Self.isNewer(tag, than: installed) else { return }
        let base = "https://github.com/yt-dlp/yt-dlp/releases/download/\(tag)"
        guard let zipURL = URL(string: "\(base)/yt-dlp_macos.zip"), let sumsURL = URL(string: "\(base)/SHA2-256SUMS"),
              let zip = try? await download(zipURL, progress: false),
              let sums = try? await Self.text(sumsURL),
              let expected = sums.split(separator: "\n").first(where: { $0.hasSuffix(" yt-dlp_macos.zip") })?
                .split(separator: " ").first.map(String.init),
              (try? Self.sha256(zip)) == expected else { return }
        let ok = await Task.detached { YTDLP.replace(withZip: zip, version: tag) }.value
        if ok { ytdlpVersion = tag }
    }

    // MARK: - Допоміжне

    enum Failure: LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let m) = self { m } else { nil } }
    }

    /// Звичайне системне завантаження файлу (швидко); прогрес читаємо кілька разів на секунду.
    private func download(_ url: URL, progress: Bool = true) async throws -> URL {
        let dst = FileManager.default.temporaryDirectory.appendingPathComponent("budby-\(UUID().uuidString)-\(url.lastPathComponent)")
        var task: URLSessionDownloadTask?
        let ticker = progress ? Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let t = task, t.countOfBytesExpectedToReceive > 0 else { return }
                self?.state = .downloading(Double(t.countOfBytesReceived) / Double(t.countOfBytesExpectedToReceive))
            }
        } : nil
        defer { ticker?.invalidate() }
        return try await withCheckedThrowingContinuation { cont in
            let t = URLSession.shared.downloadTask(with: url) { tmp, response, error in
                if let error { cont.resume(throwing: error); return }
                guard let tmp, (response as? HTTPURLResponse)?.statusCode == 200 else {
                    cont.resume(throwing: Failure.message(L("Не вдалось завантажити оновлення"))); return
                }
                do {
                    // тимчасовий файл зникне після виходу з цього блоку — переносимо одразу
                    try FileManager.default.moveItem(at: tmp, to: dst)
                    cont.resume(returning: dst)
                } catch { cont.resume(throwing: error) }
            }
            task = t
            t.resume()
        }
    }

    nonisolated private static func json(_ s: String) async throws -> [String: Any] {
        var req = URLRequest(url: URL(string: s)!)
        req.setValue("Budby-Updater", forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (d, r) = try await URLSession.shared.data(for: req)
        guard (r as? HTTPURLResponse)?.statusCode == 200,
              let j = try JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            throw Failure.message(L("Не вдалось перевірити оновлення"))
        }
        return j
    }

    nonisolated private static func text(_ url: URL) async throws -> String {
        let (d, _) = try await URLSession.shared.data(from: url)
        return String(data: d, encoding: .utf8) ?? ""
    }

    nonisolated static func sha256(_ file: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: file)
        defer { try? h.close() }
        var hasher = SHA256()
        while let chunk = try h.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    @discardableResult
    nonisolated private static func shell(_ path: String, _ args: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let out = Pipe(); p.standardOutput = out; p.standardError = out
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw Failure.message("\((path as NSString).lastPathComponent): \(String(data: data, encoding: .utf8) ?? "")")
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    /// «1.2.10» новіше за «1.2.9»; працює й для дат yt-dlp «2026.12.01».
    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    /// Перша частина опису релізу (до розділювача) — коротко, що нового.
    nonisolated private static func firstSection(_ body: String) -> String {
        String(body.components(separatedBy: "\n---").first ?? body).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
