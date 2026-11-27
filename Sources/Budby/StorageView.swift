import SwiftUI

private let mint = Color(red: 0.45, green: 0.95, blue: 0.9)

/// Налаштування Budby: облікові записи, сховище, відтворення.
struct SettingsView: View {
    @ObservedObject var player: AppPlayer
    @ObservedObject var spotify: SpotifyLibrary
    @ObservedObject var face: FaceModel
    var close: () -> Void

    enum Tab: String, CaseIterable { case accounts = "Облікові записи", storage = "Сховище", playback = "Відтворення" }
    @State private var tab: Tab = .accounts
    @State private var managing = false
    @Namespace private var ns

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Налаштування", systemImage: "gearshape").font(.system(size: 15, weight: .semibold, design: .rounded))
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }
            HStack(spacing: 2) {
                ForEach(Tab.allCases, id: \.self) { t in
                    let on = tab == t
                    Button {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { tab = t; managing = false }
                    } label: {
                        Text(t.rawValue).font(.system(size: 11, weight: on ? .semibold : .regular)).lineLimit(1)
                            .frame(maxWidth: .infinity).padding(.vertical, 6)
                            .background { if on { Capsule().fill(.white.opacity(0.16)).matchedGeometryEffect(id: "st", in: ns) } }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .glassEffect(.regular, in: .capsule)

            ScrollView {
                Group {
                    switch tab {
                    case .accounts: AccountsTab(player: player, spotify: spotify, face: face)
                    case .storage:
                        if managing { OfflineManager(player: player) { managing = false } }
                        else { StorageTab(player: player) { managing = true } }
                    case .playback: PlaybackTab(player: player)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 380)
        }
    }
}

// MARK: - Спільні дрібниці

private func sectionTitle(_ t: String, _ sub: String? = nil) -> some View {
    VStack(alignment: .leading, spacing: 2) {
        Text(t).font(.system(size: 12, weight: .semibold))
        if let sub { Text(sub).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
    }
}

/// Сегментований вибір із готових варіантів.
private struct Presets<T: Hashable>: View {
    let options: [T]
    @Binding var value: T
    let label: (T) -> String
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { o in
                let on = value == o
                Button { value = o } label: {
                    Text(label(o)).font(.system(size: 11, weight: on ? .semibold : .regular)).lineLimit(1)
                        .frame(maxWidth: .infinity).padding(.vertical, 5)
                        .background { if on { Capsule().fill(.white.opacity(0.16)) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .glassEffect(.regular, in: .capsule)
    }
}

private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
    VStack(alignment: .leading, spacing: 8) { c() }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
}

private func size(_ b: Int64) -> String {
    let f = ByteCountFormatter()
    f.countStyle = .file
    return f.string(fromByteCount: b)
}

// MARK: - Облікові записи

private struct AccountsTab: View {
    @ObservedObject var player: AppPlayer
    @ObservedObject var spotify: SpotifyLibrary
    @ObservedObject var face: FaceModel
    @State private var browser = YTDLP.browser
    private let browsers = [("chrome", "Chrome"), ("safari", "Safari"), ("brave", "Brave"), ("edge", "Edge"), ("firefox", "Firefox")]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            card {
                HStack {
                    Image(systemName: "play.circle.fill").foregroundStyle(.red)
                    Text("YouTube Music").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    status(player.state == .ready, player.state == .connecting)
                }
                HStack {
                    Text("Вхід із браузера").font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $browser) {
                        ForEach(browsers, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    .labelsHidden().fixedSize()
                    .onChange(of: browser) { _, b in YTDLP.browser = b; player.connect() }
                }
                HStack(spacing: 10) {
                    Button(player.state == .ready ? "Перепідключити" : "Під'єднати") { player.connect() }
                        .buttonStyle(.glass)
                    if player.state == .ready {
                        Button("Від'єднати") { player.disconnect() }
                            .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                Text("Budby бере вхід із браузера, де ти залогінений у YouTube Music. Офлайн-музика при від'єднанні лишається.")
                    .font(.system(size: 10)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            }
            card {
                HStack {
                    Image(systemName: "dot.radiowaves.right").foregroundStyle(.green)
                    Text("Spotify").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if spotify.isConnected { status(true, false) }
                    else { Text("пульт").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary) }
                }
                if spotify.isConnected {
                    Text("Повне підключення: плейлисти й пошук у Budby.").font(.system(size: 11)).foregroundStyle(.secondary)
                    Button("Від'єднати") { spotify.disconnect() }
                        .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
                } else {
                    Text("Budby керує застосунком Spotify: трек, кнопки, гучність. Плейлисти й пошук у Budby — з Premium.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("Підключити повністю (Premium)") { spotify.startFullSetup(); face.playerTab = .spotify }
                        .buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(mint)
                }
            }
        }
    }

    private func status(_ ok: Bool, _ busy: Bool) -> some View {
        Group {
            if busy { ProgressView().controlSize(.mini) }
            else if ok { Label("під'єднано", systemImage: "checkmark.circle.fill").foregroundStyle(mint) }
            else { Text("не під'єднано").foregroundStyle(.secondary) }
        }
        .font(.system(size: 10, weight: .semibold))
    }
}

// MARK: - Сховище

private struct StorageTab: View {
    @ObservedObject var player: AppPlayer
    var manage: () -> Void
    @State private var confirmClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            usage
            card {
                sectionTitle("Тимчасове сховище",
                             "Сюди Budby сам складає прослухане — грає миттєво й без інтернету. Найстаріше прибирається саме.")
                Presets(options: [0, 1, 3, 5, 10], value: $player.cacheLimitGB) { $0 == 0 ? "Вимк." : "\($0) ГБ" }
                Button(confirmClear ? "Точно очистити? Натисни ще раз" : "Очистити тимчасове сховище (\(size(player.storage.cacheBytes)))") {
                    if confirmClear { player.clearCache(); confirmClear = false } else { confirmClear = true }
                }
                .buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(confirmClear ? .orange : .secondary)
                .disabled(player.storage.cacheBytes == 0)
            }
            card {
                Toggle(isOn: $player.smartDownload) {
                    sectionTitle("🧠 Розумне завантаження",
                                 "Budby сам тримає офлайн те, що ти найімовірніше захочеш послухати: свіжі лайки, улюблене з історії й добірку «✨ Від Budby».")
                }
                .toggleStyle(.switch).controlSize(.mini)
                if player.smartDownload {
                    Text("Ліміт офлайн-сховища").font(.system(size: 11)).foregroundStyle(.secondary)
                    Presets(options: [2, 5, 10, 20, 50], value: $player.smartLimitGB) { "\($0) ГБ" }
                    HStack(spacing: 4) {
                        if player.smartBusy { ProgressView().controlSize(.mini) }
                        Text("Розумно завантажено: \(player.storage.smartCount) треків · \(size(player.storage.smartBytes))")
                            .font(.system(size: 10)).foregroundStyle(.tertiary)
                    }
                    Text("Те, що ти зберіг сам, теж рахується в ліміт, але ніколи не видаляється.")
                        .font(.system(size: 10)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Вимкнено — офлайн займає скільки завгодно, і там лише те, що ти зберіг сам.")
                        .font(.system(size: 10)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                }
                Button(action: manage) {
                    HStack {
                        Text("Керувати офлайн-сховищем").font(.system(size: 11, weight: .semibold))
                        Spacer()
                        Text(size(player.storage.offlineBytes)).font(.system(size: 10)).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.system(size: 10))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            card {
                Toggle(isOn: $player.highQuality) {
                    sectionTitle("Висока якість завантаження",
                                 player.highQuality ? "до 256 kbps (з YouTube Music Premium)" : "128 kbps — удвічі менше місця")
                }
                .toggleStyle(.switch).controlSize(.mini)
            }
        }
        .onAppear { player.refreshStorage() }
    }

    private var usage: some View {
        let s = player.storage
        let total = max(1, Double(s.offlineBytes + s.cacheBytes + s.freeBytes))
        return VStack(alignment: .leading, spacing: 6) {
            GeometryReader { g in
                HStack(spacing: 2) {
                    Capsule().fill(mint).frame(width: max(s.offlineBytes > 0 ? 3 : 0, g.size.width * Double(s.offlineBytes) / total))
                    Capsule().fill(.white.opacity(0.45)).frame(width: max(s.cacheBytes > 0 ? 3 : 0, g.size.width * Double(s.cacheBytes) / total))
                    Capsule().fill(.white.opacity(0.08))
                }
            }
            .frame(height: 8)
            HStack(spacing: 12) {
                legend(mint, "Офлайн", size(s.offlineBytes) + (player.smartDownload ? " / \(player.smartLimitGB) ГБ" : ""))
                legend(.white.opacity(0.45), "Тимчасове", size(s.cacheBytes) + (player.cacheLimitGB > 0 ? " / \(player.cacheLimitGB) ГБ" : ""))
                Spacer()
                Text("Вільно \(size(s.freeBytes))").font(.system(size: 10)).foregroundStyle(.tertiary)
            }
        }
    }

    private func legend(_ c: Color, _ t: String, _ v: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(c).frame(width: 6, height: 6)
            Text("\(t): \(v)").font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }
}

/// Список того, що лежить офлайн: плейлисти, окремі треки, розумне завантаження.
private struct OfflineManager: View {
    @ObservedObject var player: AppPlayer
    var back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: back) {
                Label("Сховище", systemImage: "chevron.left").font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            sectionTitle("Офлайн-сховище", "Те, що збережено сам — Budby звідси нічого не видаляє.")
            let lists = player.playlists.filter { player.offline.contains($0.id) }
            if lists.isEmpty && player.singleTracks.isEmpty && player.storage.smartCount == 0 {
                Text("Тут порожньо. Натисни ⬇ біля плейлиста або «Зберегти офлайн» у меню треку (правий клік).")
                    .font(.system(size: 11)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(lists) { p in playlistRow(p) }
            if player.storage.smartCount > 0 {
                HStack {
                    Text("🧠").font(.system(size: 13))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Розумне завантаження").font(.system(size: 12, weight: .semibold))
                        Text("\(player.storage.smartCount) треків · \(size(player.storage.smartBytes))")
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Вимкнути") { player.smartDownload = false }
                        .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .padding(8).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
            }
            if !player.singleTracks.isEmpty {
                Text("Окремі треки").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 4)
                ForEach(player.singleTracks) { t in
                    HStack {
                        Image(systemName: "music.note").font(.system(size: 10)).foregroundStyle(.tertiary)
                        Text(t.title).font(.system(size: 11)).lineLimit(1)
                        Text(t.artist ?? "").font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Button { player.toggleSingle(t) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.plain).foregroundStyle(.secondary).help("Прибрати з офлайну")
                    }
                }
            }
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([YTDLP.supportDir.appendingPathComponent("tracks")])
            } label: { Label("Показати у Finder", systemImage: "folder").font(.system(size: 11)) }
                .buttonStyle(.plain).foregroundStyle(.secondary).padding(.top, 4)
        }
        .onAppear { player.refreshStorage() }
    }

    private func playlistRow(_ p: LibraryPlaylist) -> some View {
        let st = player.storage.playlists[p.id]
        let prog = player.offlineProgress[p.id]
        return HStack(spacing: 8) {
            Image(systemName: prog == nil ? "arrow.down.circle.fill" : "arrow.down.circle")
                .foregroundStyle(mint).font(.system(size: 13))
            VStack(alignment: .leading, spacing: 1) {
                Text(p.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                if let prog {
                    ProgressView(value: Double(prog.done), total: Double(max(prog.total, 1))).controlSize(.mini)
                    Text("Завантажую \(prog.done) з \(prog.total)").font(.system(size: 10)).foregroundStyle(.secondary)
                } else if let st {
                    Text("\(st.done) з \(st.total) треків · \(size(st.bytes))").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Menu {
                Button("Прибрати з офлайну (файли стануть тимчасовими)") { player.removeOffline(p.id, deleteFiles: false) }
                Button("Прибрати й видалити файли", role: .destructive) { player.removeOffline(p.id, deleteFiles: true) }
            } label: { Image(systemName: "ellipsis.circle").font(.system(size: 13)) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .padding(8)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - Відтворення

private struct PlaybackTab: View {
    @ObservedObject var player: AppPlayer
    @AppStorage("startTab") private var startTab = "last"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            card {
                sectionTitle("Вкладка при запуску", "Що показувати, коли відкриваєш Budby після запуску.")
                Presets(options: ["last", "app", "spotify", "browser"], value: $startTab) {
                    switch $0 { case "app": "YouTube"; case "spotify": "Spotify"; case "browser": "Браузер"; default: "Остання" }
                }
            }
            card {
                Toggle(isOn: $player.smartVolume) {
                    sectionTitle("✨ Розумна гучність", "Плавно підсилює кульмінації треків (до +3 дБ, без хрипу).")
                }
                .toggleStyle(.switch).controlSize(.mini)
            }
            card {
                Toggle(isOn: $player.offlineOnly) {
                    sectionTitle("Грати лише завантажене", "Для літака чи мобільного інтернету — решта пропускається.")
                }
                .toggleStyle(.switch).controlSize(.mini)
            }
            card {
                HStack {
                    sectionTitle("Мова", "Українська")
                    Spacer()
                    Text("скоро більше").font(.system(size: 10)).foregroundStyle(.tertiary)
                }
            }
        }
    }
}
