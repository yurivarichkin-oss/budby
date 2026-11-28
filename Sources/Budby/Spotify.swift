import AppKit
import CryptoKit
import Foundation
import Security

/// Вхід у Spotify (OAuth PKCE — без секретів у застосунку) і запити до Spotify Web API.
/// Пароль користувач вводить лише на сторінці Spotify; ключі доступу — у Связці ключів macOS.
@MainActor
final class SpotifyAuth {
    static let shared = SpotifyAuth()
    static let redirect = "budby://spotify-callback"
    private static let scopes = "playlist-read-private playlist-read-collaborative user-library-read user-read-private"

    /// Client ID застосунку на developer.spotify.com (не секрет).
    var clientID: String? {
        get { UserDefaults.standard.string(forKey: "spotifyClientID") ?? (Bundle.main.object(forInfoDictionaryKey: "SpotifyClientID") as? String) }
        set { UserDefaults.standard.set(newValue, forKey: "spotifyClientID") }
    }

    private var verifier: String?
    private var state: String?
    private var pending: CheckedContinuation<Void, Error>?

    private(set) var accessToken: String?
    private var expiresAt = Date.distantPast
    var isLoggedIn: Bool { Keychain.get("refresh") != nil }

    enum Failure: LocalizedError {
        case noClientID, cancelled, http(Int, String)
        var errorDescription: String? {
            switch self {
            case .noClientID: L("Спершу додай Client ID застосунку Spotify.")
            case .cancelled: L("Вхід скасовано.")
            case let .http(code, msg): L("Spotify відповів помилкою %@: %@", "\(code)", "\(msg)")
            }
        }
    }

    /// Відкриває сторінку входу Spotify у браузері й чекає повернення в Budby.
    func login() async throws {
        guard let clientID, !clientID.isEmpty else { throw Failure.noClientID }
        let v = Self.random(64)
        verifier = v
        let st = Self.random(16)
        state = st
        let challenge = Data(SHA256.hash(data: Data(v.utf8))).base64URL
        var c = URLComponents(string: "https://accounts.spotify.com/authorize")!
        c.queryItems = [
            .init(name: "client_id", value: clientID), .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: Self.redirect), .init(name: "scope", value: Self.scopes),
            .init(name: "code_challenge_method", value: "S256"), .init(name: "code_challenge", value: challenge),
            .init(name: "state", value: st),
        ]
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            pending?.resume(throwing: Failure.cancelled)
            pending = cont
            NSWorkspace.shared.open(c.url!)
        }
    }

    /// Spotify повернув нас на budby://spotify-callback?code=…
    func handle(_ url: URL) {
        guard url.scheme == "budby", url.host == "spotify-callback" else { return }
        let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let code = q.first { $0.name == "code" }?.value
        guard let code, q.first(where: { $0.name == "state" })?.value == state, let verifier else {
            pending?.resume(throwing: Failure.cancelled); pending = nil
            return
        }
        Task {
            do {
                try await token(["grant_type": "authorization_code", "code": code,
                                 "redirect_uri": Self.redirect, "code_verifier": verifier])
                pending?.resume()
            } catch { pending?.resume(throwing: error) }
            pending = nil
            NSApp.activate()   // повертаємось із браузера
        }
    }

    func logout() {
        Keychain.delete("refresh")
        accessToken = nil
        expiresAt = .distantPast
    }

    private func token(_ params: [String: String]) async throws {
        var req = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var all = params
        all["client_id"] = clientID ?? ""
        req.httpBody = all.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")" }
            .joined(separator: "&").data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard (resp as? HTTPURLResponse)?.statusCode == 200, let access = json["access_token"] as? String else {
            throw Failure.http((resp as? HTTPURLResponse)?.statusCode ?? 0, json["error_description"] as? String ?? L("вхід не вдався"))
        }
        accessToken = access
        expiresAt = Date().addingTimeInterval((json["expires_in"] as? Double ?? 3600) - 60)
        if let r = json["refresh_token"] as? String { Keychain.set("refresh", r) }
    }

    /// Дійсний ключ доступу (за потреби оновлюємо).
    func validToken() async throws -> String {
        if let accessToken, Date() < expiresAt { return accessToken }
        guard let refresh = Keychain.get("refresh") else { throw Failure.cancelled }
        try await token(["grant_type": "refresh_token", "refresh_token": refresh])
        return accessToken ?? ""
    }

    /// GET до Web API: шлях на кшталт «/me/playlists?limit=50» або повний URL наступної сторінки.
    func get(_ path: String) async throws -> [String: Any] {
        let url = path.hasPrefix("http") ? URL(string: path)! : URL(string: "https://api.spotify.com/v1" + path)!
        var req = URLRequest(url: url)
        req.setValue("Bearer \(try await validToken())", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard code == 200 else {
            throw Failure.http(code, ((json["error"] as? [String: Any])?["message"] as? String) ?? "")
        }
        return json
    }

    private static func random(_ n: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var g = SystemRandomNumberGenerator()
        return String((0..<n).map { _ in chars.randomElement(using: &g)! })
    }
}

private extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// Мінімальна робота зі Связкою ключів.
enum Keychain {
    private static let service = "app.budby.player.spotify"

    static func set(_ key: String, _ value: String) {
        delete(key)
        SecItemAdd([kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: key,
                    kSecValueData: Data(value.utf8)] as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        var out: AnyObject?
        let st = SecItemCopyMatching([kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: key,
                                      kSecReturnData: true] as CFDictionary, &out)
        guard st == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func delete(_ key: String) {
        SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: key] as CFDictionary)
    }
}

