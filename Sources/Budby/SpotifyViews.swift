import SwiftUI

private let mint = Color(red: 0.45, green: 0.95, blue: 0.9)

/// Вкладка «Spotify»: пульт застосунку Spotify + бібліотека + єдиний пошук.
struct SpotifyView: View {
    @ObservedObject var lib: SpotifyLibrary
    @ObservedObject var face: FaceModel
    @State private var clientID = ""
    @State private var query = ""

    var body: some View {
        switch lib.state {
        case .remote: remote
        case .needsClientID: setup
        case .disconnected:
            message("Spotify", L("Під'єднай Spotify — побачиш свої плейлисти й зможеш шукати по всьому Spotify. Грає застосунок Spotify, а Budby ним керує.")) {
                Button(L("Увійти в Spotify")) { lib.connect() }.buttonStyle(.glassProminent)
            }
        case .connecting:
            message(L("Під'єднуюсь…"), L("Підтвердь вхід на сторінці Spotify у браузері")) { ProgressView().controlSize(.small) }
        case .failed(let msg):
            message(L("Щось пішло не так"), msg) {
                HStack {
                    Button(L("Спробувати знову")) { lib.connect() }.buttonStyle(.glass)
                    TextAction(L("Назад до пульта")) { lib.backToRemote() }
                }
            }
        case .ready:
            VStack(spacing: 10) {
                if face.nowPlaying?.appPlayer == "Spotify" { ExternalPlayerView(face: face) }
                library
            }
        }
    }

    // MARK: - Пульт (без входу)

