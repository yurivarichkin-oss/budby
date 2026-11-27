import SwiftUI

/// Перемикач вкладок плеєра: музика з Budby / музика з браузера (чи Spotify/Музики).
struct PlayerTabs: View {
    @ObservedObject var face: FaceModel
    /// true — розтягнутися на весь ряд (коли вкладки стоять поруч із ⚙️ на місці міні-плеєра).
    var fill = false

    var body: some View {
        // одна вкладка — перемикач не потрібен
        if face.availableTabs.count > 1 {
            PillPicker(face.availableTabs, selection: $face.playerTab, height: 28) { t in
                switch t {
                case .app: face.youtubeConnected ? Label("YouTube", systemImage: "play.circle")
                                                 : Label("Бібліотека", systemImage: "music.note.house")
                case .spotify: Label("Spotify", systemImage: "dot.radiowaves.right")
                case .browser: Label(browserTitle, systemImage: browserTitle == "Spotify" ? "dot.radiowaves.right" : "globe")
                }
            }
            .frame(maxWidth: fill ? .infinity : (face.availableTabs.count == 2 ? 220 : 296))
        }
    }

    /// Вкладка «Браузер» показує й Музику, і Spotify-пульт (якщо Spotify не під'єднаний окремо).
    private var browserTitle: String {
        switch face.nowPlaying?.appPlayer {
        case "Music": "Музика"
        case "Spotify" where !face.availableTabs.contains(.spotify): "Spotify"
        default: "Браузер"
        }
    }
}

/// Плеєр для музики, що грає в браузері (YouTube Music / YouTube), Spotify чи Музиці.
struct ExternalPlayerView: View {
    @ObservedObject var face: FaceModel
    @EnvironmentObject var player: AppPlayer
    @State private var seekValue: Double = 0
    @State private var seeking = false

    var body: some View {
        if let np = face.nowPlaying {
            VStack(spacing: 12) {
                header(np)
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "music.note.house").font(.system(size: 26)).foregroundStyle(.tertiary)
                Text("Нічого не грає").font(.system(size: 15, weight: .semibold, design: .rounded))
                Text(face.nowPlayingHint ?? "Увімкни музику в браузері, Spotify чи Музиці — послухаємо разом")
                    .font(.system(size: 11))
                    .foregroundStyle(face.nowPlayingHint == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
        }
    }

    private func header(_ np: NowPlayingTrack) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: np.artwork) { img in
                img.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                ZStack {
                    Color.white.opacity(0.08)
                    Image(systemName: "music.note").foregroundStyle(.tertiary)
                }
            }
            .frame(width: 54, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 6, y: 3)

            VStack(alignment: .leading, spacing: 2) {
                Text(np.title)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                Text([np.artist, np.genre].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(np.source)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
            if let id = np.videoID {
                let on = player.liked.contains(id)
                ZStack {
                    Circle().fill(Color.white.opacity(0.001))
                    Image(systemName: on ? "heart.fill" : "heart")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(on ? Color(red: 1, green: 0.4, blue: 0.55) : .secondary)
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.bounce, value: on)
                }
                .frame(width: 30, height: 30)
                .contentShape(Circle())
                .onTapGesture { player.toggleLike(np) }
                .help(on ? "Прибрати з вподобаних" : "Вподобати в YouTube Music")
            }
        }
    }

    @ViewBuilder private func progress(_ np: NowPlayingTrack) -> some View {
        if np.duration > 0 {
            TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                let pos = seeking ? seekValue : np.livePosition(at: ctx.date)
                VStack(spacing: 2) {
                    Slider(value: Binding(get: { pos }, set: { seekValue = $0 }), in: 0...np.duration) { editing in
                        if editing { seekValue = pos; seeking = true } else {
                            face.control(.seek(seekValue))
                            seeking = false
                        }
                    }
                    .controlSize(.mini)
                    .disabled(!np.canControl)
                    HStack {
                        Text(Self.time(pos))
                        Spacer()
                        Text("-" + Self.time(np.duration - pos))
                    }
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.tertiary)
                }
            }
        }
    }

    private func controls(_ np: NowPlayingTrack) -> some View {
        HStack(spacing: 26) {
            button("backward.fill", size: 18) { face.control(.previous) }
            button(np.isPlaying ? "pause.fill" : "play.fill", size: 24, big: true) { face.control(.toggle) }
            button("forward.fill", size: 18) { face.control(.next) }
        }
        .disabled(!np.canControl)
        .opacity(np.canControl ? 1 : 0.4)
    }

    private func button(_ symbol: String, size: CGFloat, big: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: big ? 54 : 38, height: big ? 54 : 38)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(big ? .regular.interactive() : .identity, in: .circle)
    }

    static func time(_ s: Double) -> String {
        let t = max(0, Int(s.rounded()))
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}

