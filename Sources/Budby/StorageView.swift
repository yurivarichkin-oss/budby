import SwiftUI

private let mint = Color(red: 0.45, green: 0.95, blue: 0.9)

/// «Сховище»: кеш прослуханого (з лімітом) і офлайн (твоє, без ліміту).
struct StorageView: View {
    @ObservedObject var player: AppPlayer
    var close: () -> Void
    @State private var confirmClear = false

    private static let limits = [0, 1, 3, 5, 10]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Сховище", systemImage: "internaldrive").font(.system(size: 15, weight: .semibold, design: .rounded))
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }
            usage
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    cacheSection
                    offlineSection
                    settingsSection
                }
            }
            .frame(height: 300)
        }
        .onAppear { player.refreshStorage() }
    }

    // MARK: - Смужка заповнення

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
                legend(mint, "Офлайн", s.offlineBytes)
                legend(.white.opacity(0.45), "Кеш", s.cacheBytes,
                       suffix: player.cacheLimitGB > 0 ? " / \(player.cacheLimitGB) ГБ" : "")
                Spacer()
                Text("Вільно \(Self.size(s.freeBytes))").font(.system(size: 10)).foregroundStyle(.tertiary)
            }
        }
    }

    private func legend(_ c: Color, _ title: String, _ bytes: Int64, suffix: String = "") -> some View {
        HStack(spacing: 4) {
            Circle().fill(c).frame(width: 6, height: 6)
            Text("\(title): \(Self.size(bytes))\(suffix)").font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }

    // MARK: - Кеш прослуханого

    private var cacheSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            title("Кеш прослуханого", "Budby сам зберігає те, що ти слухаєш, — грає миттєво й без інтернету. Найстаріше прибирається саме.")
            HStack(spacing: 4) {
                ForEach(Self.limits, id: \.self) { gb in
                    let on = player.cacheLimitGB == gb
                    Button { player.cacheLimitGB = gb } label: {
                        Text(gb == 0 ? "Вимк." : "\(gb) ГБ")
                            .font(.system(size: 11, weight: on ? .semibold : .regular))
                            .frame(maxWidth: .infinity).padding(.vertical, 5)
                            .background { if on { Capsule().fill(.white.opacity(0.16)) } }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .glassEffect(.regular, in: .capsule)
            Button(confirmClear ? "Точно очистити? Натисни ще раз" : "Очистити кеш (\(Self.size(player.storage.cacheBytes)))") {
                if confirmClear { player.clearCache(); confirmClear = false } else { confirmClear = true }
            }
            .buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
            .foregroundStyle(confirmClear ? .orange : .secondary)
            .disabled(player.storage.cacheBytes == 0)
        }
    }

    // MARK: - Офлайн

    private var offlineSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            title("Офлайн", "Те, що ти зберіг сам. Без ліміту — Budby звідси нічого не видаляє.")
            let lists = player.playlists.filter { player.offline.contains($0.id) }
            if lists.isEmpty && player.singleTracks.isEmpty {
                Text("Натисни ⬇ біля плейлиста або «Зберегти офлайн» у меню треку (правий клік).")
                    .font(.system(size: 11)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(lists) { p in playlistRow(p) }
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
        }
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
                    Text("\(st.done) з \(st.total) треків · \(Self.size(st.bytes))").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Menu {
                Button("Прибрати з офлайну (файли стануть кешем)") { player.removeOffline(p.id, deleteFiles: false) }
                Button("Прибрати й видалити файли", role: .destructive) { player.removeOffline(p.id, deleteFiles: true) }
            } label: { Image(systemName: "ellipsis.circle").font(.system(size: 13)) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .padding(8)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Налаштування

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            title("Налаштування", nil)
            Toggle(isOn: $player.highQuality) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Висока якість").font(.system(size: 12))
                    Text(player.highQuality ? "до 256 kbps (з YouTube Music Premium)" : "128 kbps — удвічі менше місця")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch).controlSize(.mini)
            Toggle(isOn: $player.offlineOnly) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Грати лише завантажене").font(.system(size: 12))
                    Text("для літака чи мобільного інтернету — решта пропускається")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch).controlSize(.mini)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([YTDLP.supportDir.appendingPathComponent("tracks")])
            } label: {
                Label("Показати у Finder", systemImage: "folder").font(.system(size: 11))
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
        }
    }

    private func title(_ t: String, _ sub: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(t).font(.system(size: 12, weight: .semibold))
            if let sub { Text(sub).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }

    static func size(_ b: Int64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f.string(fromByteCount: b)
    }
}
