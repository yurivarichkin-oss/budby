import SwiftUI


/// Налаштування Budby: облікові записи, сховище, відтворення.
struct SettingsView: View {
    @ObservedObject var player: AppPlayer
    @ObservedObject var spotify: SpotifyLibrary
    @ObservedObject var face: FaceModel
    var close: () -> Void

    enum Tab: String, CaseIterable { case budby = "Budby", accounts = "Акаунти", storage = "Сховище", playback = "Відтворення" }
    @State private var tab: Tab = .budby
    @State private var managing = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(L("Налаштування"), systemImage: "gearshape").font(.system(size: 15, weight: .semibold, design: .rounded))
                Spacer()
                CloseButton(action: close)
            }
            PillPicker(Tab.allCases, selection: $tab, height: 28) { Text(L($0.rawValue)) }
                .onChange(of: tab) { managing = false }

            ScrollView {
                Group {
                    switch tab {
                    case .budby: BudbyTab(player: player, face: face)
                    case .accounts: AccountsTab(player: player, spotify: spotify, face: face)
                    case .storage:
                        if managing { OfflineManager(player: player) { managing = false } }
                        else { StorageTab(player: player) { managing = true } }
                    case .playback: PlaybackTab(player: player)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 8)
            }
            .frame(maxHeight: .infinity)   // рівно стільки, скільки є над міні-плеєром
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

/// Вибір із готових варіантів (уся пігулка натискається).
private struct Presets<T: Hashable>: View {
    let options: [T]
    @Binding var value: T
    let label: (T) -> String
    var body: some View {
        PillPicker(options, selection: $value) { Text(label($0)) }
    }
}

private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
    VStack(alignment: .leading, spacing: 8) { c() }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .block()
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

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            card {
                HStack {
                    Image(systemName: "play.circle.fill").foregroundStyle(.red)
                    Text("YouTube Music").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    status(player.state == .ready, player.state == .connecting)
                }
                if player.state == .ready, let name = YTDLP.displayName(YTDLP.browser) {
                    Label(L("Вхід знайдено в %@", "\(name)"), systemImage: "checkmark.seal").font(.system(size: 11)).foregroundStyle(.secondary)
                } else if player.state != .ready {
                    Text(L("Budby сам знайде браузер, де ти залогінений у YouTube Music."))
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    Button(player.state == .ready ? L("Перепідключити") : L("Під'єднати")) { YTDLP.resetLogin(); player.connect() }
                        .buttonStyle(.glass)
                    if player.state == .ready {
                        TextAction(L("Від'єднати")) { player.disconnect() }
                    }
                }
                Text(L("Перепідключи, якщо змінив браузер чи акаунт. Офлайн-музика при від'єднанні лишається."))
                    .font(.system(size: 10)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            }
            card {
                HStack {
                    Image(systemName: "dot.radiowaves.right").foregroundStyle(.green)
                    Text("Spotify").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if spotify.isConnected { status(true, false) }
                    else { Text(L("пульт")).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary) }
                }
                if spotify.isConnected {
                    Text(L("Повне підключення: плейлисти й пошук у Budby.")).font(.system(size: 11)).foregroundStyle(.secondary)
                    TextAction(L("Від'єднати")) { spotify.disconnect() }
                } else {
                    Text(L("Budby керує застосунком Spotify: трек, кнопки, гучність. Плейлисти й пошук у Budby — з Premium."))
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button(L("Підключити повністю (Premium)")) {
                        spotify.startFullSetup()
                        DispatchQueue.main.async { face.playerTab = .spotify }   // вкладка з'явиться після зміни стану
                    }
                        .buttonStyle(.budby).font(.system(size: 11, weight: .semibold)).foregroundStyle(Design.mint)
                }
            }
        }
    }

    private func status(_ ok: Bool, _ busy: Bool) -> some View {
        Group {
            if busy { ProgressView().controlSize(.mini) }
            else if ok { Label(L("під'єднано"), systemImage: "checkmark.circle.fill").foregroundStyle(Design.mint) }
            else { Text(L("не під'єднано")).foregroundStyle(.secondary) }
        }
        .font(.system(size: 10, weight: .semibold))
    }
}

