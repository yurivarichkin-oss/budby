import Foundation

/// Мова інтерфейсу Budby: «uk» або «en». За замовчуванням — як у системі (українська → uk, інакше en).
enum AppLanguage {
    static var current: String {
        if let l = UserDefaults.standard.string(forKey: "language"), ["uk", "en"].contains(l) { return l }
        return Locale.preferredLanguages.first?.hasPrefix("uk") == true ? "uk" : "en"
    }
    static var isEnglish: Bool { current == "en" }
}

/// Переклад рядка інтерфейсу. Ключ — український текст; «%@» — місця для підстановок.
func L(_ key: String, _ args: String...) -> String {
    var s = AppLanguage.isEnglish ? (English.strings[key] ?? key) : key
    for a in args {
        guard let r = s.range(of: "%@") else { break }
        s.replaceSubrange(r, with: a)
    }
    return s
}
