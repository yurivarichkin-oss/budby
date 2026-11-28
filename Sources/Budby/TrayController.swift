import AppKit
import SwiftUI

/// Хостинг SwiftUI, що не перехоплює кліки (їх отримує кнопка трею під ним).
final class PassthroughHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Обличчя в треї. Коли голова «відлипла», на її місці лишається ледь помітний контур.
struct TrayFace: View {
    @ObservedObject var face: FaceModel
    var body: some View {
        ZStack {
            Capsule().strokeBorder(.primary.opacity(face.isDetached ? 0.35 : 0), lineWidth: 1)
            FaceView(face: face, compact: true)
                .opacity(face.isDetached ? 0 : 1)
                .scaleEffect(face.isDetached ? 0.6 : 1)
        }
        .frame(width: Layout.trayFace.width, height: Layout.trayFace.height)
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: face.isDetached)
        // спокійний робот у треї — кліпання й погляди без плавної анімації: macOS робить знімок іконки
        // для кожного кадру (дзеркала рядка меню на інших екранах), тож так у рази дешевше
        .transaction { if !face.lively && !face.isDetached { $0.animation = nil } }
    }
}

/// Прозоре вікно без рамки над усім, включно з рядком меню.
final class FacePanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(origin: .zero, size: Layout.panelSize),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isMovable = false
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { true }

    /// У застосунку з трею нема меню «Редагування» — тож ⌘C/⌘V/⌘X/⌘A/⌘Z обробляємо самі.
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
              let key = e.charactersIgnoringModifiers?.lowercased() else { return super.performKeyEquivalent(with: e) }
        let action: Selector? = switch key {
        case "v": #selector(NSText.paste(_:))
        case "c": #selector(NSText.copy(_:))
        case "x": #selector(NSText.cut(_:))
        case "a": #selector(NSText.selectAll(_:))
        case "z": Selector(("undo:"))
        default: nil
        }
        if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
        return super.performKeyEquivalent(with: e)
    }
}

final class TrayController: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: 38)
    private let face: FaceModel
    private let player: AppPlayer
    private let spotify: SpotifyLibrary
    private let local: LocalLibrary
    private let sleep: SleepTimer
    private let lyrics: Lyrics
    private let updater: Updater
    private let state = PanelState()
    private lazy var panel: FacePanel = {
        let p = FacePanel()
        p.contentView = NSHostingView(rootView: PanelView(face: face, state: state, player: player, spotify: spotify, onQuit: { NSApp.terminate(nil) })
            .environmentObject(player)
            .environmentObject(sleep)
            .environmentObject(lyrics)
            .environmentObject(updater)
            .environmentObject(local))
        return p
    }()
    private var monitors: [Any] = []
    private var cursorTimer: Timer?
    private var isOpen = false

    init(face: FaceModel, player: AppPlayer, spotify: SpotifyLibrary, local: LocalLibrary, sleep: SleepTimer, lyrics: Lyrics,
         updater: Updater) {
        self.updater = updater
        self.sleep = sleep
        self.lyrics = lyrics
        self.face = face
        self.player = player
        self.spotify = spotify
        self.local = local
        super.init()
        guard let button = item.button else { return }
        let host = PassthroughHostingView(rootView: TrayFace(face: face))
        host.frame = button.bounds
        host.autoresizingMask = [.width, .height]
        button.addSubview(host)
        button.target = self
        button.action = #selector(clicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
        } else if isOpen {
            close()
        } else if Date().timeIntervalSince(lastClose) > 0.4 {
            // щойно сховали цим самим кліком — не відкриваємо знову
            open()
        }
    }

    private var lastClose = Date.distantPast

    private var iconScreenRect: NSRect {
        guard let b = item.button, let w = b.window else { return .zero }
        return w.convertToScreen(b.convert(b.bounds, to: nil)).insetBy(dx: -2, dy: -2)
    }

    private func showMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: isOpen ? L("Сховати") : L("Відкрити"), action: #selector(toggle), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: L("Вийти з Budby"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    @objc private func toggle() { isOpen ? close() : open() }

    /// Відкрити панель (наприклад, на першому запуску).
    func show() { if !isOpen { open() } }

    // MARK: - Відкриття: голова «відлипає» з трею й розростається

    private func open() {
        guard let button = item.button, let bw = button.window, let screen = bw.screen else { return }
        let icon = bw.convertToScreen(button.convert(button.bounds, to: nil))
        let size = Layout.panelSize
        // панель — одразу під рядком меню: іконка в треї лишається доступною для кліку
        var x = icon.midX - size.width / 2
        x = min(max(x, screen.frame.minX + 6), screen.frame.maxX - size.width - 6)
        let top = min(icon.minY, screen.visibleFrame.maxY)
        let frame = NSRect(x: x, y: top - size.height, width: size.width, height: size.height)

        // голова «виринає» з-під іконки
        state.iconCenter = CGPoint(x: icon.midX - frame.minX, y: Layout.trayFace.height / 2 + 2)
        state.topInset = 6
        state.expanded = false
        state.visible = true

        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        panel.makeKey()
        isOpen = true
        face.isDetached = true

        DispatchQueue.main.async { [self] in
            withAnimation(.spring(response: 0.55, dampingFraction: 0.74)) { state.expanded = true }
        }
        MainActor.assumeIsolated { player.refresh(ifOlderThan: 30) }   // свіжі лайки при відкритті
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.face.panelOpened() }
        installMonitors()
        // курсор у межах панелі — робот за ним стежить (~30 разів/с)
        cursorTimer = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] _ in
            self?.trackCursor()
        }
    }

    private func trackCursor() {
        let m = NSEvent.mouseLocation
        let card = cardRect.offsetBy(dx: panel.frame.minX, dy: panel.frame.minY)
        guard isOpen, card.contains(m) else { face.cursorMoved(nil); return }
        // центр обличчя: зверху картки, під відступом
        let center = NSPoint(x: card.midX, y: card.maxY - 30 - Layout.bigFace.height / 2)
        face.cursorMoved(CGPoint(x: m.x - center.x, y: m.y - center.y))
    }

    private func close() {
        guard isOpen else { return }
        isOpen = false
        lastClose = Date()
        cursorTimer?.invalidate()
        cursorTimer = nil
        face.cursorMoved(nil)
        removeMonitors()
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { state.expanded = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) { [self] in
            guard !isOpen else { return }
            panel.orderOut(nil)
            state.visible = false   // схована панель нічого не малює
            face.isDetached = false   // голова повертається на місце
        }
    }

    private func installMonitors() {
        // клік деінде — ховаємо панель
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            guard let self else { return }
            // клік по самій іконці в треї macOS теж повідомляє як «клік деінде» —
            // його обробить кнопка (згорне панель), інакше панель сховалась би й одразу відкрилась знову
            if self.iconScreenRect.contains(NSEvent.mouseLocation) { return }
            self.close()
        }) { monitors.append(m) }
        // Esc
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            if e.keyCode == 53 { self?.close(); return nil }
            return e
        }) { monitors.append(m) }
        // клік у прозорій частині панелі (зокрема там, де іконка в треї) — теж ховаємо
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] e in
            guard let self, e.window === self.panel else { return e }
            if !self.cardRect.contains(e.locationInWindow) { self.close(); return nil }
            return e
        }) { monitors.append(m) }
    }

    /// Картка в координатах вікна панелі (початок — знизу зліва).
    private var cardRect: NSRect {
        let size = Layout.panelSize, card = Layout.card
        let h = Layout.card.height
        return NSRect(x: (size.width - card.width) / 2, y: size.height - state.topInset - h,
                      width: card.width, height: h)
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }
}
