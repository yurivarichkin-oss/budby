import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    let face = FaceModel()
    var player: AppPlayer!
    var tray: TrayController?
    var listener: Listener?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.migrateFromBuddy()
        face.boot()   // пробудження робота
        player = AppPlayer()
        tray = TrayController(face: face, player: player)
        listener = Listener(face: face, player: player)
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

    private var shuttingDown = false

    /// Перед виходом — анімація вимкнення (з меню трею, кнопки «Вийти» чи ⌘Q).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if shuttingDown { return .terminateNow }
        shuttingDown = true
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
