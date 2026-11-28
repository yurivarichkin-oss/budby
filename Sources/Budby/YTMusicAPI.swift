import CryptoKit
import Foundation

/// Запити до YouTube Music від імені користувача (ті самі, що робить music.youtube.com):
/// лайки, історія, «радіо» від треку. Авторизація — cookies із Chrome (як і в yt-dlp).
enum YTMusicAPI {
    private static let origin = "https://music.youtube.com"
    private static let ua = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    enum Failure: LocalizedError {
        case notSignedIn, http(Int)
        var errorDescription: String? {
            switch self {
            case .notSignedIn: L("Нема входу в YouTube Music — перепідключи його в Budby.")
            case .http(let c): L("YouTube Music відповів помилкою %@.", "\(c)")
            }
        }
    }

    // MARK: - Дії

    static func like(_ videoID: String) async throws {
        _ = try await post("like/like", ["target": ["videoId": videoID]])
    }

    static func unlike(_ videoID: String) async throws {
        _ = try await post("like/removelike", ["target": ["videoId": videoID]])
    }

    /// Історія прослуховувань у YouTube Music (найновіше — першим).
    static func history() async throws -> [LibraryTrack] {
        let j = try await post("browse", ["browseId": "FEmusic_history"])
        return MusicSearch.items(in: j).compactMap(MusicSearch.parse)
    }

    /// «Радіо» від треку — схожі треки, які підбирає сам YouTube Music.
    static func radio(_ videoID: String) async throws -> [LibraryTrack] {
        let j = try await post("next", ["videoId": videoID, "playlistId": "RDAMVM\(videoID)", "isAudioOnly": true])
        return panelItems(in: j).compactMap(parsePanel)
    }

    // MARK: - Настрої YouTube Music («Chill», «Energize»…)

    /// Офіційні добірки для настрою (назва англійською, як у YouTube Music) → id плейлистів.
    static func moodPlaylists(_ mood: String) async throws -> [String] {
        let all = try await post("browse", ["browseId": "FEmusic_moods_and_genres"], hl: "en")
        guard let button = find("musicNavigationButtonRenderer", in: all).first(where: {
            text($0["buttonText"])?.caseInsensitiveCompare(mood) == .orderedSame
        }),
            let ep = ((button["clickCommand"] as? [String: Any])?["browseEndpoint"] as? [String: Any]),
            let params = ep["params"] as? String else { return [] }
        let page = try await post("browse", ["browseId": "FEmusic_moods_and_genres_category", "params": params], hl: "en")
        return find("musicTwoRowItemRenderer", in: page).compactMap {
            (((($0["navigationEndpoint"] as? [String: Any])?["browseEndpoint"]) as? [String: Any])?["browseId"] as? String)
        }.filter { $0.hasPrefix("VL") }
    }

    /// Треки плейлиста (browseId «VL…»).
    static func playlistTracks(_ browseID: String) async throws -> [LibraryTrack] {
        let j = try await post("browse", ["browseId": browseID])
        return MusicSearch.items(in: j).compactMap(MusicSearch.parse)
    }

    private static func find(_ key: String, in o: Any) -> [[String: Any]] {
        if let d = o as? [String: Any] {
            if let r = d[key] as? [String: Any] { return [r] }
            return d.values.flatMap { find(key, in: $0) }
        }
        if let a = o as? [Any] { return a.flatMap { find(key, in: $0) } }
        return []
    }

    // MARK: - Запит

    private static func post(_ endpoint: String, _ body: [String: Any], hl: String = "uk") async throws -> Any {
        let cookies = try await cookieHeader()
        guard let sapisid = cookies.sapisid else { throw Failure.notSignedIn }
        var req = URLRequest(url: URL(string: "\(origin)/youtubei/v1/\(endpoint)?prettyPrint=false")!)
        req.httpMethod = "POST"
        let ts = Int(Date().timeIntervalSince1970)
        let hash = Insecure.SHA1.hash(data: Data("\(ts) \(sapisid) \(origin)".utf8)).map { String(format: "%02x", $0) }.joined()
        for (k, v) in [
            "Content-Type": "application/json", "Origin": origin, "X-Origin": origin, "Referer": origin + "/",
            "User-Agent": ua, "Cookie": cookies.header, "Authorization": "SAPISIDHASH \(ts)_\(hash)",
            "X-Goog-AuthUser": "0",
        ] { req.setValue(v, forHTTPHeaderField: k) }
        var b = body
        b["context"] = ["client": ["clientName": "WEB_REMIX", "clientVersion": "1.20251110.01.00", "hl": hl]]
        req.httpBody = try JSONSerialization.data(withJSONObject: b)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw Failure.http(code) }
        return try JSONSerialization.jsonObject(with: data)
    }

    /// Cookies YouTube з файлу, який yt-dlp експортує з Chrome (формат Netscape).
    private static func cookieHeader() async throws -> (header: String, sapisid: String?) {
        let args = try await YTDLP.authArgs()   // ["--cookies", path] — і оновлює файл, якщо застарів
        guard let path = args.last, let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            throw Failure.notSignedIn
        }
        var pairs: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let l = line.hasPrefix("#HttpOnly_") ? line.dropFirst(10) : line
            guard !l.hasPrefix("#") else { continue }
            let f = l.split(separator: "\t", omittingEmptySubsequences: false)
            guard f.count >= 7, f[0].hasSuffix("youtube.com") else { continue }
            pairs[String(f[5])] = String(f[6])
        }
        let header = pairs.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
        return (header, pairs["SAPISID"] ?? pairs["__Secure-3PAPISID"])
    }

    // MARK: - Розбір «радіо»

    private static func panelItems(in o: Any) -> [[String: Any]] {
        if let d = o as? [String: Any] {
            if let r = d["playlistPanelVideoRenderer"] as? [String: Any] { return [r] }
            return d.values.flatMap(panelItems)
        }
        if let a = o as? [Any] { return a.flatMap(panelItems) }
        return []
    }

    private static func text(_ o: Any?) -> String? {
        ((o as? [String: Any])?["runs"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined()
    }

    private static func parsePanel(_ r: [String: Any]) -> LibraryTrack? {
        guard let id = r["videoId"] as? String, let title = text(r["title"]) else { return nil }
        let byline = text(r["shortBylineText"]) ?? text(r["longBylineText"])
        let artist = byline?.components(separatedBy: " • ").first
        let len = text(r["lengthText"]) ?? ""
        let secs = len.split(separator: ":").compactMap { Double($0) }.reduce(0) { $0 * 60 + $1 }
        let thumbs = ((r["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]) ?? []
        return LibraryTrack(id: id, title: title, artist: artist, duration: secs,
                            thumbnail: (thumbs.last?["url"] as? String).flatMap(URL.init(string:)))
    }
}
