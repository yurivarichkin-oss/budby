import SwiftUI

/// Геометрія й стан панелі, яку виставляє TrayController.
final class PanelState: ObservableObject {
    @Published var expanded = false
    /// Центр іконки в треї в координатах панелі (звідти «відлипає» голова).
    var iconCenter = CGPoint(x: Layout.panelSize.width / 2, y: 12)
    /// Відступ картки від верху панелі в розгорнутому стані.
    var topInset: CGFloat = 32
    /// Розгорнуто «Настрій і демо» (картка вища).
    var extrasOpen = false
    var appTab = false

    static func cardHeight(extras: Bool, appTab: Bool) -> CGFloat {
        Layout.card.height + (extras ? 150 : 0) + (appTab ? 150 : 0)
    }
}

enum Layout {
    static let panelSize = CGSize(width: 360, height: 880)
    static let card = CGSize(width: 312, height: 520)
    static let trayFace = CGSize(width: 30, height: 18)
    static let bigFace = CGSize(width: 220, height: 124)
}

struct PanelView: View {
    @ObservedObject var face: FaceModel
    @ObservedObject var state: PanelState
    @ObservedObject var player: AppPlayer
    @ObservedObject var spotify: SpotifyLibrary
    @AppStorage("onboarded") private var onboarded = false
    @AppStorage("mixUsed") private var mixUsed = false
    @State private var showStorage = false
    var onQuit: () -> Void
    @State private var showExtras = false

    private var expandedCard: CGSize {
        CGSize(width: Layout.card.width,
               height: PanelState.cardHeight(extras: showExtras, appTab: face.playerTab != .browser || !onboarded || showStorage))
    }