/// Вкладка «Budby»: власний плеєр із бібліотекою YouTube Music.
struct AppPlayerView: View {
    @ObservedObject var player: AppPlayer
    @EnvironmentObject var local: LocalLibrary
    @State private var seekValue: Double = 0
    @State private var seeking = false
    @State private var query = ""

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }
    /// Без пошуку — плейлист; з пошуком — збіги в усій бібліотеці.
    private var shown: [LibraryTrack] { searching ? player.searchLibrary(query) : player.tracks }

    var body: some View {
        switch player.state {
        case .disconnected:
            LocalLibraryView(local: local, player: player)
        case .connecting:
            message("arrow.triangle.2.circlepath", "Під'єднуюсь…", "Беру твою бібліотеку з YouTube Music") {
                ProgressView().controlSize(.small)
            }
        case .failed(let msg):
            message("exclamationmark.triangle", "Щось пішло не так", msg) {
                Button("Спробувати знову") { player.connect() }.buttonStyle(.glass)
            }
        case .ready:
            VStack(spacing: 10) {
                if let t = player.current { nowPlaying(t) }
                library
            }
        }
    }

    private func message<A: View>(_ icon: String, _ title: String, _ text: String,
                                  @ViewBuilder action: () -> A) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 24)).foregroundStyle(.tertiary)
            Text(title).font(.system(size: 15, weight: .semibold, design: .rounded))
            Text(text).font(.system(size: 11)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            action().padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
    }

    // MARK: - Що грає

    private func nowPlaying(_ t: LibraryTrack) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                AsyncImage(url: t.thumbnail) { $0.resizable().aspectRatio(contentMode: .fill) } placeholder: {
                    Color.white.opacity(0.08)
                }
                .frame(width: 50, height: 50)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).font(.system(size: 14, weight: .semibold, design: .rounded)).lineLimit(1)
                    Text(t.artist ?? "").font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if player.buffering { ProgressView().controlSize(.small) }
                heart(t, size: 15)
            }
        }
    }

    /// Кульмінації на прогрес-барі — світні відрізки.
    @ViewBuilder private var climaxMarks: some View {
        if player.smartVolume, let c = player.climax, c.duration > 0 {
            GeometryReader { geo in
                ForEach(Array(c.segments.enumerated()), id: \.offset) { _, seg in
                    let x0 = seg.start / c.duration * geo.size.width, x1 = seg.end / c.duration * geo.size.width
                    Capsule()
                        .fill(Color(red: 0.45, green: 0.95, blue: 0.9).opacity(0.75))
                        .shadow(color: Color(red: 0.45, green: 0.95, blue: 0.9), radius: 2)
                        .frame(width: max(2, x1 - x0), height: 2)
                        .offset(x: x0, y: geo.size.height - 2)
                }
            }
            .frame(height: 4)
            .offset(y: 3)
            .allowsHitTesting(false)
        }
    }

    private func small(_ symbol: String, on: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(on ? Color(red: 0.45, green: 0.95, blue: 0.9) : .secondary)
                .frame(width: 26, height: 26)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func round(_ symbol: String, _ size: CGFloat, big: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: big ? 50 : 36, height: big ? 50 : 36)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(big ? .regular.interactive() : .identity, in: .circle)
    }

    // MARK: - Бібліотека

    private var library: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Menu {
                    ForEach(player.playlists) { p in Button(p.title) { player.select(p) } }
                } label: {
                    Label(player.selectedPlaylist?.title ?? "Плейлист", systemImage: "music.note.list")
                        .font(.system(size: 12, weight: .semibold))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Spacer()
                if player.offlineMode {
                    Label("офлайн", systemImage: "wifi.slash").font(.system(size: 10)).foregroundStyle(.orange)
                }
                if player.loadingTracks { ProgressView().controlSize(.mini) }
                else {
                    Text("\(player.tracks.count) треків")
                        .font(.system(size: 10).monospacedDigit()).foregroundStyle(.tertiary)
                }
                Button { player.refresh() } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .rotationEffect(.degrees(player.refreshing ? 360 : 0))
                        .animation(player.refreshing ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default,
                                   value: player.refreshing)
                        .foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Оновити плейлист")
                if let p = player.selectedPlaylist { offlineButton(p) }
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
                TextField("Пошук у бібліотеці та YouTube Music", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .onSubmit { player.searchOnline(query) }   // Enter — шукати всюди
                    .onChange(of: query) { old, new in if old.isEmpty && !new.isEmpty { player.noteSearch() } }
                    .task(id: query) {
                        // бібліотека майже нічого не знайшла — через мить шукаємо в YouTube Music
                        guard searching else { player.clearOnline(); return }
                        try? await Task.sleep(for: .milliseconds(600))
                        if !Task.isCancelled, shown.count < 3 { player.searchOnline(query) }
                    }
                if !query.isEmpty {
                    Button { query = ""; player.clearOnline() } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(.tertiary)
                            .frame(width: 24, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .glassEffect(.regular, in: .capsule)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if searching {
                            searchResults
                        } else {
                            ForEach(shown) { t in
                                row(t, in: player.tracks, showHeart: player.selectedPlaylist?.id == AppPlayer.mixPlaylist.id).id(t.id)
                            }
                        }
                    }
                }
                .frame(height: player.current == nil ? 230 : 150)
                .onChange(of: player.current?.id) { _, id in
                    if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } }
                }
            }
        }
    }

    private func offlineButton(_ p: LibraryPlaylist) -> some View {
        let on = player.offline.contains(p.id)
        let prog = player.offlineProgress[p.id]
        return Button { player.toggleOffline(p) } label: {
            HStack(spacing: 3) {
                if let prog {
                    ProgressView(value: Double(prog.done), total: Double(max(prog.total, 1)))
                        .progressViewStyle(.circular).controlSize(.mini)
                    Text("\(prog.done)/\(prog.total)").font(.system(size: 10).monospacedDigit())
                } else {
                    Image(systemName: on ? "arrow.down.circle.fill" : "arrow.down.circle")
                }
            }
            .font(.system(size: 13))
            .foregroundStyle(on ? Color(red: 0.45, green: 0.95, blue: 0.9) : .secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(on ? "Плейлист збережено офлайн (натисни, щоб прибрати)" : "Зберегти плейлист офлайн")
    }

    /// Результати пошуку: спершу бібліотека, далі YouTube Music.
    @ViewBuilder private var searchResults: some View {
        let local = shown
        if !local.isEmpty {
            section("У бібліотеці", local.count)
            ForEach(local) { t in row(t, in: local).id("l-" + t.id) }
        }
        let onlineFresh = player.onlineQuery == query.trimmingCharacters(in: .whitespaces)
        if player.searchingOnline {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Шукаю в YouTube Music…").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .padding(.vertical, 10)
        } else if onlineFresh && !player.online.isEmpty {
            section("YouTube Music", player.online.count)
            ForEach(player.online) { t in row(t, in: player.online, showHeart: true).id("o-" + t.id) }
        } else if onlineFresh {
            Text(local.isEmpty ? "Нічого не знайдено" : "У YouTube Music нічого більше")
                .font(.system(size: 11)).foregroundStyle(.tertiary).padding(.vertical, 10)
        } else {
            Button { player.searchOnline(query) } label: {
                Label("Шукати в YouTube Music", systemImage: "magnifyingglass")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 12).padding(.vertical, 6)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)
            .padding(.vertical, 8)
        }
    }

    private func section(_ title: String, _ count: Int) -> some View {
        HStack {
            Text(title).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            Spacer()
            Text("\(count)").font(.system(size: 10).monospacedDigit()).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 6).padding(.top, 6).padding(.bottom, 2)
    }

    private func heart(_ t: LibraryTrack, size: CGFloat) -> some View {
        let on = player.isLiked(t)
        return Button { player.toggleLike(t) } label: {
            Image(systemName: on ? "heart.fill" : "heart")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(on ? Color(red: 1, green: 0.4, blue: 0.55) : .secondary)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: on)
                .frame(width: size + 10, height: size + 10)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(on ? "Прибрати з вподобаних" : "Вподобати в YouTube Music")
    }

    private func row(_ t: LibraryTrack, in list: [LibraryTrack], showHeart: Bool = false) -> some View {
        let on = player.current?.id == t.id
        return Button { player.play(t, in: list) } label: {
            HStack(spacing: 8) {
                AsyncImage(url: t.thumbnail) { $0.resizable().aspectRatio(contentMode: .fill) } placeholder: {
                    Color.white.opacity(0.06)
                }
                .frame(width: 28, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                VStack(alignment: .leading, spacing: 0) {
                    Text(t.title).font(.system(size: 12, weight: on ? .semibold : .regular)).lineLimit(1)
                    if let a = t.artist { Text(a).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 4)
                if player.downloaded.contains(t.id) {
                    Image(systemName: "arrow.down.circle.fill").font(.system(size: 9)).foregroundStyle(.tertiary)
                }
                if on && player.isPlaying {
                    Image(systemName: "waveform").font(.system(size: 10)).symbolEffect(.variableColor.iterative)
                } else if t.duration > 0 {
                    Text(ExternalPlayerView.time(t.duration)).font(.system(size: 10).monospacedDigit()).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 6).padding(.vertical, 4)
            .background(on ? Color.white.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            if showHeart { heart(t, size: 11).padding(.trailing, 44) }
        }
        .opacity(player.offlineOnly && !player.downloaded.contains(t.id) ? 0.35 : 1)
        .contextMenu {
            Button(player.isLiked(t) ? "Прибрати з вподобаних" : "Вподобати") { player.toggleLike(t) }
            Button(player.isSingle(t) ? "Прибрати з офлайну" : "Зберегти офлайн") { player.toggleSingle(t) }
        }
    }
}

/// Міні-плеєр унизу панелі: видно лише тоді, коли не видно головного плеєра того, що грає.
struct MiniPlayer: View {
    @ObservedObject var face: FaceModel
    @ObservedObject var player: AppPlayer
    /// Натиснули на трек — показати його вкладку.
    var open: (FaceModel.PlayerTab) -> Void

    enum Source { case app, external, none }

    /// Що зараз «головне»: те, що грає; якщо ніщо не грає — останнє з Budby, далі зовнішнє.
    static func source(_ face: FaceModel, _ player: AppPlayer) -> Source {
        if player.isPlaying { return .app }
        if face.nowPlaying?.isPlaying == true { return .external }
        if player.current != nil { return .app }
        if face.nowPlaying != nil { return .external }
        return .none
    }

    /// Чи вже видно повний плеєр цього джерела на відкритій вкладці.
    static func mainPlayerVisible(_ face: FaceModel, _ player: AppPlayer) -> Bool {
        switch source(face, player) {
        case .app: return face.playerTab == .app && player.state == .ready
        case .external:
            let spotify = face.nowPlaying?.appPlayer == "Spotify" && face.availableTabs.contains(.spotify)
            return face.playerTab == (spotify ? .spotify : .browser)
        case .none: return false
        }
    }

    private var source: Source { Self.source(face, player) }

    var body: some View {
        HStack(spacing: 10) {
            info
                .contentShape(Rectangle())
                .onTapGesture {
                    switch source {
                    case .app, .none: open(.app)
                    case .external: open(face.nowPlaying?.appPlayer == "Spotify" && face.availableTabs.contains(.spotify) ? .spotify : .browser)
                    }
                }
            Spacer(minLength: 4)
            HStack(spacing: 2) {
                if let liked = likeState {
                    control(liked ? "heart.fill" : "heart", 13, tint: liked ? Color(red: 1, green: 0.4, blue: 0.55) : nil) { like() }
                }
                control(playing ? "pause.fill" : "play.fill", 15) { act(.toggle) }
                    .disabled(source == .none && player.state != .ready)
                    .opacity(source == .none && player.state != .ready ? 0.4 : 1)
                control("forward.fill", 12) { act(.next) }
                    .disabled(source == .none)
                    .opacity(source == .none ? 0.4 : 1)
            }
        }
    }

    /// nil — сердечка нема (Spotify без Premium, або нічого не грає).
    private var likeState: Bool? {
        switch source {
        case .app: player.current.map { player.isLiked($0) }
        case .external: face.nowPlaying?.videoID.map { player.liked.contains($0) }
        case .none: nil
        }
    }

    private func like() {
        switch source {
        case .app: if let t = player.current { player.toggleLike(t) }
        case .external: if let np = face.nowPlaying { player.toggleLike(np) }
        case .none: break
        }
    }

    private var playing: Bool {
        switch source {
        case .app: player.isPlaying
        case .external: face.nowPlaying?.isPlaying == true
        case .none: false
        }
    }

    @ViewBuilder private var info: some View {
        let (title, artist, art): (String, String?, URL?) = switch source {
        case .app: (player.current?.title ?? "", player.current?.artist, player.current?.thumbnail)
        case .external: (face.nowPlaying?.title ?? "", face.nowPlaying?.artist, face.nowPlaying?.artwork)
        case .none: ("Нічого не грає", player.state == .ready ? "▶ — увімкнути твою музику" : nil, nil)
        }
        HStack(spacing: 8) {
            AsyncImage(url: art) { $0.resizable().aspectRatio(contentMode: .fill) } placeholder: {
                ZStack {
                    Color.white.opacity(0.08)
                    Image(systemName: "music.note").font(.system(size: 11)).foregroundStyle(.tertiary)
                }
            }
            .frame(width: 34, height: 34)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                if let artist { Text(artist).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
    }

    private func act(_ c: BrowserCommand) {
        switch source {
        case .external: face.control(c)
        case .app, .none:
            if case .next = c { player.next() } else { player.toggle() }
        }
    }

    private func control(_ symbol: String, _ size: CGFloat, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.001))
            Image(systemName: symbol).font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint ?? .primary)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: 30, height: 30)
        .contentShape(Circle())
        .onTapGesture(perform: action)
    }
}


/// Гучність унизу головного екрана, прямо над вкладками: керує джерелом відкритої вкладки.
struct VolumeBar: View {
    @ObservedObject var face: FaceModel
    @ObservedObject var player: AppPlayer
    @State private var external: Double = 50
    @State private var dragging = false
    @State private var lastSent = Date.distantPast
    @State private var startValue = 0.0

    /// Різко зробив голосніше/тихіше — робот інколи коментує.
    private func noteChange(from a: Double, to b: Double, scale: Double) {
        let d = (b - a) / scale
        if d > 0.25 { face.comment(.louder) } else if d < -0.25 { face.comment(.quieter) }
    }

    private var externalTrack: NowPlayingTrack? {
        guard face.playerTab != .app, let np = face.nowPlaying, np.canControl, np.volume != nil else { return nil }
        return np
    }

    var body: some View {
        if face.playerTab == .app {
            row(Binding(get: { player.volume }, set: { player.volume = $0 }), range: 0...1, editing: { e in
                if e { startValue = player.volume } else { noteChange(from: startValue, to: player.volume, scale: 1) }
            }) {
                // ✨ розумна гучність — поруч із повзунком Budby
                ZStack {
                    Circle().fill(Color.white.opacity(0.001))
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(player.smartVolume ? Color(red: 0.45, green: 0.95, blue: 0.9) : .secondary)
                        .scaleEffect(1 + 0.25 * player.boost)
                }
                .frame(width: 26, height: 26)
                .contentShape(Circle())
                .onTapGesture { player.smartVolume.toggle() }
                .help(player.smartVolume ? "Розумна гучність увімкнена: кульмінації трохи гучніші" : "Розумна гучність вимкнена")
            }
        } else if let np = externalTrack {
            row($external, range: 0...100, editing: { e in
                dragging = e
                if e { startValue = external } else {
                    face.control(.volume(Int(external)))
                    noteChange(from: startValue, to: external, scale: 100)
                }
            }) { EmptyView() }
            .onAppear { if let v = np.volume { external = Double(v) } }
            .onChange(of: np.volume) { _, v in if let v, !dragging { external = Double(v) } }
            .onChange(of: external) { _, v in
                // під час перетягування — не частіше ніж раз на ~0,15 с
                guard dragging, Date().timeIntervalSince(lastSent) > 0.15 else { return }
                lastSent = Date()
                face.control(.volume(Int(v)))
            }
        }
    }

    private func row<Extra: View>(_ value: Binding<Double>, range: ClosedRange<Double>,
                                  editing: @escaping (Bool) -> Void = { _ in },
                                  @ViewBuilder extra: () -> Extra) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "speaker.fill").font(.system(size: 10)).foregroundStyle(.secondary)
            Slider(value: value, in: range, onEditingChanged: editing).controlSize(.mini)
            Image(systemName: "speaker.wave.3.fill").font(.system(size: 10)).foregroundStyle(.secondary)
            extra()
        }
        .padding(.horizontal, 24)
    }
}


