import AVFoundation
import Combine
import Foundation
import SwiftUI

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
    /// Локальний файл (бібліотека на Mac); nil — трек YouTube Music.
    var file: URL? = nil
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
    @Published private(set) var refreshing = false
    /// Усі треки з усіх плейлистів (для пошуку в бібліотеці).
    @Published private(set) var library: [LibraryTrack] = []
    /// Пошук у всьому YouTube Music.
    @Published private(set) var online: [LibraryTrack] = []
    @Published private(set) var onlineQuery = ""
    @Published private(set) var searchingOnline = false
    private var searchTask: Task<Void, Never>?
    /// Вподобані треки (з плейлиста LM) — для сердечка.
    @Published private(set) var liked: Set<String> = []
    /// Готуємо добірку «✨ Від Budby».
    @Published private(set) var makingMix = false
    static let mixPlaylist = LibraryPlaylist(id: "budby-mix", title: "✨ Від Budby")

    // MARK: сховище
    @Published private(set) var storage = TrackStore.Stats()
    @Published private(set) var singles: Set<String> = Set(TrackStore.shared.offlineSingles.map(\.id))
    @Published var cacheLimitGB = TrackStore.cacheLimitGB {
        didSet { TrackStore.cacheLimitGB = cacheLimitGB; Task { await store.evictIfNeeded(); refreshStorage() } }
    }
    @Published var highQuality = TrackStore.highQuality { didSet { TrackStore.highQuality = highQuality } }
    /// Розумне завантаження: Budby сам тримає офлайн те, що ти найімовірніше захочеш послухати.
    @Published var smartDownload = UserDefaults.standard.bool(forKey: "smartDownload") {
        didSet { UserDefaults.standard.set(smartDownload, forKey: "smartDownload"); runSmartDownload() }
    }
    /// Ліміт офлайн-сховища, коли увімкнене розумне завантаження (ГБ).
    @Published var smartLimitGB = UserDefaults.standard.object(forKey: "smartLimitGB") as? Int ?? 5 {
        didSet { UserDefaults.standard.set(smartLimitGB, forKey: "smartLimitGB"); runSmartDownload() }
    }
    @Published private(set) var smartBusy = false
    private var smartTimer: Timer?
    /// Грати лише завантажене (літак, мобільний інтернет).
    @Published var offlineOnly = UserDefaults.standard.bool(forKey: "offlineOnly") {
        didSet { UserDefaults.standard.set(offlineOnly, forKey: "offlineOnly") }
    }
    private var loadedAt = Date.distantPast
    private var refreshTimer: Timer?

    @Published private(set) var queue: [LibraryTrack] = []
    @Published private(set) var index: Int?
    @Published private(set) var isPlaying = false
    @Published private(set) var buffering = false
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var volume: Double = 0.8 { didSet { applyVolume(); UserDefaults.standard.set(volume, forKey: "volume") } }
    /// Розумна гучність: плавно підсилює кульмінації.
    @Published var smartVolume = true {
        didSet {
            applyVolume(); UserDefaults.standard.set(smartVolume, forKey: "smartVolume")
            if smartVolume && !oldValue && state != .disconnected { onEvent?(.smartVolumeOn) }
        }
    }
    /// Кульмінації поточного треку (коли трек уже на диску й проаналізований).
    @Published private(set) var climax: ClimaxMap?
    /// 0…1 — наскільки зараз підсилено (для робота й інтерфейсу).
    @Published private(set) var boost: Double = 0
    /// Треки, що вже є на диску; офлайн-плейлисти; прогрес їх завантаження.
    @Published private(set) var downloaded: Set<String> = []
    @Published private(set) var offline: Set<String> = TrackStore.shared.offlinePlaylists
    @Published private(set) var offlineProgress: [String: (done: Int, total: Int)] = [:]
    /// Бібліотека з диска (нема інтернету).
    @Published private(set) var offlineMode = false

    var current: LibraryTrack? { index.flatMap { queue.indices.contains($0) ? queue[$0] : nil } }

    enum Repeat: String { case off, all, one }
    @Published var shuffle = UserDefaults.standard.bool(forKey: "shuffle") {
        didSet {
            UserDefaults.standard.set(shuffle, forKey: "shuffle"); reorder()
            if shuffle != oldValue { onEvent?(shuffle ? .shuffleOn : .shuffleOff) }
        }
    }
    @Published var repeatMode = Repeat(rawValue: UserDefaults.standard.string(forKey: "repeat") ?? "") ?? .all {
        didSet { UserDefaults.standard.set(repeatMode.rawValue, forKey: "repeat"); prefetchNext() }
    }
    /// Черга в початковому порядку (щоб повернути його, коли вимикаєш перемішування).
    private var baseQueue: [LibraryTrack] = []

    /// Почали грати в Budby (щоб поставити браузер на паузу й показати вкладку «Budby»).
    var onStartedPlaying: (() -> Void)?
    // MARK: таймер сну
    /// 0…1 — таймер сну приглушує гучність в останню хвилину.
    var sleepFade: Double = 0
    /// Зупинитися, коли дограє поточний трек.
    var stopAfterCurrent = false
    var onQueueEndedForSleep: (() -> Void)?

    func pauseForSleep() { player.pause() }

    /// Точна позиція зараз (для тексту пісні).
    func currentTime() -> Double {
        let t = player.currentTime().seconds
        return t.isFinite ? t : position
    }

    /// Подія для коментаря робота (лайк, пропуск, перемішування…).
    var onEvent: ((Phrases.Event) -> Void)?
    /// Змінилось підсилення кульмінації 0…1 (робот «збуджується»).
    var onBoost: ((Double) -> Void)?
    /// Змінився трек (для настрою й реакцій).
    var onTrackChange: ((LibraryTrack?) -> Void)?

    /// Поточний плеєр. Під час кросфейду новий трек грає в новому плеєрі, а старий плавно стихає й зникає.
    private var player = AVPlayer()
    /// Плеєр, що стихає (кросфейд), і прогрес переходу.
    private var fading: (player: AVPlayer, from: Float)?
    private var fadeStart: Date?
    private static let fadeDuration = 4.0
    private var urlCache: [String: (url: URL, at: Date)] = [:]
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var statusObs: AnyCancellable?
    private var loadTask: Task<Void, Never>?
    private var volumeTimer: Timer?
    private let store = TrackStore.shared

    init() {
        let saved = UserDefaults.standard.object(forKey: "volume") as? Double
        volume = saved ?? 0.8
        smartVolume = UserDefaults.standard.object(forKey: "smartVolume") as? Bool ?? true
        refreshDownloaded()
        // гучність перераховуємо 20 разів/с — підйоми на кульмінаціях тривають секунди, тож це плавно
        volumeTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyVolume() }
        }
        observe(player)
        if UserDefaults.standard.bool(forKey: "connected") { connect() }
        // розумне завантаження оновлюється раз на 2 години
        smartTimer = Timer.scheduledTimer(withTimeInterval: 7200, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.runSmartDownload() }
        }
        // плейлист тихо оновлюється: лайк на YouTube з'являється без перевибору плейлиста
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    // MARK: - Бібліотека

    func connect() {
        state = .connecting
        Task {
            do {
                async let feed = YTDLP.json(["--flat-playlist", "-J", "https://www.youtube.com/feed/playlists"])
                var list = [LibraryPlaylist(id: "LM", title: "❤ Вподобані")]
                if store.loadTracks(Self.mixPlaylist.id) != nil { list.append(Self.mixPlaylist) }
                for e in (try await feed)["entries"] as? [[String: Any]] ?? [] {
                    guard let id = e["id"] as? String, let title = e["title"] as? String,
                          id != "LM", id != "LL" else { continue }
                    list.append(LibraryPlaylist(id: id, title: title))
                }
                playlists = list
                offlineMode = false
                await store.savePlaylists(list)
                state = .ready
                UserDefaults.standard.set(true, forKey: "connected")
                let last = UserDefaults.standard.string(forKey: "playlist")
                select(list.first { $0.id == last } ?? list[0])
                indexLibrary(list)
                runSmartDownload()
                onEvent?(.connected)
            } catch {
                // нема інтернету — бібліотека з диска
                if let cached = store.loadPlaylists(), !cached.isEmpty {
                    playlists = cached
                    offlineMode = true
                    state = .ready
                    let last = UserDefaults.standard.string(forKey: "playlist")
                    select(cached.first { $0.id == last } ?? cached[0])
                } else {
                    state = .failed(Self.friendly(error))
                }
            }
        }
    }

    // MARK: - Лайки й добірка

    func isLiked(_ t: LibraryTrack) -> Bool { liked.contains(t.id) }

    /// Трек можна грати без інтернету: свій файл або вже завантажений.
    func isLocal(_ t: LibraryTrack) -> Bool { t.file != nil || store.isDownloaded(t.id) }

    /// Перемішати й увімкнути список (бібліотека на Mac, коли YouTube Music не під'єднаний).
    func playShuffled(_ list: [LibraryTrack]) {
        guard let first = list.randomElement() else { return }
        shuffle = true
        play(first, in: list)
    }

    /// Лайк треку, що грає в браузері (YouTube Music / YouTube).
    func toggleLike(_ np: NowPlayingTrack) {
        guard let id = np.videoID else { return }
        toggleLike(LibraryTrack(id: id, title: np.title, artist: np.artist, duration: np.duration, thumbnail: np.artwork))
    }

    /// Лайк просто в акаунт YouTube Music (трек з'явиться у «Вподобаних» і на сайті).
    func toggleLike(_ t: LibraryTrack) {
        guard t.file == nil, state == .ready else { return }   // свої файли й без YouTube Music — не лайкаємо
        let on = !liked.contains(t.id)
        if on { liked.insert(t.id) } else { liked.remove(t.id) }
        onEvent?(on ? .like : .unlike)
        Task {
            do {
                if on { try await YTMusicAPI.like(t.id) } else { try await YTMusicAPI.unlike(t.id) }
                // одразу оновлюємо збережений список «Вподобаних»
                var lm = store.loadTracks("LM") ?? []
                lm.removeAll { $0.id == t.id }
                if on { lm.insert(t, at: 0) }
                await store.saveTracks(lm, playlist: "LM")
                if selectedPlaylist?.id == "LM" { withAnimation { tracks = lm } }
                rebuildLibrary()
                if on && smartDownload { runSmartDownload() }   // свіжий лайк — одразу в офлайн
            } catch {
                if on { liked.remove(t.id) } else { liked.insert(t.id) }   // не вдалось — повертаємо як було
            }
        }
    }

    /// Складає добірку з того, що ти слухаєш, і вмикає її. false — не вийшло.
    func makeMix(mood: MixMood? = nil) async -> Bool {
        guard state == .ready, !makingMix else { return false }
        makingMix = true
        defer { makingMix = false }
        let likedTracks = store.loadTracks("LM") ?? []
        let mix = await Recommender.mix(liked: likedTracks, known: Set(library.map(\.id)), mood: mood)
        guard !mix.isEmpty else { return false }
        await store.saveTracks(mix, playlist: Self.mixPlaylist.id)
        if !playlists.contains(Self.mixPlaylist) { playlists.insert(Self.mixPlaylist, at: min(1, playlists.count)) }
        select(Self.mixPlaylist)
        // нова добірка під настрій — майже безшовно, кросфейдом із того, що грало
        play(mix[0], in: mix, crossfade: mood != nil)
        return true
    }

    // MARK: - Пошук

    /// Бібліотека для пошуку: усі плейлисти (з диска одразу, з мережі — у фоні, якщо застаріли).
    private func indexLibrary(_ list: [LibraryPlaylist]) {
        rebuildLibrary()
        Task {
            for p in list where p.id != Self.mixPlaylist.id {
                let file = YTDLP.supportDir.appendingPathComponent("library/\(p.id).json")
                let age = ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date)
                    .map { Date().timeIntervalSince($0) } ?? .infinity
                guard age > 6 * 3600 else { continue }
                if let j = try? await YTDLP.json(["--flat-playlist", "-J", "https://www.youtube.com/playlist?list=\(p.id)"]) {
                    await store.saveTracks((j["entries"] as? [[String: Any]] ?? []).compactMap(Self.track), playlist: p.id)
                }
            }
            rebuildLibrary()
        }
    }

    private func rebuildLibrary() {
        var seen = Set<String>(), all: [LibraryTrack] = []
        // спершу поточний плейлист, далі решта
        let order = (selectedPlaylist.map { [$0] } ?? []) + playlists.filter { $0.id != selectedPlaylist?.id }
        for p in order {
            for t in (p.id == selectedPlaylist?.id ? tracks : store.loadTracks(p.id) ?? []) where seen.insert(t.id).inserted {
                all.append(t)
            }
        }
        library = all
        liked = Set((selectedPlaylist?.id == "LM" ? tracks : store.loadTracks("LM") ?? []).map(\.id))
    }

    func searchLibrary(_ q: String) -> [LibraryTrack] {
        let q = q.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        let source = library.isEmpty ? tracks : library
        return Array(source.filter {
            $0.title.localizedStandardContains(q) || ($0.artist?.localizedStandardContains(q) ?? false)
        }.prefix(40))
    }

    /// Почали шукати — робот інколи підхоплює.
    func noteSearch() { onEvent?(.search) }

    func searchOnline(_ q: String) {
        let q = q.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, q != onlineQuery || online.isEmpty else { return }
        searchTask?.cancel()
        onlineQuery = q
        searchingOnline = true
        searchTask = Task {
            defer { if onlineQuery == q { searchingOnline = false } }
            let found = (try? await MusicSearch.songs(q)) ?? []
            guard !Task.isCancelled, onlineQuery == q else { return }
            online = found
        }
    }

    func clearOnline() {
        searchTask?.cancel()
        online = []
        onlineQuery = ""
        searchingOnline = false
    }

    /// Тихо перечитує поточний плейлист (список не зникає, поки йде оновлення).
    func refresh(ifOlderThan age: TimeInterval = 0) {
        guard state == .ready, let p = selectedPlaylist, p.id != Self.mixPlaylist.id, !loadingTracks, !refreshing,
              Date().timeIntervalSince(loadedAt) >= age else { return }
        refreshing = true
        Task {
            defer { refreshing = false }
            guard let j = try? await YTDLP.json(["--flat-playlist", "-J", "https://www.youtube.com/playlist?list=\(p.id)"]),
                  selectedPlaylist?.id == p.id else { return }
            let fresh = (j["entries"] as? [[String: Any]] ?? []).compactMap(Self.track)
            loadedAt = Date()
            offlineMode = false
            guard fresh != tracks else { return }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { tracks = fresh }
            await store.saveTracks(fresh, playlist: p.id)
            if offline.contains(p.id) { downloadAll(p, fresh) }
        }
    }

    func select(_ p: LibraryPlaylist) {
        selectedPlaylist = p
        UserDefaults.standard.set(p.id, forKey: "playlist")
        if p.id == Self.mixPlaylist.id {
            loadTask?.cancel()
            tracks = store.loadTracks(p.id) ?? []
            loadingTracks = false
            return
        }
        loadTask?.cancel()
        loadingTracks = true
        loadTask = Task {
            defer { loadingTracks = false }
            do {
                let j = try await YTDLP.json(["--flat-playlist", "-J", "https://www.youtube.com/playlist?list=\(p.id)"])
                guard !Task.isCancelled else { return }
                tracks = (j["entries"] as? [[String: Any]] ?? []).compactMap(Self.track)
                loadedAt = Date()
                await store.saveTracks(tracks, playlist: p.id)
                rebuildLibrary()
                if offline.contains(p.id) { downloadAll(p, tracks) }   // нові треки в офлайн-плейлисті
            } catch {
                guard !Task.isCancelled else { return }
                if let cached = store.loadTracks(p.id) {
                    tracks = cached
                    offlineMode = true
                } else {
                    state = .failed(Self.friendly(error))
                }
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
            return L("Не вдалось узяти вхід із Chrome. Переконайся, що ти залогінений у YouTube Music у Chrome, і дозволь доступ до «Chrome Safe Storage».")
        }
        return m
    }

    // MARK: - Відтворення

    func play(_ t: LibraryTrack, in list: [LibraryTrack], crossfade: Bool = false) {
        pendingCrossfade = crossfade && isPlaying
        baseQueue = list
        if shuffle {
            // обраний трек — першим, решта — у випадковому порядку
            queue = [t] + list.filter { $0 != t }.shuffled()
            index = 0
        } else {
            queue = list
            index = list.firstIndex(of: t) ?? 0
        }
        startCurrent()
    }

    /// Перемішування увімкнули/вимкнули посеред черги — поточний трек лишається, далі — новий порядок.
    private func reorder() {
        guard let cur = current, !baseQueue.isEmpty else { return }
        if shuffle {
            queue = [cur] + baseQueue.filter { $0 != cur }.shuffled()
            index = 0
        } else {
            queue = baseQueue
            index = baseQueue.firstIndex(of: cur) ?? 0
        }
        prefetchNext()
    }

    func cycleRepeat() {
        repeatMode = switch repeatMode { case .off: .all; case .all: .one; case .one: .off }
        if repeatMode == .one { onEvent?(.repeatOne) } else if repeatMode == .all { onEvent?(.repeatAll) }
    }

    /// Індекс наступного треку з урахуванням повтору; nil — черга скінчилась.
    private func nextIndex(auto: Bool) -> Int? {
        guard let i = index, !queue.isEmpty else { return nil }
        if auto && repeatMode == .one { return i }
        if i + 1 < queue.count { return i + 1 }
        return repeatMode == .off ? nil : 0
    }

    func toggle() {
        if player.currentItem == nil {
            if current != nil { startCurrent() } else if let first = tracks.first { play(first, in: tracks) }
            return
        }
        if isPlaying {
            // пауза саме тоді, коли розумна гучність піднімає кульмінацію, — робот дуже злий
            if boost > 0.05 { onEvent?(.pausedAtClimax) }
            player.pause()
        } else { player.play(); onStartedPlaying?() }
    }

    /// auto — трек дограв сам (тоді «повтор одного» грає його знову).
    func next(auto: Bool = false) {
        if auto && stopAfterCurrent {   // таймер сну «після цього треку»
            stopAfterCurrent = false
            player.pause(); seek(0)
            onQueueEndedForSleep?()
            return
        }
        if !auto, duration > 0, position < 25 { onEvent?(.quickSkip) }   // пропустив на самому початку
        guard let n = nextIndex(auto: auto) else {
            // черга скінчилась без повтору — зупиняємось на початку останнього треку
            player.pause(); seek(0)
            return
        }
        if n == 0, shuffle, repeatMode == .all, !auto || index != 0 {
            // нове коло — новий випадковий порядок
            queue = queue.shuffled()
        }
        if n == index { seek(0); player.play(); return }
        index = n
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

    private var lastStarted: LibraryTrack?
    /// Наступний старт — кросфейдом (попередній трек грає, поки готується новий).
    private var pendingCrossfade = false

    private func startCurrent() {
        // скільки дослухали попередній — для «що тобі подобається»
        if let prev = lastStarted, duration > 0 {
            PlayHistory.shared.record(prev, fraction: position / duration)
        }
        // «лише завантажене» — перескакуємо до найближчого треку, що є на диску
        if offlineOnly, let i = index, !isLocal(queue[i]) {
            let order = Array(queue.indices[i...]) + Array(queue.indices[..<i])
            guard let j = order.first(where: { isLocal(queue[$0]) }) else {
                player.pause(); buffering = false
                return
            }
            index = j
        }
        guard let t = current else { return }
        lastStarted = t
        let fade = pendingCrossfade
        pendingCrossfade = false
        if !fade { player.pause() }   // при кросфейді старий трек грає, доки готується новий
        position = 0
        duration = t.duration
        buffering = true
        climax = nil
        onTrackChange?(t)
        Task { [weak self] in
            guard let self else { return }
            do {
                // на диску — грає миттєво; інакше — потік, а файл качаємо паралельно
                // свій файл на Mac → завантажене Budby → потік
                let local = t.file ?? (store.isDownloaded(t.id) ? store.file(for: t.id) : nil)
                let url: URL
                if let local { url = local } else { url = try await stream(t.id) }
                guard current?.id == t.id else { return }   // поки чекали — перемкнули
                if local == nil {
                    Task {
                        if let f = await self.store.fetch(t.id, urgent: true) { await self.trackReady(t.id, f) }
                    }
                }
                let item = AVPlayerItem(url: url)
                if let o = endObserver { NotificationCenter.default.removeObserver(o) }
                endObserver = NotificationCenter.default.addObserver(
                    forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
                ) { [weak self] _ in MainActor.assumeIsolated { self?.next(auto: true) } }
                if fade { crossfade(to: item) } else {
                    player.replaceCurrentItem(with: item)
                    player.play()
                }
                onStartedPlaying?()
                if let local { await trackReady(t.id, local) }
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

    /// Наступний трек качаємо заздалегідь — стартує миттєво і вже проаналізований.
    private func prefetchNext() {
        guard let n = nextIndex(auto: true), n != index, queue.indices.contains(n) else { return }
        let next = queue[n]
        if let f = next.file { Task { _ = await ClimaxAnalyzer.analyze(f) }; return }   // свій файл — лише аналіз
        Task { await store.protect(Set([next.id] + (current.map { [$0.id] } ?? []))) }
        guard !offlineOnly else { return }
        Task {
            if let f = await store.fetch(next.id, urgent: true) {
                _ = await ClimaxAnalyzer.analyze(f)
                refreshDownloaded()
            }
        }
    }

    /// Трек на диску: аналізуємо кульмінації (для поточного — одразу застосовуємо).
    private func trackReady(_ id: String, _ file: URL) async {
        refreshDownloaded()
        let map = await ClimaxAnalyzer.analyze(file)
        if current?.id == id { climax = map }
    }

    private func refreshDownloaded() {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: store.dir.path)) ?? []
        downloaded = Set(files.filter { $0.hasSuffix(".m4a") }.map { String($0.dropLast(4)) })
    }

    /// Стежимо за позицією й станом саме цього плеєра (після кросфейду — за новим).
    private func observe(_ p: AVPlayer) {
        if let o = timeObserver { (o as? (AVPlayer, Any)).map { $0.0.removeTimeObserver($0.1) } }
        let token = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, self.player === p else { return }
                self.position = t.seconds.isFinite ? t.seconds : 0
                if let d = p.currentItem?.duration.seconds, d.isFinite, d > 0 { self.duration = d }
            }
        }
        timeObserver = (p, token)
        statusObs = p.publisher(for: \.timeControlStatus).receive(on: RunLoop.main).sink { [weak self] s in
            self?.isPlaying = s == .playing
            self?.buffering = s == .waitingToPlayAtSpecifiedRate
        }
    }

    /// Кросфейд: новий трек стартує в новому плеєрі з нуля гучності, старий плавно стихає (~4 с).
    private func crossfade(to item: AVPlayerItem) {
        let old = player
        fading?.player.pause()
        fading = (old, old.volume)
        fadeStart = Date()
        let fresh = AVPlayer(playerItem: item)
        fresh.volume = 0
        player = fresh
        observe(fresh)
        fresh.play()
    }

    // MARK: - Гучність

    private func applyVolume() {
        var gainDb = 0.0
        if smartVolume, let c = climax { gainDb = c.boostDb(at: position(now: true)) }
        // запас: базова гучність трохи нижча, щоб на піку кульмінації не перевищити повну
        let headroom = smartVolume ? -ClimaxAnalyzer.maxBoostDb : 0
        var target = Float(volume * pow(10, (headroom + gainDb) / 20))
        // кросфейд за «рівною потужністю» (sin/cos): гучність не провалюється посередині
        if let start = fadeStart, let f = fading {
            let k = min(1, Date().timeIntervalSince(start) / Self.fadeDuration)
            target *= Float(sin(k * .pi / 2))
            f.player.volume = f.from * Float(cos(k * .pi / 2))
            if k >= 1 { f.player.pause(); f.player.replaceCurrentItem(with: nil); fading = nil; fadeStart = nil }
        }
        player.volume = target * Float(1 - sleepFade)
        let b = gainDb / ClimaxAnalyzer.maxBoostDb
        if abs(b - boost) > 0.02 || (b == 0 && boost != 0) { boost = b; onBoost?(b) }
    }

    private func position(now: Bool) -> Double {
        let t = player.currentTime().seconds
        return t.isFinite ? t : position
    }

    // MARK: - Офлайн

    // MARK: - Розумне завантаження

    /// Підбирає, що тримати офлайн (у межах ліміту), і докачує це у фоні.
    /// Пріоритет: свіжі лайки → улюблене з історії (дослухане, не пропущене) → добірка «✨ Від Budby».
    func runSmartDownload() {
        guard state == .ready, !smartBusy else { return }
        guard smartDownload else {
            Task { await store.setSmart([]); refreshStorage() }
            return
        }
        smartBusy = true
        Task {
            defer { smartBusy = false }
            let manual = await store.manualTracks()
            let manualBytes = manual.reduce(Int64(0)) { $0 + (store.size(of: $1) ?? 0) }
            var budget = Int64(smartLimitGB) * 1_000_000_000 - manualBytes
            let kbps: Double = highQuality ? 256 : 128

            let liked = store.loadTracks("LM") ?? []
            let favs = PlayHistory.shared.entries.values
                .filter { $0.skips * 2 <= $0.completes + 1 }
                .sorted { ($0.completes * 2 + $0.plays) > ($1.completes * 2 + $1.plays) }
                .map { LibraryTrack(id: $0.id, title: $0.title, artist: $0.artist, duration: 0, thumbnail: nil) }
            let mix = store.loadTracks(Self.mixPlaylist.id) ?? []
            // чергуємо джерела, щоб офлайн був різноманітним, а не лише лайки
            var order: [LibraryTrack] = [], seen = manual
            let sources = [Array(liked.prefix(300)), Array(favs.prefix(150)), mix]
            for i in 0..<300 {
                for src in sources where i < src.count && seen.insert(src[i].id).inserted { order.append(src[i]) }
            }
            var chosen: [LibraryTrack] = []
            for t in order {
                let est = store.size(of: t.id) ?? Int64((t.duration > 0 ? t.duration : 220) * kbps * 125)
                guard budget - est > 0 else { break }
                budget -= est
                chosen.append(t)
            }
            await store.setSmart(chosen)
            refreshStorage()
            for t in chosen where !store.isDownloaded(t.id) {
                guard smartDownload else { break }
                if let f = await store.fetch(t.id) { _ = await ClimaxAnalyzer.analyze(f) }
            }
            refreshDownloaded()
            refreshStorage()
        }
    }

    /// Від'єднати YouTube Music: прибрати вхід і бібліотеку з пам'яті (файли офлайну лишаються).
    func disconnect() {
        player.pause()
        YTDLP.resetLogin()
        UserDefaults.standard.set(false, forKey: "connected")
        playlists = []; tracks = []; library = []; queue = []; index = nil
        state = .disconnected
    }

    func refreshStorage() {
        Task { storage = await store.stats() }
    }

    func clearCache() {
        Task { await store.clearCache(); refreshDownloaded(); refreshStorage() }
    }

    /// Прибрати плейлист з офлайну; deleteFiles — видалити файли одразу (інакше стануть кешем).
    func removeOffline(_ id: String, deleteFiles: Bool) {
        offline.remove(id)
        offlineProgress[id] = nil
        Task { await store.removeOffline(id, deleteFiles: deleteFiles); refreshDownloaded(); refreshStorage() }
    }

    func isSingle(_ t: LibraryTrack) -> Bool { singles.contains(t.id) }

    /// Окремий трек — офлайн (або прибрати).
    func toggleSingle(_ t: LibraryTrack) {
        let on = !singles.contains(t.id)
        if on { singles.insert(t.id) } else { singles.remove(t.id) }
        Task {
            await store.setSingle(t, on)
            if on, let f = await store.fetch(t.id) { _ = await ClimaxAnalyzer.analyze(f) }
            refreshDownloaded(); refreshStorage()
        }
    }

    var singleTracks: [LibraryTrack] { store.offlineSingles }

    func toggleOffline(_ p: LibraryPlaylist) {
        let on = !offline.contains(p.id)
        guard on else { removeOffline(p.id, deleteFiles: false); return }
        offline.insert(p.id)
        onEvent?(.offline)
        Task { await store.setOffline(p.id, on); refreshStorage() }
        if on {
            if selectedPlaylist?.id == p.id { downloadAll(p, tracks) }
            else if let cached = store.loadTracks(p.id) { downloadAll(p, cached) }
        }
    }

    private func downloadAll(_ p: LibraryPlaylist, _ list: [LibraryTrack]) {
        let missing = list.filter { !store.isDownloaded($0.id) }
        guard !missing.isEmpty else { offlineProgress[p.id] = nil; return }
        var done = list.count - missing.count
        offlineProgress[p.id] = (done, list.count)
        for t in missing {
            Task {
                let f = await store.fetch(t.id)
                guard offline.contains(p.id) else { return }
                done += 1
                offlineProgress[p.id] = done >= list.count ? nil : (done, list.count)
                if done % 5 == 0 || done >= list.count { refreshStorage() }
                if let f { _ = await ClimaxAnalyzer.analyze(f) }
                refreshDownloaded()
            }
        }
    }

    func pauseForExternal() { if isPlaying { player.pause() } }
}
