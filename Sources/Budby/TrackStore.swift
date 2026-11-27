import Foundation

/// Сховище треків на диску: кеш прослуханого + плейлисти, збережені офлайн.
/// ~/Library/Application Support/Budby/tracks/<id>.m4a
actor TrackStore {
    static let shared = TrackStore()

    private let fm = FileManager.default
    let dir = YTDLP.supportDir.appendingPathComponent("tracks")
    private let libraryDir = YTDLP.supportDir.appendingPathComponent("library")
    /// Ліміт кешу прослуханого, ГБ (0 — не зберігати нічого, крім поточного й наступного).
    nonisolated static var cacheLimitGB: Int {
        get { UserDefaults.standard.object(forKey: "cacheLimitGB") as? Int ?? 3 }
        set { UserDefaults.standard.set(newValue, forKey: "cacheLimitGB") }
    }
    /// Якість завантаження: висока (до 256 kbps) або економна (128 kbps).
    nonisolated static var highQuality: Bool {
        get { UserDefaults.standard.object(forKey: "highQuality") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "highQuality") }
    }
    /// Поточний і наступний трек — кеш їх не чіпає навіть із лімітом 0.
    private var protected: Set<String> = []

    // черга завантажень: поточний трек і наступний — поза чергою
    private var queue: [String] = []
    private var active: Set<String> = []
    private var waiters: [String: [CheckedContinuation<URL?, Never>]] = [:]
    private let parallel = 2

    init() {
        try? FileManager.default.createDirectory(at: YTDLP.supportDir.appendingPathComponent("tracks"),
                                                 withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: YTDLP.supportDir.appendingPathComponent("library"),
                                                 withIntermediateDirectories: true)
    }

    nonisolated func file(for id: String) -> URL {
        YTDLP.supportDir.appendingPathComponent("tracks/\(id).m4a")
    }

    nonisolated func isDownloaded(_ id: String) -> Bool {
        FileManager.default.fileExists(atPath: file(for: id).path)
    }

    /// Завантажує трек (якщо ще нема) і повертає файл. urgent — без черги.
    func fetch(_ id: String, urgent: Bool = false) async -> URL? {
        if isDownloaded(id) {
            touch(id)
            return file(for: id)
        }
        return await withCheckedContinuation { cont in
            waiters[id, default: []].append(cont)
            if active.contains(id) { return }
            queue.removeAll { $0 == id }
            if urgent { queue.insert(id, at: 0) } else { queue.append(id) }
            pump()
        }
    }

    private func pump() {
        while active.count < parallel, !queue.isEmpty {
            let id = queue.removeFirst()
            active.insert(id)
            Task { await self.download(id) }
        }
    }

    private func download(_ id: String) async {
        // тимчасова назва з крапкою спереду; розширення підставляє сам yt-dlp
        let tmp = dir.appendingPathComponent(".dl-\(id).m4a")
        try? fm.removeItem(at: tmp)
        var result: URL?
        do {
            _ = try await YTDLP.run(try await YTDLP.authArgs() + [
                "-f", Self.highQuality ? "bestaudio[ext=m4a]/140" : "140/bestaudio[ext=m4a]",
                "--no-playlist", "--no-part", "-q",
                "-o", dir.appendingPathComponent(".dl-\(id).%(ext)s").path,
                "https://music.youtube.com/watch?v=\(id)",
            ])
            if fm.fileExists(atPath: tmp.path) {
                try? fm.removeItem(at: file(for: id))
                try fm.moveItem(at: tmp, to: file(for: id))
                result = file(for: id)
            }
        } catch {
            try? fm.removeItem(at: tmp)
        }
        active.remove(id)
        for w in waiters.removeValue(forKey: id) ?? [] { w.resume(returning: result) }
        pump()
        if result != nil { evictIfNeeded() }
    }

    private func touch(_ id: String) {
        try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: file(for: id).path)
    }

    // MARK: - Офлайн-плейлисти (їхні треки не видаляються)

    private var pinnedKey: String { "offlinePlaylists" }

    nonisolated var offlinePlaylists: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: "offlinePlaylists") ?? [])
    }

    func setOffline(_ playlistID: String, _ on: Bool) {
        var s = offlinePlaylists
        if on { s.insert(playlistID) } else { s.remove(playlistID) }
        UserDefaults.standard.set(Array(s), forKey: pinnedKey)
    }

    /// Окремі треки, збережені офлайн.
    nonisolated var offlineSingles: [LibraryTrack] { loadTracks("_singles") ?? [] }
    /// Треки, які тримає офлайн «розумне завантаження».
    nonisolated var smartTracks: [LibraryTrack] { loadTracks("_smart") ?? [] }

    /// Новий набір розумного завантаження: зайве з нього стає кешем (і витісняється за лімітом).
    func setSmart(_ list: [LibraryTrack]) {
        saveTracks(list, playlist: "_smart")
        evictIfNeeded()
    }

    /// Розмір файлів (байти) — для бюджету розумного завантаження.
    nonisolated func size(of id: String) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: file(for: id).path)[.size] as? Int64) ?? nil
    }

    func setSingle(_ t: LibraryTrack, _ on: Bool) {
        var list = offlineSingles.filter { $0.id != t.id }
        if on { list.insert(t, at: 0) }
        saveTracks(list, playlist: "_singles")
        if !on { evictIfNeeded() }
    }

    /// Прибрати плейлист з офлайну: файли стають кешем (і витісняються за лімітом) або видаляються одразу.
    func removeOffline(_ playlistID: String, deleteFiles: Bool) {
        setOffline(playlistID, false)
        if deleteFiles {
            let pinned = pinnedTracks()
            for t in loadTracks(playlistID) ?? [] where !pinned.contains(t.id) && !protected.contains(t.id) { delete(t.id) }
        }
        evictIfNeeded()
    }

    func protect(_ ids: Set<String>) { protected = ids }

    /// Треки всіх офлайн-плейлистів і окремі офлайн-треки — їх не видаляємо.
    func pinnedTracks() -> Set<String> {
        var ids = Set(offlineSingles.map(\.id)).union(smartTracks.map(\.id))
        for p in offlinePlaylists {
            ids.formUnion(loadTracks(p)?.map(\.id) ?? [])
        }
        return ids
    }

    private func delete(_ id: String) {
        try? fm.removeItem(at: file(for: id))
        try? fm.removeItem(at: dir.appendingPathComponent("\(id).climax.json"))
    }

    /// Видалити весь кеш (офлайн і поточний трек лишаються).
    func clearCache() {
        let keep = pinnedTracks().union(protected)
        for f in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where f.hasSuffix(".m4a") {
            let id = String(f.dropLast(4))
            if !keep.contains(id) { delete(id) }
        }
    }

    /// Те, що ти зберіг сам (плейлисти й окремі треки) — без розумного завантаження.
    func manualTracks() -> Set<String> {
        var ids = Set(offlineSingles.map(\.id))
        for p in offlinePlaylists { ids.formUnion(loadTracks(p)?.map(\.id) ?? []) }
        return ids
    }

    struct Stats {
        var offlineBytes: Int64 = 0, cacheBytes: Int64 = 0, freeBytes: Int64 = 0
        var smartBytes: Int64 = 0, smartCount = 0, manualBytes: Int64 = 0
        var playlists: [String: (done: Int, total: Int, bytes: Int64)] = [:]
    }

    func stats() -> Stats {
        var sizes: [String: Int64] = [:]
        for f in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        where f.pathExtension == "m4a" {
            sizes[f.deletingPathExtension().lastPathComponent] = Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        var st = Stats()
        let pinned = pinnedTracks()
        let manual = manualTracks()
        for (id, b) in sizes {
            if pinned.contains(id) { st.offlineBytes += b } else { st.cacheBytes += b }
            if manual.contains(id) { st.manualBytes += b } else if pinned.contains(id) { st.smartBytes += b; st.smartCount += 1 }
        }
        for p in offlinePlaylists {
            let ids = loadTracks(p)?.map(\.id) ?? []
            st.playlists[p] = (ids.filter { sizes[$0] != nil }.count, ids.count, ids.reduce(0) { $0 + (sizes[$1] ?? 0) })
        }
        st.freeBytes = (try? YTDLP.supportDir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage).map { Int64($0) } ?? 0
        return st
    }

    /// Найстаріші треки з кешу — геть, поки кеш більший за ліміт.
    func evictIfNeeded() {
        let cacheLimit = Int64(Self.cacheLimitGB) * 1_000_000_000
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])
        else { return }
        let pinned = pinnedTracks().union(protected)
        var items = files.compactMap { url -> (URL, Int64, Date)? in
            guard url.pathExtension == "m4a", !pinned.contains(url.deletingPathExtension().lastPathComponent),
                  let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
            return (url, Int64(v.fileSize ?? 0), v.contentModificationDate ?? .distantPast)
        }
        var total = items.reduce(0) { $0 + $1.1 }
        items.sort { $0.2 < $1.2 }
        for (url, size, _) in items where total > cacheLimit {
            try? fm.removeItem(at: url)
            try? fm.removeItem(at: url.deletingPathExtension().appendingPathExtension("climax.json"))
            total -= size
        }
    }

    // MARK: - Бібліотека на диску (щоб працювала без інтернету)

    func saveTracks(_ tracks: [LibraryTrack], playlist: String) {
        let arr = tracks.map { ["id": $0.id, "title": $0.title, "artist": $0.artist ?? "", "duration": $0.duration,
                                "thumb": $0.thumbnail?.absoluteString ?? ""] as [String: Any] }
        if let d = try? JSONSerialization.data(withJSONObject: arr) {
            try? d.write(to: libraryDir.appendingPathComponent("\(playlist).json"))
        }
    }

    nonisolated func loadTracks(_ playlist: String) -> [LibraryTrack]? {
        let url = YTDLP.supportDir.appendingPathComponent("library/\(playlist).json")
        guard let d = try? Data(contentsOf: url),
              let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return nil }
        return arr.compactMap {
            guard let id = $0["id"] as? String, let title = $0["title"] as? String else { return nil }
            let a = $0["artist"] as? String ?? ""
            return LibraryTrack(id: id, title: title, artist: a.isEmpty ? nil : a,
                                duration: $0["duration"] as? Double ?? 0,
                                thumbnail: ($0["thumb"] as? String).flatMap(URL.init(string:)))
        }
    }

    func savePlaylists(_ list: [LibraryPlaylist]) {
        let arr = list.map { ["id": $0.id, "title": $0.title] }
        if let d = try? JSONSerialization.data(withJSONObject: arr) {
            try? d.write(to: libraryDir.appendingPathComponent("_playlists.json"))
        }
    }

    nonisolated func loadPlaylists() -> [LibraryPlaylist]? {
        let url = YTDLP.supportDir.appendingPathComponent("library/_playlists.json")
        guard let d = try? Data(contentsOf: url),
              let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: String]] else { return nil }
        return arr.compactMap { e in e["id"].flatMap { id in e["title"].map { LibraryPlaylist(id: id, title: $0) } } }
    }
}