// MARK: - Сховище

private struct StorageTab: View {
    @ObservedObject var player: AppPlayer
    var manage: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            StorageUsage(player: player)
            SettingRow(key: .cacheLimit, player: player)
            SettingRow(key: .smartDownload, player: player, manage: manage)
            SettingRow(key: .quality, player: player)
        }
        .onAppear { player.refreshStorage() }
    }
}

/// Смужка заповнення: офлайн, тимчасове, вільне місце.
private struct StorageUsage: View {
    @ObservedObject var player: AppPlayer
    var body: some View {
        let s = player.storage
        let total = max(1, Double(s.offlineBytes + s.cacheBytes + s.freeBytes))
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { g in
                HStack(spacing: 2) {
                    Capsule().fill(Design.mint).frame(width: max(s.offlineBytes > 0 ? 3 : 0, g.size.width * Double(s.offlineBytes) / total))
                    Capsule().fill(.white.opacity(0.45)).frame(width: max(s.cacheBytes > 0 ? 3 : 0, g.size.width * Double(s.cacheBytes) / total))
                    Capsule().fill(.white.opacity(0.08))
                }
            }
            .frame(height: 8)
            HStack(spacing: 12) {
                legend(Design.mint, L("Офлайн"), size(s.offlineBytes) + (player.smartDownload ? L(" / %@ ГБ", "\(player.smartLimitGB)") : ""))
                legend(.white.opacity(0.45), L("Тимчасове"), size(s.cacheBytes) + (player.cacheLimitGB > 0 ? L(" / %@ ГБ", "\(player.cacheLimitGB)") : ""))
                Spacer()
                Text(L("Вільно %@", "\(size(s.freeBytes))")).font(.system(size: 10)).foregroundStyle(.tertiary)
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
                Label(L("Сховище"), systemImage: "chevron.left").font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.budby).foregroundStyle(.secondary)
            sectionTitle(L("Офлайн-сховище"), L("Те, що збережено сам — Budby звідси нічого не видаляє."))
            let lists = player.playlists.filter { player.offline.contains($0.id) }
            if lists.isEmpty && player.singleTracks.isEmpty && player.storage.smartCount == 0 {
                Text(L("Тут порожньо. Натисни ⬇ біля плейлиста або «Зберегти офлайн» у меню треку (правий клік)."))
                    .font(.system(size: 11)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(lists) { p in playlistRow(p) }
            if player.storage.smartCount > 0 {
                HStack {
                    Text("🧠").font(.system(size: 13))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L("Розумне завантаження")).font(.system(size: 12, weight: .semibold))
                        Text(L("%@ треків · %@", "\(player.storage.smartCount)", "\(size(player.storage.smartBytes))"))
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    TextAction(L("Вимкнути")) { player.smartDownload = false }
                }
                .padding(8).block()
            }
            if !player.singleTracks.isEmpty {
                Text(L("Окремі треки")).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 4)
                ForEach(player.singleTracks) { t in
                    HStack {
                        Image(systemName: "music.note").font(.system(size: 10)).foregroundStyle(.tertiary)
                        Text(t.title).font(.system(size: 11)).lineLimit(1)
                        Text(t.artist ?? "").font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Button { player.toggleSingle(t) } label: { Image(systemName: "minus.circle").frame(width: 26, height: 26) }
                            .buttonStyle(.budby).foregroundStyle(.secondary).help(L("Прибрати з офлайну"))
                    }
                }
            }
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([YTDLP.supportDir.appendingPathComponent("tracks")])
            } label: { Label(L("Показати у Finder"), systemImage: "folder").font(.system(size: 11)) }
                .buttonStyle(.budby).foregroundStyle(.secondary).padding(.top, 4)
        }
        .onAppear { player.refreshStorage() }
    }

    private func playlistRow(_ p: LibraryPlaylist) -> some View {
        let st = player.storage.playlists[p.id]
        let prog = player.offlineProgress[p.id]
        return HStack(spacing: 8) {
            Image(systemName: prog == nil ? "arrow.down.circle.fill" : "arrow.down.circle")
                .foregroundStyle(Design.mint).font(.system(size: 13))
            VStack(alignment: .leading, spacing: 1) {
                Text(L(p.title)).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                if let prog {
                    ProgressView(value: Double(prog.done), total: Double(max(prog.total, 1))).controlSize(.mini)
                    Text(L("Завантажую %@ з %@", "\(prog.done)", "\(prog.total)")).font(.system(size: 10)).foregroundStyle(.secondary)
                } else if let st {
                    Text(L("%@ з %@ треків · %@", "\(st.done)", "\(st.total)", "\(size(st.bytes))")).font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Menu {
                Button(L("Прибрати з офлайну (файли стануть тимчасовими)")) { player.removeOffline(p.id, deleteFiles: false) }
                Button(L("Прибрати й видалити файли"), role: .destructive) { player.removeOffline(p.id, deleteFiles: true) }
            } label: { Image(systemName: "ellipsis.circle").font(.system(size: 14)).frame(width: 28, height: 28).contentShape(Rectangle()) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .padding(8)
        .block()
    }
}

// MARK: - Відтворення

private struct PlaybackTab: View {
    @ObservedObject var player: AppPlayer
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingRow(key: .startTab, player: player)
            SettingRow(key: .smartVolume, player: player)
            SettingRow(key: .offlineOnly, player: player)
        }
    }
}

// MARK: - Budby: автозапуск, мова й нещодавно змінене

private struct BudbyTab: View {
    @ObservedObject var player: AppPlayer
    @ObservedObject var face: FaceModel
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var needsApproval = LoginItem.needsApproval
    @AppStorage("language") private var language = AppLanguage.current
    @AppStorage("recentSettings") private var recentRaw = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            card {
                Toggle(isOn: Binding(get: { launchAtLogin }, set: { on in
                    LoginItem.set(on)
                    launchAtLogin = LoginItem.isEnabled
                    needsApproval = LoginItem.needsApproval
                })) {
                    sectionTitle(L("Запускати разом із Mac"), L("Budby прокидається в треї щоразу, коли ти входиш у систему."))
                }
                .toggleStyle(.switch).controlSize(.mini)
                if needsApproval {
                    TextAction(L("Дозволити в Параметрах → Об'єкти входу"), tint: .orange) { LoginItem.openSettings() }
                }
            }
            card {
                sectionTitle(L("Мова"))
                PillPicker(["uk", "en"], selection: $language) { l in
                    Text(l == "uk" ? "Українська" : "English")   // назви мов — завжди рідною мовою
                }

            }
            UpdateCard()
            WeekCard()
            let recent = RecentSettings.list(recentRaw)
            if !recent.isEmpty {
                Text(L("Нещодавно змінені")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 2)
                ForEach(recent, id: \.self) { k in SettingRow(key: k, player: player) }
            }
        }
        .onAppear { launchAtLogin = LoginItem.isEnabled; needsApproval = LoginItem.needsApproval }
    }
}

