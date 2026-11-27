import AVFoundation
import Combine
import Foundation

struct LibraryPlaylist: Identifiable, Hashable {
    let id: String
    let title: String
}

struct LibraryTrack: Identifiable, Hashable {
    let id: String
    let title: String
    let artist: String?
    let duration: Double
    let thumbnail: URL?
}

/// Власний плеєр Budby: бібліотека YouTube Music, потокове відтворення, своя гучність.
@MainActor
final class AppPlayer: ObservableObject {
    enum State: Equatable { case disconnected, connecting, ready, failed(String) }

    @Published private(set) var state: State = .disconnected
    @Published private(set) var playlists: [LibraryPlaylist] = []
    @Published private(set) var selectedPlaylist: LibraryPlaylist?
    @Published private(set) var tracks: [LibraryTrack] = []
    @Published private(set) var loadingTracks = false

    @Published private(set) var queue: [LibraryTrack] = []
    @Published private(set) var index: Int?
    @Published private(set) var isPlaying = false
    @Published private(set) var buffering = false
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var volume: Double = 0.8 { didSet { player.volume = Float(volume); UserDefaults.standard.set(volume, forKey: "volume") } }

    var current: LibraryTrack? { index.flatMap { queue.indices.contains($0) ? queue[$0] : nil } }

    /// Почали грати в Budby (щоб поставити браузер на паузу й показати вкладку «Budby»).
    var onStartedPlaying: (() -> Void)?
    /// Змінився трек (для настрою й реакцій).
    var onTrackChange: ((LibraryTrack?) -> Void)?

    private let player = AVPlayer()
    private var urlCache: [String: (url: URL, at: Date)] = [:]
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var statusObs: AnyCancellable?
    private var loadTask: Task<Void, Never>?

    init() {
        let saved = UserDefaults.standard.object(forKey: "volume") as? Double
        volume = saved ?? 0.8
        player.volume = Float(volume)
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
                                                      queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.position = t.seconds.isFinite ? t.seconds : 0
                if let d = self.player.currentItem?.duration.seconds, d.isFinite, d > 0 { self.duration = d }
            }
        }
        statusObs = player.publisher(for: \.timeControlStatus).receive(on: RunLoop.main).sink { [weak self] s in
            self?.isPlaying = s == .playing
            self?.buffering = s == .waitingToPlayAtSpecifiedRate
        }
        if UserDefaults.standard.bool(forKey: "connected") { connect() }
    }

    // MARK: - Бібліотека

    func connect() {
        state = .connecting
        Task {
            do {
                async let feed = YTDLP.json(["--flat-playlist", "-J", "https://www.youtube.com/feed/playlists"])
                var list = [LibraryPlaylist(id: "LM", title: "❤ Вподобані")]
                for e in (try await feed)["entries"] as? [[String: Any]] ?? [] {
                    guard let id = e["id"] as? String, let title = e["title"] as? String,
                          id != "LM", id != "LL" else { continue }
                    list.append(LibraryPlaylist(id: id, title: title))
                }
                playlists = list
                state = .ready
                UserDefaults.standard.set(true, forKey: "connected")
                let last = UserDefaults.standard.string(forKey: "playlist")
                select(list.first { $0.id == last } ?? list[0])
            } catch {
                state = .failed(Self.friendly(error))
            }
        }
    }

    func select(_ p: LibraryPlaylist) {
        selectedPlaylist = p
        UserDefaults.standard.set(p.id, forKey: "playlist")
        loadTask?.cancel()
        loadingTracks = true
        loadTask = Task {
            defer { loadingTracks = false }
            do {
                let j = try await YTDLP.json(["--flat-playlist", "-J", "https://www.youtube.com/playlist?list=\(p.id)"])
                guard !Task.isCancelled else { return }
                tracks = (j["entries"] as? [[String: Any]] ?? []).compactMap(Self.track)
            } catch {
                if !Task.isCancelled { state = .failed(Self.friendly(error)) }
            }
        }
    }

    private static func track(_ e: [String: Any]) -> LibraryTrack? {
        guard let id = e["id"] as? String, let title = e["title"] as? String else { return nil }
        let artist = ((e["channel"] ?? e["uploader"]) as? String)?
            .replacingOccurrences(of: " - Topic", with: "")
        let thumbs = e["thumbnails"] as? [[String: Any]] ?? []
        let thumb = (thumbs.last?["url"] as? String).flatMap(URL.init(string:))
            ?? URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg")
        return LibraryTrack(id: id, title: title, artist: artist, duration: e["duration"] as? Double ?? 0, thumbnail: thumb)
    }

    private static func friendly(_ e: Error) -> String {
        let m = e.localizedDescription
        if m.contains("cookies") || m.contains("keychain") || m.contains("Keyring") {
            return "Не вдалось узяти вхід із Chrome. Переконайся, що ти залогінений у YouTube Music у Chrome, і дозволь доступ до «Chrome Safe Storage»."
        }
        return m
    }

    // MARK: - Відтворення

    func play(_ t: LibraryTrack, in list: [LibraryTrack]) {
        queue = list
        index = list.firstIndex(of: t) ?? 0
        startCurrent()
    }

    func toggle() {
        if player.currentItem == nil {
            if current != nil { startCurrent() } else if let first = tracks.first { play(first, in: tracks) }
            return
        }
        if isPlaying { player.pause() } else { player.play(); onStartedPlaying?() }
    }

    func next() {
        guard let i = index, !queue.isEmpty else { return }
        index = (i + 1) % queue.count
        startCurrent()
    }

    func previous() {
        // як у звичайних плеєрах: після 3 с — на початок треку
        if position > 3 { seek(0); return }
        guard let i = index, !queue.isEmpty else { return }
        index = (i - 1 + queue.count) % queue.count
        startCurrent()
    }

    func seek(_ s: Double) {
        player.seek(to: CMTime(seconds: s, preferredTimescale: 600))
        position = s
    }

    private func startCurrent() {
        guard let t = current else { return }
        player.pause()
        position = 0
        duration = t.duration
        buffering = true
        onTrackChange?(t)
        Task {
            do {
                let url = try await stream(t.id)
                guard current?.id == t.id else { return }   // поки чекали — перемкнули
                let item = AVPlayerItem(url: url)
                if let o = endObserver { NotificationCenter.default.removeObserver(o) }
                endObserver = NotificationCenter.default.addObserver(
                    forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
                ) { [weak self] _ in MainActor.assumeIsolated { self?.next() } }
                player.replaceCurrentItem(with: item)
                player.play()
                onStartedPlaying?()
                prefetchNext()
            } catch {
                buffering = false
                state = .failed(Self.friendly(error))
            }
        }
    }

    /// Посилання живуть кілька годин — кешуємо на 3 год.
    private func stream(_ id: String) async throws -> URL {
        if let c = urlCache[id], Date().timeIntervalSince(c.at) < 3 * 3600 { return c.url }
        let url = try await YTDLP.streamURL(videoID: id)
        urlCache[id] = (url, Date())
        return url
    }

    /// Готуємо наступний трек заздалегідь — щоб між треками не було паузи.
    private func prefetchNext() {
        guard let i = index, queue.count > 1 else { return }
        let next = queue[(i + 1) % queue.count]
        Task { _ = try? await stream(next.id) }
    }

    func pauseForExternal() { if isPlaying { player.pause() } }
}
