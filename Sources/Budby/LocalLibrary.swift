import AppKit
import AVFoundation
import Foundation

/// Локальна бібліотека: музика з Mac + те, що Budby уже завантажив із YouTube Music.
@MainActor
final class LocalLibrary: ObservableObject {
    @Published private(set) var files: [LibraryTrack] = []        // «Мої файли»
    @Published private(set) var downloaded: [LibraryTrack] = []   // «З YouTube Music (офлайн)»
    @Published private(set) var scanning = false
    @Published private(set) var found = 0
    @Published private(set) var folders: [URL] = []                // додані вручну

    private let indexURL = YTDLP.supportDir.appendingPathComponent("local.json")
    private let artDir = YTDLP.supportDir.appendingPathComponent("artwork")

    /// Куди людина сама кладе музику. Системні теки й теки програм — ні.
    static var standardFolders: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return ["Music", "Downloads", "Desktop", "Documents"].map { home.appendingPathComponent($0) }
    }

    var isEmpty: Bool { files.isEmpty && downloaded.isEmpty }

    init() {
        folders = (UserDefaults.standard.stringArray(forKey: "localFolders") ?? []).map(URL.init(fileURLWithPath:))
        loadIndex()
        refreshDownloaded()
    }

    // MARK: - Завантажене з YouTube Music

    /// Файли Budby на диску + їхні назви зі збережених плейлистів.
    func refreshDownloaded() {
        let dir = YTDLP.supportDir.appendingPathComponent("tracks")
        let ids = Set(((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0.hasSuffix(".m4a") && !$0.hasPrefix(".") }.map { String($0.dropLast(4)) })
        var meta: [String: LibraryTrack] = [:]
        let lib = YTDLP.supportDir.appendingPathComponent("library")
        for f in (try? FileManager.default.contentsOfDirectory(atPath: lib.path)) ?? [] where f.hasSuffix(".json") {
            for t in TrackStore.shared.loadTracks(String(f.dropLast(5))) ?? [] where ids.contains(t.id) && meta[t.id] == nil {
                meta[t.id] = t
            }
        }
        downloaded = ids.compactMap { meta[$0] }.sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
    }

    // MARK: - Сканування

    /// Автоматично: стандартні теки + додані вручну.
    func scanAutomatically() { scan(Self.standardFolders + folders) }

    func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = L("Додати")
        panel.message = L("Обери теки з музикою")
        NSApp.activate()
        panel.level = .popUpMenu
        panel.begin { [weak self] r in
            guard r == .OK, let self else { return }
            MainActor.assumeIsolated {
                let new = panel.urls.filter { !self.folders.contains($0) }
                self.folders += new
                UserDefaults.standard.set(self.folders.map(\.path), forKey: "localFolders")
                self.scan(new, merge: true)
            }
        }
    }

    func removeFolder(_ url: URL) {
        folders.removeAll { $0 == url }
        UserDefaults.standard.set(folders.map(\.path), forKey: "localFolders")
        files.removeAll { $0.file?.path.hasPrefix(url.path + "/") == true }
        saveIndex()
    }

    func scan(_ roots: [URL], merge: Bool = false) {
        guard !scanning else { return }
        scanning = true
        found = 0
        let artDir = artDir
        Task {
            let candidates = await Task.detached(priority: .utility) { Scanner.candidates(in: roots) }.value
            var out: [LibraryTrack] = merge ? files : []
            var seen = Set(out.compactMap { $0.file?.path })
            // метадані читаємо паралельно, але не більше 8 файлів одночасно
            await withTaskGroup(of: LibraryTrack?.self) { g in
                var it = candidates.makeIterator()
                for _ in 0..<8 { if let u = it.next() { g.addTask { await Scanner.track(u, artDir: artDir) } } }
                for await t in g {
                    if let t, let p = t.file?.path, seen.insert(p).inserted {
                        out.append(t)
                        self.found = out.count
                    }
                    if let u = it.next() { g.addTask { await Scanner.track(u, artDir: artDir) } }
                }
            }
            files = out.sorted { ($0.artist ?? "", $0.title) < ($1.artist ?? "", $1.title) }
            scanning = false
            saveIndex()
        }
    }

    // MARK: - Індекс на диску

    private func saveIndex() {
        let arr = files.map { ["path": $0.file?.path ?? "", "title": $0.title, "artist": $0.artist ?? "",
                               "duration": $0.duration, "art": $0.thumbnail?.path ?? ""] as [String: Any] }
        if let d = try? JSONSerialization.data(withJSONObject: arr) { try? d.write(to: indexURL) }
    }

    private func loadIndex() {
        guard let d = try? Data(contentsOf: indexURL),
              let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return }
        files = arr.compactMap { e in
            guard let path = e["path"] as? String, FileManager.default.fileExists(atPath: path),
                  let title = e["title"] as? String else { return nil }
            let a = e["artist"] as? String ?? "", art = e["art"] as? String ?? ""
            return LibraryTrack(id: "file:" + path, title: title, artist: a.isEmpty ? nil : a,
                                duration: e["duration"] as? Double ?? 0,
                                thumbnail: art.isEmpty ? nil : URL(fileURLWithPath: art),
                                file: URL(fileURLWithPath: path))
        }
    }
}