    @ViewBuilder private var remote: some View {
        VStack(spacing: 10) {
            if !SpotifyLibrary.isInstalled {
                message(L("Spotify не встановлений"), L("Встанови застосунок Spotify — і Budby зможе ним керувати.")) {
                    Button(L("Завантажити Spotify")) { NSWorkspace.shared.open(URL(string: "https://www.spotify.com/download/mac/")!) }
                        .buttonStyle(.glass)
                }
            } else if face.nowPlaying?.appPlayer == "Spotify" {
                ExternalPlayerView(face: face)
            } else {
                message("Spotify", SpotifyLibrary.isRunning
                        ? L("Увімкни музику в Spotify — тут з'явиться пульт: трек, обкладинка, керування й гучність.")
                        : L("Spotify не запущений.")) {
                    if !SpotifyLibrary.isRunning {
                        Button(L("Відкрити Spotify")) { lib.openApp() }.buttonStyle(.glass)
                    }
                }
            }
            if SpotifyLibrary.isInstalled {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
                    TextField(L("Шукати в Spotify"), text: $query)
                        .textFieldStyle(.plain).font(.system(size: 12))
                        .onSubmit { lib.openSearch(query) }
                    if !query.isEmpty {
                        Button { lib.openSearch(query) } label: {
                            Image(systemName: "arrow.up.right.circle.fill").font(.system(size: 13)).foregroundStyle(mint)
                                .frame(width: 26, height: 26)
                        }
                        .buttonStyle(.budby)
                        .help(L("Відкрити пошук у Spotify"))
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .glassEffect(.regular, in: .capsule)
                Text(L("Пошук відкриється в застосунку Spotify"))
                    .font(.system(size: 10)).foregroundStyle(.tertiary)
            }
            TextAction(L("Є Spotify Premium? Підключити повністю")) { lib.startFullSetup() }
                .padding(.top, 2)
        }
    }

    // MARK: - Повне підключення (потрібен Premium)

    private var setup: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("Повне підключення Spotify")).font(.system(size: 15, weight: .semibold, design: .rounded))
                Spacer()
                CloseButton { lib.backToRemote() }
            }
            Text(LocalizedStringKey(L("Плейлисти й пошук усередині Budby працюють через Web API Spotify. Spotify відкриває його лише розробникам із **Premium**. Один раз:")))
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 4) {
                step(1, L("Відкрий developer.spotify.com → Dashboard → Create app"))
                step(2, L("Назва: Budby. Redirect URI: budby://spotify-callback"))
                step(3, L("Познач «Web API», погодься з умовами, збережи"))
                step(4, L("Скопіюй Client ID і встав сюди"))
            }
            Button(L("Відкрити Spotify for Developers")) {
                NSWorkspace.shared.open(URL(string: "https://developer.spotify.com/dashboard")!)
            }
            .buttonStyle(.budby).font(.system(size: 11, weight: .semibold)).foregroundStyle(mint)
            HStack {
                TextField("Client ID", text: $clientID)
                    .textFieldStyle(.plain).font(.system(size: 12, design: .monospaced))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .glassEffect(.regular, in: .capsule)
                Button(L("Зберегти")) { lib.setClientID(clientID); lib.connect() }
                    .buttonStyle(.glassProminent)
                    .disabled(clientID.trimmingCharacters(in: .whitespaces).count < 20)
            }
        }
        .padding(.vertical, 6)
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("\(n)").font(.system(size: 10, weight: .bold)).frame(width: 16, height: 16)
                .background(Circle().fill(.white.opacity(0.12)))
            Text(text).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func message<A: View>(_ title: String, _ text: String, @ViewBuilder action: () -> A) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "music.note.list").font(.system(size: 24)).foregroundStyle(.tertiary)
            Text(title).font(.system(size: 15, weight: .semibold, design: .rounded))
            Text(text).font(.system(size: 11)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            action().padding(.top, 4)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 14)
    }

    // MARK: - Бібліотека й пошук

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    private var library: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Menu {
                    ForEach(lib.playlists) { p in Button(L(p.title)) { lib.select(p) } }
                } label: {
                    Label(lib.selected.map { L($0.title) } ?? L("Плейлист"), systemImage: "music.note.list")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(minHeight: 28)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton).fixedSize()
                Spacer()
                if lib.loading { ProgressView().controlSize(.mini) }
                else { Text(L("%@ треків", "\(lib.tracks.count)")).font(.system(size: 10).monospacedDigit()).foregroundStyle(.tertiary) }
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
                TextField(L("Пошук у бібліотеці та Spotify"), text: $query)
                    .textFieldStyle(.plain).font(.system(size: 12))
                    .onSubmit { lib.searchOnline(query) }
                    .task(id: query) {
                        guard searching else { lib.clearOnline(); return }
                        try? await Task.sleep(for: .milliseconds(600))
                        if !Task.isCancelled, lib.search(query).count < 3 { lib.searchOnline(query) }
                    }
                if !query.isEmpty {
                    Button { query = ""; lib.clearOnline() } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(.tertiary)
                            .frame(width: 24, height: 24)
                    }.buttonStyle(.budby)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .glassEffect(.regular, in: .capsule)

            ScrollView {
                LazyVStack(spacing: 2) {
                    if searching { results } else { ForEach(lib.tracks) { row($0, fromLibrary: true) } }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    @ViewBuilder private var results: some View {
        let local = lib.search(query)
        if !local.isEmpty {
            header(L("У бібліотеці"), local.count)
            ForEach(local) { row($0, fromLibrary: true).id("l-" + $0.id) }
        }
        let fresh = lib.onlineQuery == query.trimmingCharacters(in: .whitespaces)
        if lib.searchingOnline {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(L("Шукаю в Spotify…")).font(.system(size: 11)).foregroundStyle(.secondary)
            }.padding(.vertical, 10)
        } else if fresh && !lib.online.isEmpty {
            header("Spotify", lib.online.count)
            ForEach(lib.online) { row($0, fromLibrary: false).id("o-" + $0.id) }
        } else if fresh {
            Text(local.isEmpty ? L("Нічого не знайдено") : L("У Spotify нічого більше"))
                .font(.system(size: 11)).foregroundStyle(.tertiary).padding(.vertical, 10)
        } else {
            Button { lib.searchOnline(query) } label: {
                Label(L("Шукати в Spotify"), systemImage: "magnifyingglass")
                    .font(.system(size: 11, weight: .semibold)).padding(.horizontal, 12).padding(.vertical, 6)
            }
            .buttonStyle(.budby).glassEffect(.regular.interactive(), in: .capsule).padding(.vertical, 8)
        }
    }

    private func header(_ t: String, _ n: Int) -> some View {
        HStack {
            Text(t).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            Spacer()
            Text("\(n)").font(.system(size: 10).monospacedDigit()).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 6).padding(.top, 6).padding(.bottom, 2)
    }

    private func row(_ t: LibraryTrack, fromLibrary: Bool) -> some View {
        let on = face.nowPlaying?.appPlayer == "Spotify" && face.nowPlaying?.title == t.title
        return Button { lib.play(t, fromLibrary: fromLibrary) } label: {
            HStack(spacing: 8) {
                Artwork(url: t.thumbnail, size: 28)
                VStack(alignment: .leading, spacing: 0) {
                    Text(t.title).font(.system(size: 12, weight: on ? .semibold : .regular)).lineLimit(1)
                    if let a = t.artist { Text(a).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 4)
                if on && face.nowPlaying?.isPlaying == true {
                    Image(systemName: "waveform").font(.system(size: 10)).symbolEffect(.variableColor.iterative)
                } else if t.duration > 0 {
                    Text(ExternalPlayerView.time(t.duration)).font(.system(size: 10).monospacedDigit()).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 6).padding(.vertical, 4)
            .background(on ? Color.white.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: Design.blockRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.budby)
    }
}

/// Перший запуск: звідки слухаємо музику.
struct OnboardingView: View {
    @ObservedObject var player: AppPlayer
    @ObservedObject var spotify: SpotifyLibrary
    @ObservedObject var face: FaceModel
    var done: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text(L("Звідки слухаємо музику?")).font(.system(size: 17, weight: .semibold, design: .rounded))
            Text(L("Можна підключити одне або обидва — і додати друге згодом."))
                .font(.system(size: 11)).foregroundStyle(.secondary)
            choice("YouTube Music", L("через Chrome, де ти вже залогінений · онлайн і офлайн · розумна гучність"),
                   connected: player.state == .ready, busy: player.state == .connecting) {
                player.connect()
            }
            choice("Spotify", L("пульт для застосунку Spotify: трек, керування, гучність · робот реагує на музику"),
                   connected: spotify.isConnected, busy: spotify.state == .connecting) {
                spotify.startFullSetup()
                DispatchQueue.main.async { face.playerTab = .spotify }
                done()
            }
            Button(player.state == .ready || spotify.isConnected ? L("Готово") : L("Пізніше")) { done() }
                .buttonStyle(.glass)
                .padding(.top, 4)
        }
        .padding(.vertical, 8)
    }

    private func choice(_ title: String, _ text: String, connected: Bool, busy: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 14, weight: .semibold, design: .rounded))
                    Text(text).font(.system(size: 10)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                else if connected { Image(systemName: "checkmark.circle.fill").foregroundStyle(mint) }
                else { Image(systemName: "chevron.right").foregroundStyle(.tertiary) }
            }
            .padding(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.budby)
        .block(glass: true)
        .disabled(connected || busy)
    }
}
