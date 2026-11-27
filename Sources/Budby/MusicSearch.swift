import Foundation

/// Пошук пісень у всьому каталозі YouTube Music — через той самий API, яким користується music.youtube.com.
enum MusicSearch {
    private static let endpoint = URL(string: "https://music.youtube.com/youtubei/v1/search?prettyPrint=false")!
    /// Фільтр «лише пісні».
    private static let songsFilter = "EgWKAQIIAWoKEAkQBRAKEAMQBA=="

    static func songs(_ query: String) async throws -> [LibraryTrack] {
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
                     forHTTPHeaderField: "User-Agent")
        let body: [String: Any] = [
            "context": ["client": ["clientName": "WEB_REMIX", "clientVersion": "1.20251110.01.00", "hl": "uk"]],
            "query": query,
            "params": songsFilter,
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: req)
        let json = try JSONSerialization.jsonObject(with: data)
        return items(in: json).compactMap(parse)
    }

    /// Усі рядки результатів (musicResponsiveListItemRenderer), де б вони не лежали у відповіді.
    private static func items(in o: Any) -> [[String: Any]] {
        if let d = o as? [String: Any] {
            if let r = d["musicResponsiveListItemRenderer"] as? [String: Any] { return [r] }
            return d.values.flatMap(items)
        }
        if let a = o as? [Any] { return a.flatMap(items) }
        return []
    }

    private static func parse(_ r: [String: Any]) -> LibraryTrack? {
        guard let id = (r["playlistItemData"] as? [String: Any])?["videoId"] as? String else { return nil }
        let cols = (r["flexColumns"] as? [[String: Any]] ?? []).map { c -> String in
            let runs = ((c["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"] as? [String: Any])?["runs"]
                as? [[String: Any]] ?? []
            return runs.compactMap { $0["text"] as? String }.joined()
        }
        guard let title = cols.first, !title.isEmpty else { return nil }
        // «Виконавець • Альбом • 3:51»
        let meta = cols.count > 1 ? cols[1].components(separatedBy: " • ") : []
        let duration = meta.last.map(seconds) ?? 0
        let thumbs = ((((r["thumbnail"] as? [String: Any])?["musicThumbnailRenderer"] as? [String: Any])?["thumbnail"]
            as? [String: Any])?["thumbnails"] as? [[String: Any]]) ?? []
        let thumb = (thumbs.last?["url"] as? String).flatMap(URL.init(string:))
        return LibraryTrack(id: id, title: title, artist: meta.first, duration: duration, thumbnail: thumb)
    }

    private static func seconds(_ s: String) -> Double {
        let parts = s.split(separator: ":").compactMap { Double($0) }
        guard parts.count >= 2 else { return 0 }
        return parts.reduce(0) { $0 * 60 + $1 }
    }
}
