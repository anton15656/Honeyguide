import Foundation

func L(_ english: String, _ arguments: CVarArg...) -> String {
    let text = Localization.bundle.localizedString(forKey: english, value: english, table: nil)
    return arguments.isEmpty ? text : String(format: text, locale: Localization.locale, arguments: arguments)
}

enum Localization {
    static let bundle = Bundle.main
    static let language = Bundle.main.preferredLocalizations.first ?? "en"
    static var locale: Locale { Locale(identifier: language == "de" ? "de_DE" : "en_US") }
}

enum Sprachwahl: String, CaseIterable, Sendable {
    case mac, en, de

    var titel: String {
        switch self {
        case .mac: return L("Like the Mac")
        case .en: return "English"
        case .de: return "Deutsch"
        }
    }

    nonisolated(unsafe) static var speicher: UserDefaults = .standard
    nonisolated(unsafe) static var bereich: String? = Bundle.main.bundleIdentifier
    private static let schluessel = "AppleLanguages"

    static var gespeichert: Sprachwahl {
        guard let b = bereich, let liste = speicher.persistentDomain(forName: b)?[schluessel] as? [String], let erste = liste.first
        else { return .mac }
        return Sprachwahl(rawValue: String(erste.prefix(2))) ?? .mac
    }

    static func setzen(_ w: Sprachwahl) {
        if w == .mac { speicher.removeObject(forKey: schluessel) } else { speicher.set([w.rawValue], forKey: schluessel) }
    }

    static let beimStart = gespeichert
}