/// Блок відтворення внизу головного екрана (над гучністю): прогрес і кнопки для джерела відкритої вкладки.
struct TransportBar: View {
    @ObservedObject var face: FaceModel
    @ObservedObject var player: AppPlayer
    @State private var seekValue: Double = 0
    @State private var seeking = false
    private let mint = Color(red: 0.45, green: 0.95, blue: 0.9)

    var body: some View {
        Group {
            if face.playerTab == .app {
                if player.current != nil { appBlock }
            } else if let np = face.nowPlaying {
                externalBlock(np)
            }
        }
        .padding(.horizontal, 24)
    }

    // MARK: Budby (YouTube Music / бібліотека)

    private var appBlock: some View {
        VStack(spacing: 6) {
            if player.duration > 0 {
                progress(position: seeking ? seekValue : player.position, duration: player.duration, canSeek: true) {
                    player.seek($0)
                }
                .overlay(alignment: .top) { climaxMarks }
            }
            HStack(spacing: 18) {
                icon("shuffle", 12, on: player.shuffle, help: player.shuffle ? "Перемішування увімкнено" : "Перемішати") {
                    player.shuffle.toggle()
                }
                icon("backward.fill", 17) { player.previous() }
                bigPlay(player.isPlaying) { player.toggle() }
                icon("forward.fill", 17) { player.next() }
                icon(player.repeatMode == .one ? "repeat.1" : "repeat", 12, on: player.repeatMode != .off,
                     help: player.repeatMode == .off ? "Без повтору" : player.repeatMode == .all ? "Повтор плейлиста" : "Повтор треку") {
                    player.cycleRepeat()
                }
            }
        }
    }