// MARK: - Окремі налаштування (однакові у своїй вкладці й у «Нещодавно змінених»)

enum SettingKey: String, CaseIterable { case cacheLimit, smartDownload, quality, startTab, smartVolume, offlineOnly }

/// Останні змінені налаштування (найновіше — першим, до 4).
enum RecentSettings {
    static func record(_ k: SettingKey) {
        let d = UserDefaults.standard
        var list = list(d.string(forKey: "recentSettings") ?? "").filter { $0 != k }
        list.insert(k, at: 0)
        d.set(list.prefix(4).map(\.rawValue).joined(separator: ","), forKey: "recentSettings")
    }

    static func list(_ raw: String) -> [SettingKey] {
        raw.split(separator: ",").compactMap { SettingKey(rawValue: String($0)) }
    }
}

/// Binding, що запам'ятовує зміну як «нещодавну».
private func tracked<T>(_ b: Binding<T>, _ k: SettingKey) -> Binding<T> {
    Binding(get: { b.wrappedValue }, set: { b.wrappedValue = $0; RecentSettings.record(k) })
}

private struct SettingRow: View {
    let key: SettingKey
    @ObservedObject var player: AppPlayer
    var manage: (() -> Void)? = nil
    @AppStorage("startTab") private var startTab = "last"
    @State private var confirmClear = false

