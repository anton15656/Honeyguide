import Foundation
import NaturalLanguage

enum Antwortsprache {
    static let mindestWoerter = 3
    static let mindestSicherheit = 0.8

    static func code(fuer text: String, mac: String = Locale.preferredLanguages.first ?? "de") -> String {
        let macCode = basis(mac)
        let woerter = text.split(whereSeparator: { $0.isWhitespace || $0.isPunctuation }).filter { $0.contains(where: \.isLetter) }
        guard woerter.count >= mindestWoerter else { return macCode }
        let r = NLLanguageRecognizer()
        r.processString(text)
        guard let (sprache, p) = r.languageHypotheses(withMaximum: 3).max(by: { $0.value < $1.value }), p >= mindestSicherheit
        else { return macCode }
        return basis(sprache.rawValue)
    }

    static func zeile(fuer text: String, mac: String = Locale.preferredLanguages.first ?? "de") -> String? {
        let c = code(fuer: text, mac: mac)
        guard c != "de" else { return nil }
        return "Antwortsprache: \(name(c))"
    }

    static func name(_ code: String) -> String {
        Locale(identifier: "de_DE").localizedString(forLanguageCode: code) ?? code
    }

    private static func basis(_ kennung: String) -> String {
        String(kennung.split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? "de").lowercased()
    }
}
