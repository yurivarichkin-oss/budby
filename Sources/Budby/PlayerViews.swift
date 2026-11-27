import SwiftUI

/// Перемикач вкладок плеєра: музика з Budby / музика з браузера (чи Spotify/Музики).
struct PlayerTabs: View {
    @ObservedObject var face: FaceModel
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            tab("Budby", "music.note", .app)
            tab(face.nowPlaying?.appPlayer.map { $0 == "Music" ? "Музика" : $0 } ?? "Браузер", "globe", .browser)
        }
        .padding(3)
        .frame(width: 250)
        .glassEffect(.regular, in: .capsule)
    }

    private func tab(_ title: String, _ icon: String, _ t: FaceModel.PlayerTab) -> some View {
        let on = face.playerTab == t
        return Button {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { face.playerTab = t }
        } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 12, weight: on ? .semibold : .regular))
                .padding(.horizontal, 14).padding(.vertical, 6)
                .foregroundStyle(on ? .primary : .secondary)
                .frame(maxWidth: .infinity)
                .background {
                    if on { Capsule().fill(.white.opacity(0.16)).matchedGeometryEffect(id: "tab", in: ns) }
                }
                .contentShape(Capsule())   // натискається вся «пігулка», а не лише текст
        }
        .buttonStyle(.plain)
    }
}

/// Плеєр для музики, що грає в браузері (YouTube Music / YouTube), Spotify чи Музиці.
struct ExternalPlayerView: View {
    @ObservedObject var face: FaceModel
    @State private var volume: Double = 50
    @State private var draggingVolume = false
    @State private var seekValue: Double = 0
    @State private var seeking = false
    @State private var lastVolumeSent = Date.distantPast

    var body: some View {
        if let np = face.nowPlaying {
            VStack(spacing: 12) {
                header(np)
                progress(np)
                controls(np)
                if np.canControl { volumeRow(np) }
            }
            .onAppear { if let v = np.volume { volume = Double(v) } }
            .onChange(of: np.volume) { _, v in
                if let v, !draggingVolume { volume = Double(v) }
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

    private func volumeRow(_ np: NowPlayingTrack) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "speaker.fill").font(.system(size: 10)).foregroundStyle(.secondary)
            Slider(value: $volume, in: 0...100) { editing in
                draggingVolume = editing
                if !editing { face.control(.volume(Int(volume))) }
            }
            .controlSize(.mini)
            .onChange(of: volume) { _, v in
                // під час перетягування — не частіше ніж раз на ~0,15 с
                guard draggingVolume, Date().timeIntervalSince(lastVolumeSent) > 0.15 else { return }
                lastVolumeSent = Date()
                face.control(.volume(Int(v)))
            }
            Image(systemName: "speaker.wave.3.fill").font(.system(size: 10)).foregroundStyle(.secondary)
        }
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
    @State private var seekValue: Double = 0
    @State private var seeking = false
    @State private var query = ""

    /// Треки плейлиста з урахуванням пошуку (назва або виконавець).
    private var shown: [LibraryTrack] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return player.tracks }
        return player.tracks.filter {
            $0.title.localizedStandardContains(q) || ($0.artist?.localizedStandardContains(q) ?? false)
        }
    }

    var body: some View {
        switch player.state {
        case .disconnected:
            message("sparkles", "Твоя музика в Budby",
                    "Під'єднай YouTube Music — Budby візьме вхід із Chrome, де ти вже залогінений.") {
                Button("Під'єднати YouTube Music") { player.connect() }
                    .buttonStyle(.glassProminent)
            }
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
            }
            if player.duration > 0 {
                let pos = seeking ? seekValue : player.position
                VStack(spacing: 2) {
                    Slider(value: Binding(get: { pos }, set: { seekValue = $0 }), in: 0...max(player.duration, 1)) { editing in
                        if editing { seekValue = pos; seeking = true } else { player.seek(seekValue); seeking = false }
                    }
                    .controlSize(.mini)
                    .overlay(alignment: .bottom) { climaxMarks }
                    HStack {
                        Text(ExternalPlayerView.time(pos))
                        Spacer()
                        Text("-" + ExternalPlayerView.time(player.duration - pos))
                    }
                    .font(.system(size: 10).monospacedDigit()).foregroundStyle(.tertiary)
                }
            }
            HStack(spacing: 26) {
                round("backward.fill", 17) { player.previous() }
                round(player.isPlaying ? "pause.fill" : "play.fill", 22, big: true) { player.toggle() }
                round("forward.fill", 17) { player.next() }
            }
            HStack(spacing: 8) {
                Image(systemName: "speaker.fill").font(.system(size: 10)).foregroundStyle(.secondary)
                Slider(value: $player.volume, in: 0...1).controlSize(.mini)
                Image(systemName: "speaker.wave.3.fill").font(.system(size: 10)).foregroundStyle(.secondary)
                Button { player.smartVolume.toggle() } label: {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(player.smartVolume ? Color(red: 0.45, green: 0.95, blue: 0.9) : .secondary)
                        .scaleEffect(1 + 0.25 * player.boost)
                        .frame(width: 22, height: 22)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(player.smartVolume ? "Розумна гучність увімкнена: кульмінації трохи гучніші" : "Розумна гучність вимкнена")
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
                    Text(query.isEmpty ? "\(player.tracks.count) треків" : "\(shown.count) з \(player.tracks.count)")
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
                TextField("Пошук у плейлисті", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .glassEffect(.regular, in: .capsule)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(shown) { t in row(t).id(t.id) }
                        if shown.isEmpty && !query.isEmpty {
                            Text("Нічого не знайдено").font(.system(size: 11)).foregroundStyle(.tertiary)
                                .padding(.top, 20)
                        }
                    }
                }
                .frame(height: player.current == nil ? 260 : 110)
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

    private func row(_ t: LibraryTrack) -> some View {
        let on = player.current?.id == t.id
        return Button { player.play(t, in: player.tracks) } label: {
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
    }
}
