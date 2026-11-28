import Foundation

/// Таймер сну: за хвилину до кінця музика плавно стихає, робот засинає разом із нею.
@MainActor
final class SleepTimer: ObservableObject {
    @Published private(set) var endDate: Date?
    @Published private(set) var remaining: TimeInterval = 0
    /// «Після цього треку» (для плеєра Budby; для браузера рахуємо, скільки лишилось треку).
    @Published private(set) var afterTrack = false

    private let face: FaceModel
    private let player: AppPlayer
    private var timer: Timer?
    private var externalVolume: Int?
    static let fade: TimeInterval = 60   // остання хвилина — стихає

    var isActive: Bool { endDate != nil || afterTrack }

    init(face: FaceModel, player: AppPlayer) {
        self.face = face
        self.player = player
        player.onQueueEndedForSleep = { [weak self] in self?.finish() }
    }

    func set(minutes: Int) {
        cancel(silently: true)
        endDate = Date().addingTimeInterval(TimeInterval(minutes * 60))
        start()
        face.comment(.sleepTimer, chance: 1, force: true)
    }

    /// Після цього треку: у Budby — як дограє; у браузері чи Spotify — скільки лишилось до кінця треку.
    func setAfterTrack() {
        cancel(silently: true)
        if face.playerTab == .app || face.nowPlaying?.isPlaying != true {
            afterTrack = true
            player.stopAfterCurrent = true
        } else if let np = face.nowPlaying, np.duration > 0 {
            endDate = Date().addingTimeInterval(max(5, np.duration - np.livePosition()))
        }
        start()
        face.comment(.sleepTimer, chance: 1, force: true)
    }

    func cancel(silently: Bool = false) {
        timer?.invalidate(); timer = nil
        endDate = nil; afterTrack = false; remaining = 0
        player.stopAfterCurrent = false
        player.sleepFade = 0
        face.drowsy = 0
        restoreExternalVolume()
    }

    private func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        guard let end = endDate else { return }
        remaining = max(0, end.timeIntervalSinceNow)
        // остання хвилина: гучність стихає, робот куняє
        let k = remaining < Self.fade ? 1 - remaining / Self.fade : 0
        player.sleepFade = k
        face.drowsy = k
        if k > 0, face.playerTab != .app, let np = face.nowPlaying, np.isPlaying, let v = np.volume ?? externalVolume {
            if externalVolume == nil { externalVolume = v }
            let target = Int(Double(externalVolume!) * (1 - k))
            if abs(target - v) >= 3 { face.control(.volume(target)) }
        }
        if remaining <= 0 { finish() }
    }

    private func finish() {
        timer?.invalidate(); timer = nil
        if player.isPlaying { player.pauseForSleep() }
        if let np = face.nowPlaying, np.isPlaying, np.canControl { face.control(.toggle) }
        // гучність браузера повертаємо, коли вже на паузі — наступного разу не буде тихо
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.restoreExternalVolume() }
        endDate = nil; afterTrack = false; remaining = 0
        player.stopAfterCurrent = false
        player.sleepFade = 0
        face.drowsy = 0
        face.comment(.goodNight, chance: 1, force: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.face.setMood(.sleepy) }
    }

    private func restoreExternalVolume() {
        if let v = externalVolume { face.control(.volume(v)) }
        externalVolume = nil
    }
}
