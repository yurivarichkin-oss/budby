import ServiceManagement

/// Автозапуск Budby при вході в систему (стандартний механізм macOS «Об'єкти входу»).
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
    static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    static func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            // macOS може вимагати підтвердження в Параметрах — тоді покажемо кнопку
        }
    }

    static func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}
