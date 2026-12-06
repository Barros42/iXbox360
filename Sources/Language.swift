// Os idiomas do app: português do Brasil (o original, que está no código), inglês e espanhol (en.lproj e es.lproj,
// gerados pelo build.sh a partir de Localization/). Sem escolha nos Ajustes, segue o idioma do macOS.
// Só depende do Foundation, para poder ser testado fora do app.

import Foundation

enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case portuguese = "pt-BR"
    case english = "en-US"
    case spanish = "es-ES"

    var id: String { rawValue }

    /// Para a lista dos Ajustes: cada idioma no próprio idioma (não se traduz).
    var displayName: String {
        switch self {
        case .system: return String(localized: "Automático (idioma do sistema)")
        case .portuguese: return "Português (Brasil)"
        case .english: return "English (US)"
        case .spanish: return "Español (España)"
        }
    }

    /// pt, en ou es de um código como "pt-BR", "en", "es_MX"; nil se não for um dos três.
    init?(code: String) {
        switch code.lowercased().prefix(2) {
        case "pt": self = .portuguese
        case "en": self = .english
        case "es": self = .spanish
        default: return nil
        }
    }

    /// O idioma em que o app está agora: o que o macOS escolheu entre as traduções que vêm no app.
    /// Sem as traduções (os testes, compilados fora do app), é o português.
    static var current: AppLanguage {
        guard hasTranslations else { return .portuguese }
        return Bundle.main.preferredLocalizations.first.flatMap(AppLanguage.init(code:)) ?? .english
    }

    /// O escolhido nos Ajustes do app; .system quando segue o macOS.
    static var chosen: AppLanguage {
        get {
            guard let id = Bundle.main.bundleIdentifier,
                  let list = UserDefaults.standard.persistentDomain(forName: id)?[languagesKey] as? [String],
                  let first = list.first else { return .system }
            return AppLanguage(code: first) ?? .system
        }
        set {
            if newValue == .system {
                UserDefaults.standard.removeObject(forKey: languagesKey)
            } else {
                UserDefaults.standard.set([newValue.rawValue], forKey: languagesKey)
            }
        }
    }

    /// Em que idioma o app abre com a escolha que está nos Ajustes (para saber se precisa reabrir).
    static var nextLaunch: AppLanguage {
        guard hasTranslations else { return .portuguese }
        let preferences = UserDefaults.standard.stringArray(forKey: languagesKey) ?? Locale.preferredLanguages
        let match = Bundle.preferredLocalizations(from: Bundle.main.localizations, forPreferences: preferences)
        return match.first.flatMap(AppLanguage.init(code:)) ?? .english
    }

    /// O idioma do catálogo da Xbox Live, em ordem: o do app e, se não tiver o jogo, o inglês.
    static var catalogLocales: [String] {
        switch current {
        case .english, .system: return ["en-US"]
        case .portuguese: return ["pt-BR", "en-US"]
        case .spanish: return ["es-ES", "en-US"]
        }
    }

    /// Para datas: "9 de novembro de 2010", "November 9, 2010", "9 de noviembre de 2010".
    static var locale: Locale {
        switch current {
        case .english, .system: return Locale(identifier: "en_US")
        case .portuguese: return Locale(identifier: "pt_BR")
        case .spanish: return Locale(identifier: "es_ES")
        }
    }

    private static let languagesKey = "AppleLanguages"

    /// As traduções vêm em es.lproj (o espanhol nunca é o idioma de desenvolvimento, então a pasta é sempre de verdade).
    private static var hasTranslations: Bool {
        Bundle.main.localizations.contains { $0.lowercased().hasPrefix("es") }
    }
}