    var body: some View {
        switch key {
        case .cacheLimit:
            card {
                sectionTitle(L("Тимчасове сховище"),
                             L("Сюди Budby сам складає прослухане — грає миттєво й без інтернету. Найстаріше прибирається саме."))
                Presets(options: [0, 1, 3, 5, 10], value: tracked($player.cacheLimitGB, .cacheLimit)) { $0 == 0 ? L("Вимк.") : L("%@ ГБ", "\($0)") }
                Button(confirmClear ? L("Точно очистити? Натисни ще раз") : L("Очистити тимчасове сховище (%@)", "\(size(player.storage.cacheBytes))")) {
                    if confirmClear { player.clearCache(); confirmClear = false; RecentSettings.record(.cacheLimit) }
                    else { confirmClear = true }
                }
                .buttonStyle(.budby).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(confirmClear ? .orange : .secondary)
                .disabled(player.storage.cacheBytes == 0)
            }
        case .smartDownload:
            card {
                Toggle(isOn: tracked($player.smartDownload, .smartDownload)) {
                    sectionTitle(L("🧠 Розумне завантаження"),
                                 L("Budby сам тримає офлайн те, що ти найімовірніше захочеш послухати: свіжі лайки, улюблене з історії й добірку «✨ Від Budby»."))
                }
                .toggleStyle(.switch).controlSize(.mini)
                if player.smartDownload {
                    Text(L("Ліміт офлайн-сховища")).font(.system(size: 11)).foregroundStyle(.secondary)
                    Presets(options: [2, 5, 10, 20, 50], value: tracked($player.smartLimitGB, .smartDownload)) { L("%@ ГБ", "\($0)") }
                    HStack(spacing: 4) {
                        if player.smartBusy { ProgressView().controlSize(.mini) }
                        Text(L("Розумно завантажено: %@ треків · %@", "\(player.storage.smartCount)", "\(size(player.storage.smartBytes))"))
                            .font(.system(size: 10)).foregroundStyle(.tertiary)
                    }
                } else {
                    Text(L("Вимкнено — офлайн займає скільки завгодно, і там лише те, що ти зберіг сам."))
                        .font(.system(size: 10)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                }
                if let manage {
                    Button(action: manage) {
                        HStack {
                            Text(L("Керувати офлайн-сховищем")).font(.system(size: 11, weight: .semibold))
                            Spacer()
                            Text(size(player.storage.offlineBytes)).font(.system(size: 10)).foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.system(size: 10))
                        }
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.budby)
                }
            }
        case .quality:
            card {
                Toggle(isOn: tracked($player.highQuality, .quality)) {
                    sectionTitle(L("Висока якість завантаження"),
                                 player.highQuality ? L("до 256 kbps (з YouTube Music Premium)") : L("128 kbps — удвічі менше місця"))
                }
                .toggleStyle(.switch).controlSize(.mini)
            }
        case .startTab:
            card {
                sectionTitle(L("Вкладка при запуску"), L("Що показувати, коли відкриваєш Budby після запуску."))
                Presets(options: ["last", "app", "spotify", "browser"], value: tracked($startTab, .startTab)) {
                    switch $0 { case "app": "YouTube"; case "spotify": "Spotify"; case "browser": L("Браузер"); default: L("Остання") }
                }
            }
        case .smartVolume:
            card {
                Toggle(isOn: tracked($player.smartVolume, .smartVolume)) {
                    sectionTitle(L("✨ Розумна гучність"), L("Плавно підсилює кульмінації треків (до +3 дБ, без хрипу)."))
                }
                .toggleStyle(.switch).controlSize(.mini)
            }
        case .offlineOnly:
            card {
                Toggle(isOn: tracked($player.offlineOnly, .offlineOnly)) {
                    sectionTitle(L("Грати лише завантажене"), L("Для літака чи мобільного інтернету — решта пропускається."))
                }
                .toggleStyle(.switch).controlSize(.mini)
            }
        }
    }
}


