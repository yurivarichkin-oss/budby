import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    let face = FaceModel()
    var player: AppPlayer!
    var spotify: SpotifyLibrary!
    var local: LocalLibrary!
    var sleep: SleepTimer!
    var lyrics: Lyrics!
    var updater: Updater!
    var tray: TrayController?
    var listener: Listener?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.migrateFromBuddy()
        DispatchQueue.global(qos: .utility).async { _ = YTDLP.ensureInstalled }   // вкладений yt-dlp — у теку підтримки
        face.boot()   // пробудження робота
        player = AppPlayer()
        spotify = SpotifyLibrary()
        local = LocalLibrary()
        sleep = SleepTimer(face: face, player: player)
        lyrics = Lyrics()   // до панелі й слухача — обидва ним користуються
        updater = Updater()
        updater.onAvailable = { [weak self] v in self?.face.comment(.updateAvailable(v), force: true) }
        updater.start()
        // для перевірки оновлення без інтерфейсу: Budby --update-now
        if CommandLine.arguments.contains("--update-now") {
            Task { await updater.check(); await updater.install() }
        }
        // і для yt-dlp: Budby --update-ytdlp-now
        if CommandLine.arguments.contains("--update-ytdlp-now") {
            Task { await updater.updateYTDLP() }
        }
        tray = TrayController(face: face, player: player, spotify: spotify, local: local, sleep: sleep, lyrics: lyrics,
                              updater: updater)
        // перший запуск — після пробудження робот сам показує, звідки слухати музику
        if !UserDefaults.standard.bool(forKey: "onboarded") {
            DispatchQueue.main.asyncAfter(deadline: .now() + PowerPose.bootDuration + 0.3) { [weak self] in self?.tray?.show() }
        }
        listener = Listener(face: face, player: player, lyrics: lyrics)
        listener?.start()
    }

    /// Раніше застосунок звався Buddy: переносимо вхід у YouTube Music і налаштування.
    private static func migrateFromBuddy() {
        let fm = FileManager.default
        let support = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let old = support.appendingPathComponent("Buddy"), new = support.appendingPathComponent("Budby")
        if fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) {
            try? fm.moveItem(at: old, to: new)
        }
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "migrated") == nil, let prev = UserDefaults(suiteName: "app.buddy.player") {
            for key in ["connected", "volume", "playlist"] {
                if let v = prev.object(forKey: key) { defaults.set(v, forKey: key) }
            }
            defaults.set(true, forKey: "migrated")
        }
    }

    /// Повернення з браузера після входу в Spotify (budby://spotify-callback?code=…).
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { MainActor.assumeIsolated { SpotifyAuth.shared.handle(url) } }
    }

    private var shuttingDown = false

    /// Перед виходом — анімація вимкнення (з меню трею, кнопки «Вийти» чи ⌘Q).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if shuttingDown { return .terminateNow }
        shuttingDown = true
        ListeningLog.shared.finish()   // поточний трек — у журнал
        face.shutdown {
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@main
enum BudbyApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)   // лише трей, без Dock
        app.run()
    }
}
