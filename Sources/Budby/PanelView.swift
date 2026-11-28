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

    /// Розмір панелі сталий — однаковий на всіх вкладках, у налаштуваннях і на першому запуску.
    static func cardHeight(extras: Bool = false, appTab: Bool = false) -> CGFloat { Layout.card.height }
}

enum Layout {
    static let panelSize = CGSize(width: 360, height: 760)
    static let card = CGSize(width: 312, height: 700)
    static let cardRadius: CGFloat = Design.cardRadius
    /// Відступ міні-плеєра від країв картки (збоку й знизу однаковий — тоді кути концентричні).
    static let miniInset: CGFloat = 10
    static let trayFace = CGSize(width: 30, height: 18)
    static let bigFace = CGSize(width: 220, height: 124)
}

struct PanelView: View {
    @ObservedObject var face: FaceModel
    @ObservedObject var state: PanelState
    @ObservedObject var player: AppPlayer
    @ObservedObject var spotify: SpotifyLibrary
    @EnvironmentObject var local: LocalLibrary
    @AppStorage("onboarded") private var onboarded = false
    @AppStorage("language") private var language = AppLanguage.current
    @AppStorage("mixUsed") private var mixUsed = false
    @State private var showSettings = false
    @Namespace private var tabsNS
    /// Хмаринки думок із настроями (10 с після того, як робот увімкнув добірку).
    @State private var cloudsVisible = false
    @State private var cloudsToken = 0
    @State private var cloudsSlowFade = true
    var onQuit: () -> Void
    @State private var showExtras = false