/// «Твій тиждень у музиці» — підсумок за 7 днів із журналу прослуховувань.
private struct WeekCard: View {
    private let w = ListeningLog.shared.week()

    var body: some View {
        card {
            sectionTitle(L("Твій тиждень у музиці"), L("Останні 7 днів — у Budby, браузері й Spotify"))
            if w.tracks < 3 {
                Text(L("Ще замало музики — послухай трохи, і тут з'явиться підсумок."))
                    .font(.system(size: 11)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 8) {
                    stat(String(format: "%.1f", w.hours).replacingOccurrences(of: ".", with: ","), L("год музики"))
                    stat("\(w.tracks)", L("треків"))
                    stat("\(w.discoveries)", L("нових"))
                }
                if !w.topArtists.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("Топ виконавці")).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                        ForEach(Array(w.topArtists.enumerated()), id: \.offset) { i, a in
                            HStack {
                                Text("\(i + 1).").font(.system(size: 11).monospacedDigit()).foregroundStyle(.tertiary)
                                Text(a.0).font(.system(size: 12, weight: i == 0 ? .semibold : .regular)).lineLimit(1)
                                Spacer()
                                Text("\(a.1)").font(.system(size: 10).monospacedDigit()).foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
                HStack(spacing: 12) {
                    if let g = w.topGenre { fact("music.note", g) }
                    if let d = w.busiestDay { fact("calendar", L("найбільше — %@", "\(d)")) }
                }
            }
        }
    }

    private func stat(_ v: String, _ label: String) -> some View {
        VStack(spacing: 1) {
            Text(v).font(.system(size: 17, weight: .bold, design: .rounded)).foregroundStyle(Design.mint)
            Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }

    private func fact(_ icon: String, _ text: String) -> some View {
        Label(text, systemImage: icon).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
    }
}


/// «Оновлення»: поточна версія, перевірка, кнопка «Оновити», автоматично чи ні; версія yt-dlp.
private struct UpdateCard: View {
    @EnvironmentObject var updater: Updater

    var body: some View {
        card {
            HStack {
                sectionTitle(L("Оновлення"), L("Budby %@ · yt-dlp %@", Updater.currentVersion, updater.ytdlpVersion))
                Spacer()
                status
            }
            if case .available(let r) = updater.state {
                Text(L("Доступна версія %@", r.version)).font(.system(size: 12, weight: .semibold)).foregroundStyle(Design.mint)
                if !r.notes.isEmpty {
                    Text(r.notes).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(L("Оновити")) { Task { await updater.install() } }.buttonStyle(.glassProminent)
            } else if case .downloading(let p) = updater.state {
                ProgressView(value: p).controlSize(.small)
                Text(L("Завантажую оновлення…")).font(.system(size: 10)).foregroundStyle(.secondary)
            } else {
                TextAction(L("Перевірити зараз")) { Task { await updater.check() } }
            }
            Toggle(isOn: $updater.automatic) {
                Text(L("Перевіряти автоматично (раз на добу)")).font(.system(size: 11))
            }
            .toggleStyle(.switch).controlSize(.mini)
        }
    }

    @ViewBuilder private var status: some View {
        switch updater.state {
        case .checking, .installing: ProgressView().controlSize(.mini)
        case .upToDate: Label(L("остання версія"), systemImage: "checkmark.circle.fill")
            .font(.system(size: 10, weight: .semibold)).foregroundStyle(Design.mint)
        case .failed(let m): Text(m).font(.system(size: 10)).foregroundStyle(.orange).lineLimit(2)
        default: EmptyView()
        }
    }
}
