import Foundation

/// Сховище треків на диску: кеш прослуханого + плейлисти, збережені офлайн.
/// ~/Library/Application Support/Budby/tracks/<id>.m4a
actor TrackStore {
    static let shared = TrackStore()

    private let fm = FileManager.default
    let dir = YTDLP.supportDir.appendingPathComponent("tracks")
    private let libraryDir = YTDLP.supportDir.appendingPathComponent("library")
    /// Кеш прослуханого (без офлайн-плейлистів) — не більше 3 ГБ.
    private let cacheLimit: Int64 = 3_000_000_000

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
                "-f", "bestaudio[ext=m4a]/140", "--no-playlist", "--no-part", "-q",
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

    /// Треки всіх офлайн-плейлистів (за збереженими списками).
    private func pinnedTracks() -> Set<String> {
        var ids = Set<String>()
        for p in offlinePlaylists {
            ids.formUnion(loadTracks(p)?.map(\.id) ?? [])
        }
        return ids
    }

    /// Найстаріші треки з кешу — геть, поки кеш більший за ліміт.
    private func evictIfNeeded() {
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])
        else { return }
        let pinned = pinnedTracks()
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