    private var expandedCard: CGSize {
        Layout.card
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
                    .help(L("Тицни — підберу музику під твій смак"))
                    .overlay {
                        if ex {
                            ThoughtClouds(visible: cloudsVisible, seed: cloudsToken, slowFade: cloudsSlowFade) { pickMood($0) }
                        }
                    }
                    .padding(.top, ex ? 30 : 0)

                if ex {
                    details
                        .padding(.top, 30 + Layout.bigFace.height + 18)
                        .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .top)))
                }
            }
            .frame(width: cardSize.width, height: cardSize.height, alignment: .top)
            .glassEffect(.regular, in: .rect(cornerRadius: ex ? Layout.cardRadius : 9))
            .position(center)
        }
        .frame(width: Layout.panelSize.width, height: Layout.panelSize.height)
        .id(language)   // інша мова — панель перемальовується з новими текстами
        .onChange(of: face.playerTab, initial: true) { _, t in state.appTab = t != .browser }
        // вкладки лише під'єднаних сервісів; зникла поточна — переходимо на наявну
        .onChange(of: player.state, initial: true) { _, s in face.youtubeConnected = s != .disconnected }
        .onChange(of: tabsKey, initial: true) { _, _ in
            let tabs = visibleTabs
            if face.availableTabs != tabs { face.availableTabs = tabs }
            if !tabs.contains(face.playerTab) { face.playerTab = tabs.first ?? .browser }
        }
        .onChange(of: onboarded, initial: true) { _, o in if !o { state.appTab = true } }
        .onChange(of: showSettings) { _, s in
            state.appTab = s || face.playerTab != .browser
            state.extrasOpen = false   // налаштування не збільшують вікно
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: face.playerTab)
    }

    private var visibleTabs: [FaceModel.PlayerTab] {
        var t: [FaceModel.PlayerTab] = []
        t.append(.app)   // YouTube, а без нього — «Бібліотека» на Mac
        if spotify.state != .remote { t.append(.spotify) }
        t.append(.browser)
        return t
    }

    private var tabsKey: String { visibleTabs.map { "\($0)" }.joined() }

    /// Тицнули на робота: аналізує, що ти слухаєш, і вмикає добірку «✨ Від Budby».
    private func suggest() {
        guard player.state == .ready else {
            // без YouTube Music — перемішуємо твою власну музику
            let mine = local.files + local.downloaded
            face.playerTab = .app
            if mine.isEmpty { face.react(.huh) } else { face.react(.gotIt); player.playShuffled(mine) }
            return
        }
        guard !player.makingMix else { return }
        mixUsed = true
        face.react(.thinking)
        Task {
            let ok = await player.makeMix()
            face.react(ok ? .gotIt : .oops)
            if ok {
                face.playerTab = .app
                try? await Task.sleep(for: .seconds(1.4))   // спершу «тримай!», потім хмаринки
                showClouds()
            }
        }
    }

    /// Хмаринки з'являються на 10 с; якщо нічого не обрали — дуже плавно розчиняються.
    private func showClouds() {
        cloudsToken += 1   // новий показ — нова розкладка
        let token = cloudsToken
        cloudsSlowFade = true
        cloudsVisible = true
        Task {
            try? await Task.sleep(for: .seconds(12))
            guard cloudsToken == token else { return }
            cloudsVisible = false   // кожна хмаринка розчиняється сама, повільно й не одночасно
        }
    }

    /// Обрали настрій — робот перебудовує добірку під нього.
    private func pickMood(_ m: MixMood) {
        cloudsSlowFade = false
        cloudsVisible = false   // розкладка лишається тією ж — хмаринки зникають на своїх місцях
        face.react(.thinking)
        Task {
            let ok = await player.makeMix(mood: m)
            if ok { face.comment(.moodPicked(m), force: true) } else { face.react(.oops) }
        }
    }

    private var details: some View {
        VStack(spacing: 16) {
            if !onboarded {
                OnboardingView(player: player, spotify: spotify, face: face) { onboarded = true }
                    .padding(.horizontal, 22)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else if showSettings {
                SettingsView(player: player, spotify: spotify, face: face) {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showSettings = false }
                }
                .padding(.horizontal, 22)
                .frame(maxHeight: .infinity, alignment: .top)
                .transition(.opacity)
            } else {
                if !mixUsed && player.state == .ready {
                    Text(L("👆 Тицни на мене — підберу музику під твій смак"))
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                        .padding(.top, -8)
                }
                Group {
                    switch face.playerTab {
                    case .browser: ExternalPlayerView(face: face)
                    case .spotify: SpotifyView(lib: spotify, face: face)
                    case .app: AppPlayerView(player: player)
                    }
                }
                .padding(.horizontal, 22)
                .frame(maxHeight: .infinity, alignment: .top)
                .transition(.opacity)
            }

            listenStatus.padding(.horizontal, 22)


            let showMini = showSettings || !onboarded || !MiniPlayer.mainPlayerVisible(face, player)
            let tabsShown = onboarded && !showSettings
            // є міні-плеєр — вкладки стоять над ним; нема — з'їжджають на його місце, поруч із ⚙️
            // відтворення й гучність — прямо над вкладками
            if tabsShown {
                TransportBar(face: face, player: player)
                    .transition(.opacity)
                VolumeBar(face: face, player: player)
                    .padding(.bottom, -4)
                    .transition(.opacity)
            }
            if tabsShown && showMini {
                PlayerTabs(face: face)
                    .matchedGeometryEffect(id: "tabs", in: tabsNS)
                    .padding(.bottom, -6)
            }

            HStack(spacing: 10) {
                if tabsShown && !showMini && face.availableTabs.count > 1 {
                    PlayerTabs(face: face, fill: true)
                        .matchedGeometryEffect(id: "tabs", in: tabsNS)
                } else if showMini {
                    MiniPlayer(face: face, player: player) { tab in
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                            showSettings = false
                            face.playerTab = tab
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                } else {
                    Spacer()
                }
                // кнопка налаштувань: велика скляна кругла, натискається вся
                ZStack {
                    Circle().fill(Color.white.opacity(0.001))
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(showSettings ? .primary : .secondary)
                        .rotationEffect(.degrees(showSettings ? 90 : 0))
                }
                .frame(width: 34, height: 34)
                .glassEffect(.regular.interactive(), in: .circle)
                .contentShape(Circle())
                .onTapGesture {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showSettings.toggle() }
                    if showSettings { face.comment(.settings, chance: 0.35) }
                }
                .help(L("Налаштування"))
            }
            .padding(showMini ? 10 : 0)
            // концентричні кути: радіус = радіус картки − відступ (однаковий збоку й знизу)
            .glassEffect(showMini ? .regular : .identity,
                         in: .rect(cornerRadius: Layout.cardRadius - Layout.miniInset, style: .continuous))
            .padding(.horizontal, showMini ? Layout.miniInset : 22)
            .padding(.bottom, Layout.miniInset)
            .animation(.spring(response: 0.4, dampingFraction: 0.85), value: showMini)
        }
        .frame(width: Layout.card.width)
    }

    @ViewBuilder private var listenStatus: some View {
        switch face.listenState {
        case .listening, .off:
            EmptyView()
        case .failed(let msg):
            VStack(alignment: .leading, spacing: 4) {
                Text("⚠ \(msg)").font(.system(size: 11)).foregroundStyle(.orange)
                TextAction(L("Відкрити налаштування доступу"), tint: .accentColor) { Listener.openPrivacySettings() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func reactionChip(_ title: String, _ options: [Reaction]) -> some View {
        Button { face.react(options) } label: {
            Text(title).font(.system(size: 11)).padding(.horizontal, 8).padding(.vertical, 4)
        }
        .buttonStyle(.budby)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private func control(_ symbol: String, big: Bool = false) -> some View {
        Button {} label: {
            Image(systemName: symbol)
                .font(.system(size: big ? 26 : 18, weight: .semibold))
                .frame(width: big ? 52 : 36, height: big ? 52 : 36)
        }
        .buttonStyle(.budby)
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
        .buttonStyle(.budby)
        .glassEffect(on ? .regular.tint(m.style.color.opacity(0.45)).interactive() : .regular.interactive(),
                     in: .capsule)
    }
}