/// Бібліотека й пошук Spotify; відтворення — у застосунку Spotify (Budby ним керує).
@MainActor
final class SpotifyLibrary: ObservableObject {
    /// remote — «пульт» без входу (Web API Spotify відкритий лише розробникам із Premium).
    enum State: Equatable { case remote, needsClientID, disconnected, connecting, ready, failed(String) }

    @Published private(set) var state: State = .disconnected
    @Published private(set) var playlists: [LibraryPlaylist] = []
    @Published private(set) var selected: LibraryPlaylist?
    @Published private(set) var tracks: [LibraryTrack] = []
    @Published private(set) var loading = false
    @Published private(set) var online: [LibraryTrack] = []
    @Published private(set) var onlineQuery = ""
    @Published private(set) var searchingOnline = false
    private var library: [String: [LibraryTrack]] = [:]
    private let auth = SpotifyAuth.shared
    static let likedID = "liked"

    init() {
        state = .remote
        if auth.isLoggedIn { Task { await load() } }
    }

    var isConnected: Bool { state == .ready }

    /// «Підключити повністю» (Premium): налаштування Client ID або одразу вхід.
    func startFullSetup() {
        state = (auth.clientID ?? "").isEmpty ? .needsClientID : .disconnected
    }

    func backToRemote() { state = .remote }

    nonisolated static var isInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.spotify.client") != nil
    }

    nonisolated static var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").isEmpty
    }

    /// Пошук без Web API: відкриває пошук із запитом у самому застосунку Spotify.
    func openSearch(_ q: String) {
        let q = q.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, let enc = q.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let url = URL(string: "spotify:search:\(enc)") else { return }
        NSWorkspace.shared.open(url)
    }

    func openApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.spotify.client") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    func setClientID(_ id: String) {
        auth.clientID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        state = .disconnected
    }

    func connect() {
        state = .connecting
        Task {
            do {
                try await auth.login()
                await load()
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    func disconnect() {
        auth.logout()
        playlists = []; tracks = []; library = [:]
        state = .remote
    }

    private func load() async {
        state = .connecting
        do {
            var list = [LibraryPlaylist(id: Self.likedID, title: "❤ Улюблені треки")]
            var next: String? = "/me/playlists?limit=50"
            while let n = next {
                let j = try await auth.get(n)
                for p in j["items"] as? [[String: Any]] ?? [] {
                    if let id = p["id"] as? String, let name = p["name"] as? String { list.append(.init(id: id, title: name)) }
                }
                next = j["next"] as? String
            }
            playlists = list
            state = .ready
            let last = UserDefaults.standard.string(forKey: "spotifyPlaylist")
            select(list.first { $0.id == last } ?? list[0])
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func select(_ p: LibraryPlaylist) {
        selected = p
        UserDefaults.standard.set(p.id, forKey: "spotifyPlaylist")
        if let cached = library[p.id] { tracks = cached }
        loading = true
        Task {
            defer { loading = false }
            var out: [LibraryTrack] = []
            var next: String? = p.id == Self.likedID ? "/me/tracks?limit=50" : "/playlists/\(p.id)/tracks?limit=100"
            while let n = next, out.count < 2000 {
                guard let j = try? await auth.get(n) else { break }
                out += (j["items"] as? [[String: Any]] ?? []).compactMap { Self.track($0["track"] as? [String: Any]) }
                next = j["next"] as? String
            }
            library[p.id] = out
            if selected?.id == p.id { tracks = out }
        }
    }

    func search(_ q: String) -> [LibraryTrack] {
        let q = q.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        var seen = Set<String>()
        return Array((tracks + library.values.flatMap { $0 }).filter {
            ($0.title.localizedStandardContains(q) || ($0.artist?.localizedStandardContains(q) ?? false)) && seen.insert($0.id).inserted
        }.prefix(40))
    }

    func searchOnline(_ q: String) {
        let q = q.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, q != onlineQuery || online.isEmpty else { return }
        onlineQuery = q
        searchingOnline = true
        Task {
            defer { if onlineQuery == q { searchingOnline = false } }
            let enc = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? q
            guard let j = try? await auth.get("/search?type=track&limit=20&q=\(enc)"), onlineQuery == q else { return }
            online = ((j["tracks"] as? [String: Any])?["items"] as? [[String: Any]] ?? []).compactMap(Self.track)
        }
    }

    func clearOnline() { online = []; onlineQuery = ""; searchingOnline = false }

    /// Вмикає трек у застосунку Spotify (у контексті плейлиста, щоб далі грав плейлист).
    func play(_ t: LibraryTrack, fromLibrary: Bool) {
        var script = "tell application \"Spotify\" to play track \"spotify:track:\(t.id)\""
        if fromLibrary, let p = selected, p.id != Self.likedID, tracks.contains(t) {
            script += " in context \"spotify:playlist:\(p.id)\""
        }
        Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", script]
            try? p.run()
        }
    }

    private static func track(_ t: [String: Any]?) -> LibraryTrack? {
        guard let t, let id = t["id"] as? String, let name = t["name"] as? String else { return nil }
        let artists = (t["artists"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }.joined(separator: ", ")
        let images = (t["album"] as? [String: Any])?["images"] as? [[String: Any]] ?? []
        let img = (images.last { ($0["width"] as? Int ?? 0) >= 64 } ?? images.first)?["url"] as? String
        return LibraryTrack(id: id, title: name, artist: artists.isEmpty ? nil : artists,
                            duration: (t["duration_ms"] as? Double ?? 0) / 1000, thumbnail: img.flatMap(URL.init(string:)))
    }
}