    var body: some View {
        let ex = state.expanded
        let cardSize = ex ? expandedCard : Layout.trayFace
        let faceSize = ex ? Layout.bigFace : Layout.trayFace
        // центр картки: від іконки в треї → до місця під меню
        let center = ex
            ? CGPoint(x: Layout.panelSize.width / 2, y: state.topInset + cardSize.height / 2)
            : state.iconCenter

        ZStack(alignment: .top) {
            Color.clear
            ZStack(alignment: .top) {
                FaceView(face: face, compact: !ex)
                    .frame(width: faceSize.width, height: faceSize.height)
                    .contentShape(Capsule())
                    .onTapGesture { if ex { suggest() } }
                    .help("Тицни — підберу музику під твій смак")
                    .padding(.top, ex ? 30 : 0)

                if ex {
                    details
                        .padding(.top, 30 + Layout.bigFace.height + 18)
                        .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .top)))
                }
            }
            .frame(width: cardSize.width, height: cardSize.height, alignment: .top)
            .glassEffect(.regular, in: .rect(cornerRadius: ex ? 32 : 9))
            .position(center)
        }
        .frame(width: Layout.panelSize.width, height: Layout.panelSize.height)
        .onChange(of: face.playerTab, initial: true) { _, t in state.appTab = t != .browser }
        .onChange(of: onboarded, initial: true) { _, o in if !o { state.appTab = true } }
        .onChange(of: showStorage) { _, s in state.appTab = s || face.playerTab != .browser }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: face.playerTab)
    }

    /// Тицнули на робота: аналізує, що ти слухаєш, і вмикає добірку «✨ Від Budby».
    private func suggest() {
        guard player.state == .ready else {
            face.react(.huh)
            face.playerTab = .app   // там кнопка «Під'єднати YouTube Music»
            return
        }
        guard !player.makingMix else { return }
        mixUsed = true
        face.react(.thinking)
        Task {
            let ok = await player.makeMix()
            face.react(ok ? .gotIt : .oops)
            if ok { face.playerTab = .app }
        }
    }

    private var details: some View {
        VStack(spacing: 16) {
            if !onboarded {
                OnboardingView(player: player, spotify: spotify, face: face) { onboarded = true }
                    .padding(.horizontal, 22)
            } else if showStorage {
                StorageView(player: player) { withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showStorage = false } }
                    .padding(.horizontal, 22)
                    .transition(.opacity)
            } else {
            if !mixUsed && player.state == .ready {
                Text("👆 Тицни на мене — підберу музику під твій смак")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                    .padding(.top, -8)
            }
            PlayerTabs(face: face)

            Group {
                switch face.playerTab {
                case .browser: ExternalPlayerView(face: face)
                case .spotify: SpotifyView(lib: spotify, face: face)
                case .app: AppPlayerView(player: player)
                }
            }
            .padding(.horizontal, 22)
            .transition(.opacity)
            }

            Button {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showExtras.toggle() }
                state.extrasOpen = showExtras
            } label: {
                Label("Настрій і демо", systemImage: showExtras ? "chevron.up" : "chevron.down")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)

            if showExtras {
            VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(face.auto ? "Настрій · слухаю музику" : "Настрій · вручну")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !face.auto {
                        Button("🎧 Слухати знову") { face.auto = true }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(Mood.allCases) { m in moodChip(m) }
                }
                if face.mood == .vibing {
                    HStack {
                        Text("Темп").font(.system(size: 11)).foregroundStyle(.secondary)
                        Slider(value: $face.bpm, in: 60...180)
                        Text("\(Int(face.bpm)) BPM").font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.secondary).frame(width: 56, alignment: .trailing)
                    }
                }
            }
            .padding(.horizontal, 22)

            HStack(spacing: 6) {
                Text("Демо:").font(.system(size: 11)).foregroundStyle(.secondary)
                reactionChip("Новий трек", Reaction.newTrack + [.yes])
                reactionChip("Пауза", Reaction.paused)
                reactionChip("Знову грає", Reaction.resumed)
                Button { face.boot() } label: {
                    Text("Запуск").font(.system(size: 11)).padding(.horizontal, 8).padding(.vertical, 4)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
            }
            .padding(.horizontal, 22)
            }
            .transition(.opacity.combined(with: .move(edge: .top)))
            }

            listenStatus.padding(.horizontal, 22)

            Spacer(minLength: 0)

            HStack {
                Text("Budby 0.1").font(.system(size: 11)).foregroundStyle(.tertiary)
                Spacer()
                Button {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showStorage.toggle() }
                } label: {
                    Image(systemName: "internaldrive").font(.system(size: 11))
                }
                .buttonStyle(.plain).foregroundStyle(showStorage ? .primary : .secondary)
                .help("Сховище: кеш і офлайн")
                .padding(.trailing, 8)
                Button("Вийти", action: onQuit)
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 14)
        }
        .frame(width: Layout.card.width)
    }

    @ViewBuilder private var listenStatus: some View {
        switch face.listenState {
        case .listening:
            Text(face.debug)
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .failed(let msg):
            VStack(alignment: .leading, spacing: 4) {
                Text("⚠ \(msg)").font(.system(size: 11)).foregroundStyle(.orange)
                Button("Відкрити налаштування доступу") { Listener.openPrivacySettings() }
                    .buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .off:
            EmptyView()
        }
    }

    private func reactionChip(_ title: String, _ options: [Reaction]) -> some View {
        Button { face.react(options) } label: {
            Text(title).font(.system(size: 11)).padding(.horizontal, 8).padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private func control(_ symbol: String, big: Bool = false) -> some View {
        Button {} label: {
            Image(systemName: symbol)
                .font(.system(size: big ? 26 : 18, weight: .semibold))
                .frame(width: big ? 52 : 36, height: big ? 52 : 36)
        }
        .buttonStyle(.plain)
    }

    private func moodChip(_ m: Mood) -> some View {
        let on = face.mood == m
        return Button { face.auto = false; face.setMood(m) } label: {
            Text("\(m.emoji) \(m.title)")
                .font(.system(size: 12, weight: on ? .semibold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
        }
        .buttonStyle(.plain)
        .glassEffect(on ? .regular.tint(m.style.color.opacity(0.45)).interactive() : .regular.interactive(),
                     in: .capsule)
    }
}