/// Пошук аудіофайлів лише там, де їх міг покласти користувач.
private enum Scanner {
    static let extensions: Set<String> = ["mp3", "m4a", "aac", "flac", "wav", "aif", "aiff", "alac"]
    /// Теки, які пропускаємо: системне, програми, проєкти, семпли/звуки, подкасти, голосові нотатки.
    static let skipNames = ["library", "application support", "caches", "sounds", "sound effects", "sfx", "samples",
                            "loops", "apple loops", "ringtones", "garageband", "logic", "podcasts", "voice memos",
                            "node_modules", "cache", "tmp", "temp", "drum kits", "presets", "impulse responses"]

    static func candidates(in roots: [URL]) -> [URL] {
        let fm = FileManager.default
        var out: [URL] = [], seen = Set<String>()
        for root in roots {
            guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .fileSizeKey],
                                        options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in e {
                let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .fileSizeKey])
                if v?.isDirectory == true {
                    let name = url.lastPathComponent.lowercased()
                    // глибоко, пакети (.app, .band, .logicx…), службові теки — пропускаємо цілком
                    if e.level > 8 || v?.isPackage == true || url.pathExtension == "app"
                        || skipNames.contains(where: { name == $0 || name.hasSuffix(" " + $0) }) {
                        e.skipDescendants()
                    }
                    continue
                }
                guard extensions.contains(url.pathExtension.lowercased()),
                      (v?.fileSize ?? 0) > 400_000,               // крихітні файли — звуки, не пісні
                      seen.insert(url.path).inserted else { continue }
                out.append(url)
                if out.count >= 20_000 { return out }
            }
        }
        return out
    }

    /// Метадані треку; nil — це не пісня (коротше 45 с або не читається).
    static func track(_ url: URL, artDir: URL) async -> LibraryTrack? {
        let asset = AVURLAsset(url: url)
        guard let d = try? await asset.load(.duration), d.seconds.isFinite, d.seconds >= 45 else { return nil }
        let meta = (try? await asset.load(.commonMetadata)) ?? []
        func str(_ id: AVMetadataIdentifier) async -> String? {
            guard let item = AVMetadataItem.metadataItems(from: meta, filteredByIdentifier: id).first else { return nil }
            return try? await item.load(.stringValue)
        }
        var title = await str(.commonIdentifierTitle)
        var artist = await str(.commonIdentifierArtist)
        if title?.isEmpty ?? true {
            // «Виконавець - Назва.mp3»
            let name = url.deletingPathExtension().lastPathComponent
            if let r = name.range(of: " - ") {
                artist = artist ?? String(name[..<r.lowerBound])
                title = String(name[r.upperBound...])
            } else { title = name }
        }
        var art: URL?
        if let item = AVMetadataItem.metadataItems(from: meta, filteredByIdentifier: .commonIdentifierArtwork).first,
           let data = try? await item.load(.dataValue) {
            try? FileManager.default.createDirectory(at: artDir, withIntermediateDirectories: true)
            let key = url.path.utf8.reduce(UInt64(5381)) { ($0 &* 33) &+ UInt64($1) }
            let f = artDir.appendingPathComponent("\(key).img")
            if (try? data.write(to: f)) != nil { art = f }
        }
        return LibraryTrack(id: "file:" + url.path, title: title ?? url.lastPathComponent, artist: artist,
                            duration: d.seconds, thumbnail: art, file: url)
    }
}
