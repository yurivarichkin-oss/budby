import SwiftUI

private let mint = Color(red: 0.45, green: 0.95, blue: 0.9)

/// Вкладка «Бібліотека» (коли YouTube Music не під'єднаний): музика з Mac + завантажене раніше.
struct LocalLibraryView: View {
    @ObservedObject var local: LocalLibrary
    @ObservedObject var player: AppPlayer
    @State private var query = ""
    @State private var seekValue: Double = 0
    @State private var seeking = false

    var body: some View {
        Group {
            if local.scanning {
                VStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Шукаю музику… знайдено \(local.found)").font(.system(size: 12, weight: .semibold))
                    Text("Лише там, де ти зберігаєш музику — без системних звуків і файлів програм.")
                        .font(.system(size: 10)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 30)
            } else if local.isEmpty {
                empty
            } else {
                VStack(spacing: 10) {
                    if let t = player.current, t.file != nil || !player.queue.isEmpty { nowPlaying(t) }
                    list
                }
            }
        }
        .onAppear { local.refreshDownloaded() }
    }

    // MARK: - Порожньо

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "music.note.house").font(.system(size: 26)).foregroundStyle(.tertiary)
            Text("Твоя музика на Mac").font(.system(size: 15, weight: .semibold, design: .rounded))
            Text("Знайду пісні в Музиці, Завантаженнях, на Робочому столі й у Документах — без системних звуків, семплів і файлів програм. macOS може спитати дозвіл на ці теки.")
                .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Знайти музику автоматично") { local.scanAutomatically() }.buttonStyle(.glassProminent)
            Button("Додати папку…") { local.addFolder() }.buttonStyle(.glass)
            Button("або під'єднати YouTube Music") { player.connect() }
                .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary).padding(.top, 4)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 10)
    }

    // MARK: - Що грає

    private func nowPlaying(_ t: LibraryTrack) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                art(t.thumbnail, 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).font(.system(size: 14, weight: .semibold, design: .rounded)).lineLimit(1)
                    Text(t.artist ?? "").font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            if player.duration > 0 {
                let pos = seeking ? seekValue : player.position
                Slider(value: Binding(get: { pos }, set: { seekValue = $0 }), in: 0...max(player.duration, 1)) { editing in
                    if editing { seekValue = pos; seeking = true } else { player.seek(seekValue); seeking = false }
                }
                .controlSize(.mini)
            }
            HStack(spacing: 22) {
                icon("shuffle", 12, on: player.shuffle) { player.shuffle.toggle() }
                icon("backward.fill", 16) { player.previous() }
                ZStack {
                    Circle().fill(Color.white.opacity(0.001))
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 20, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                }
                .frame(width: 48, height: 48)
                .glassEffect(.regular.interactive(), in: .circle)
                .contentShape(Circle())
                .onTapGesture { player.toggle() }
                icon("forward.fill", 16) { player.next() }
                icon(player.repeatMode == .one ? "repeat.1" : "repeat", 12, on: player.repeatMode != .off) { player.cycleRepeat() }
            }
            HStack(spacing: 8) {
                Image(systemName: "speaker.fill").font(.system(size: 10)).foregroundStyle(.secondary)
                Slider(value: $player.volume, in: 0...1).controlSize(.mini)
                Image(systemName: "speaker.wave.3.fill").font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Список

    private var all: [LibraryTrack] { local.files + local.downloaded }

    private func filter(_ l: [LibraryTrack]) -> [LibraryTrack] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return l }
        return l.filter { $0.title.localizedStandardContains(q) || ($0.artist?.localizedStandardContains(q) ?? false) }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Бібліотека", systemImage: "music.note.house").font(.system(size: 12, weight: .semibold))
                Spacer()
                Text("\(all.count) треків").font(.system(size: 10).monospacedDigit()).foregroundStyle(.tertiary)
                Menu {
                    Button("Перемішати все") { player.playShuffled(all) }
                    Button("Знайти музику автоматично") { local.scanAutomatically() }
                    Button("Додати папку…") { local.addFolder() }
                    if !local.folders.isEmpty {
                        Section("Мої теки") {
                            ForEach(local.folders, id: \.self) { f in
                                Button("Прибрати «\(f.lastPathComponent)»") { local.removeFolder(f) }
                            }
                        }
                    }
                    Divider()
                    Button("Під'єднати YouTube Music") { player.connect() }
                } label: { Image(systemName: "ellipsis.circle").font(.system(size: 14)).frame(width: 26, height: 26) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
                TextField("Пошук у бібліотеці", text: $query).textFieldStyle(.plain).font(.system(size: 12))
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .glassEffect(.regular, in: .capsule)
            ScrollView {
                LazyVStack(spacing: 2) {
                    let mine = filter(local.files), yt = filter(local.downloaded)
                    if !mine.isEmpty {
                        header("Мої файли", mine.count)
                        ForEach(mine) { row($0, in: mine) }
                    }
                    if !yt.isEmpty {
                        header("З YouTube Music (офлайн)", yt.count)
                        ForEach(yt) { row($0, in: yt) }
                    }
                }
            }
            .frame(height: player.current == nil ? 260 : 120)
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

    private func row(_ t: LibraryTrack, in list: [LibraryTrack]) -> some View {
        let on = player.current?.id == t.id
        return HStack(spacing: 8) {
            art(t.thumbnail, 28)
            VStack(alignment: .leading, spacing: 0) {
                Text(t.title).font(.system(size: 12, weight: on ? .semibold : .regular)).lineLimit(1)
                if let a = t.artist { Text(a).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 4)
            if on && player.isPlaying {
                Image(systemName: "waveform").font(.system(size: 10)).symbolEffect(.variableColor.iterative)
            } else if t.duration > 0 {
                Text(ExternalPlayerView.time(t.duration)).font(.system(size: 10).monospacedDigit()).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(on ? Color.white.opacity(0.1) : Color.white.opacity(0.001), in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .onTapGesture { player.play(t, in: list) }
        .contextMenu {
            if let f = t.file { Button("Показати у Finder") { NSWorkspace.shared.activateFileViewerSelecting([f]) } }
        }
    }

    private func art(_ url: URL?, _ size: CGFloat) -> some View {
        AsyncImage(url: url) { $0.resizable().aspectRatio(contentMode: .fill) } placeholder: {
            ZStack {
                Color.white.opacity(0.06)
                Image(systemName: "music.note").font(.system(size: size * 0.35)).foregroundStyle(.tertiary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
    }

    private func icon(_ s: String, _ size: CGFloat, on: Bool = false, action: @escaping () -> Void) -> some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.001))
            Image(systemName: s).font(.system(size: size, weight: .semibold)).foregroundStyle(on ? mint : .primary)
        }
        .frame(width: 32, height: 32)
        .contentShape(Circle())
        .onTapGesture(perform: action)
    }
}