    // MARK: Браузер / Spotify / Музика

    private func externalBlock(_ np: NowPlayingTrack) -> some View {
        VStack(spacing: 6) {
            if np.duration > 0 {
                TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                    progress(position: seeking ? seekValue : np.livePosition(at: ctx.date), duration: np.duration,
                             canSeek: np.canControl) { face.control(.seek($0)) }
                }
            }
            HStack(spacing: 26) {
                icon("backward.fill", 17) { face.control(.previous) }
                bigPlay(np.isPlaying) { face.control(.toggle) }
                icon("forward.fill", 17) { face.control(.next) }
            }
            .disabled(!np.canControl)
            .opacity(np.canControl ? 1 : 0.4)
        }
    }

    // MARK: Спільне

    private func progress(position pos: Double, duration: Double, canSeek: Bool, seek: @escaping (Double) -> Void) -> some View {
        VStack(spacing: 2) {
            Slider(value: Binding(get: { pos }, set: { seekValue = $0 }), in: 0...max(duration, 1)) { editing in
                if editing { seekValue = pos; seeking = true } else { seek(seekValue); seeking = false }
            }
            .controlSize(.mini)
            .disabled(!canSeek)
            HStack {
                Text(ExternalPlayerView.time(pos))
                Spacer()
                Text("-" + ExternalPlayerView.time(duration - pos))
            }
            .font(.system(size: 10).monospacedDigit()).foregroundStyle(.tertiary)
        }
    }

    /// Кульмінації на прогрес-барі — світні відрізки.
    @ViewBuilder private var climaxMarks: some View {
        if player.smartVolume, let c = player.climax, c.duration > 0 {
            GeometryReader { geo in
                ForEach(Array(c.segments.enumerated()), id: \.offset) { _, seg in
                    let x0 = seg.start / c.duration * geo.size.width, x1 = seg.end / c.duration * geo.size.width
                    Capsule()
                        .fill(mint.opacity(0.75))
                        .shadow(color: mint, radius: 2)
                        .frame(width: max(2, x1 - x0), height: 2)
                        .offset(x: x0, y: 13)
                }
            }
            .frame(height: 16)
            .allowsHitTesting(false)
        }
    }

    private func bigPlay(_ playing: Bool, action: @escaping () -> Void) -> some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.001))
            Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 22, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: 50, height: 50)
        .glassEffect(.regular.interactive(), in: .circle)
        .contentShape(Circle())
        .onTapGesture(perform: action)
    }

    private func icon(_ s: String, _ size: CGFloat, on: Bool = false, help: String = "", action: @escaping () -> Void) -> some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.001))
            Image(systemName: s).font(.system(size: size, weight: .semibold))
                .foregroundStyle(on ? mint : .primary)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: 34, height: 34)
        .contentShape(Circle())
        .onTapGesture(perform: action)
        .help(help)
    }
}
