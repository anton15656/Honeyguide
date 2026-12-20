import Foundation

struct Aufgabenstand: Sendable {
    enum Nachweis: String, Sendable {
        case gesehen
        case duSagst = "du_sagst_erledigt"
        case uebersprungen
    }

    struct Erledigt: Sendable, Equatable {
        var text: String
        var nachweis: Nachweis
        var karte: Int
    }

    struct Wort: Sendable, Equatable {
        var text: String
        var zurKarte: String?
        var karte: Int?
    }

    let ziel: String
    let antwortsprache: String?
    var vorbild = false
    static let vorbildZeile = "Vorbild: Das Bild vor dem Bildschirm hat der Nutzer mitgegeben. So soll das Ergebnis aussehen. Marken und Pixel gelten nur für den Bildschirm."
    private(set) var erledigt: [Erledigt] = []
    private(set) var worte: [Wort] = []
    var karte: (nr: Int, text: String, ausgefuehrt: Bool)?

    init(ziel: String) { self.ziel = ziel; antwortsprache = Antwortsprache.zeile(fuer: ziel) }

    mutating func erledigt(_ text: String, karte: Int, nachweis: Nachweis) {
        erledigt.append(Erledigt(text: text, nachweis: nachweis, karte: karte))
    }

    mutating func gesagt(_ text: String) {
        worte.append(Wort(text: text, zurKarte: karte?.text, karte: karte?.nr))
    }

    mutating func karteBenennen(_ nr: Int, _ text: String) {
        if karte?.nr == nr { karte?.text = text }
        for i in worte.indices where worte[i].karte == nr { worte[i].zurKarte = text }
    }

    func zeilen() -> [String] {
        var z = ["Ziel: \(ziel)"] + (antwortsprache.map { [$0] } ?? []) + (vorbild ? [Self.vorbildZeile] : []) + [""]
        if erledigt.isEmpty {
            z.append("Schon erledigt: noch nichts.")
        } else {
            z.append("Schon erledigt:")
            z += erledigt.enumerated().map { "\($0.offset + 1). \($0.element.text)\(Self.zusatz($0.element.nachweis))" }
        }
        if !worte.isEmpty {
            z += ["", "Das hat er unterwegs gesagt, wörtlich:"]
            z += worte.map { w in w.zurKarte.map { "- Zur Karte „\($0)“: „\(w.text)“" } ?? "- „\(w.text)“" }
        }
        return z
    }

    static func zusatz(_ n: Nachweis) -> String {
        switch n {
        case .gesehen: return ""
        case .duSagst: return " (laut ihm selbst gemacht, die App hat es nicht gesehen)"
        case .uebersprungen: return " (übersprungen, auf seinen Wunsch)"
        }
    }

    func fuerAntwort() -> String {
        var z = ["Du begleitest ihn gerade Schritt für Schritt durch eine Aufgabe."] + zeilen()
        if let k = karte, !erledigt.contains(where: { $0.karte == k.nr }) {
            z += ["", k.ausgefuehrt ? "Den Schritt, den du ihm zuletzt gezeigt hast, hat er eben ausgeführt: „\(k.text)“. Den nächsten sucht die App gerade."
                                    : "Der Schritt, den du ihm gerade zeigst: „\(k.text)“. Ausgeführt hat er ihn noch nicht."]
        }
        return z.joined(separator: "\n")
    }
}

enum Begleitsatz: String, CaseIterable, Sendable {
    case weiter = "Weiter"
    case pause = "Pause"
    case selbstGemacht = "Hab ich selbst gemacht"
    case ueberspringen = "Überspringen"
    case findeNicht = "Finde ich nicht"
    case beenden = "Beenden"

    var titel: String {
        switch self {
        case .weiter: return L("Next")
        case .pause: return L("Pause")
        case .selbstGemacht: return L("I did it myself")
        case .ueberspringen: return L("Skip")
        case .findeNicht: return L("Can't find it")
        case .beenden: return L("Stop")
        }
    }

    static func erkennen(_ text: String) -> Begleitsatz? {
        let sauber = text.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: ".!?…"))
            .trimmingCharacters(in: .whitespaces).lowercased()
        return allCases.first { $0.rawValue.lowercased() == sauber || $0.titel.lowercased() == sauber }
    }

}

@MainActor
final class Begleitgespraech {
    enum Folge: Equatable {
        case frage(Int)
        case satz(Begleitsatz)
    }

    weak var begleiter: Begleiter?
    private(set) var feldOffen = false
    private(set) var fensterOffen = false
    private(set) var frage = 0

    init(_ begleiter: Begleiter?) { self.begleiter = begleiter }

    func feldAuf() {
        feldOffen = true
        begleiter?.anhalten(.frage)
    }

    func feldZu() {
        feldOffen = false
        if !fensterOffen { begleiter?.loesen(.frage) }
    }

    @discardableResult
    func senden(_ text: String) -> Folge {
        feldOffen = false
        if let satz = Begleitsatz.erkennen(text), let b = begleiter {
            b.sagen(satz)
            if satz == .pause {
                if !fensterOffen { b.loesen(.frage) }
            } else {
                fensterOffen = false
            }
            return .satz(satz)
        }
        begleiter?.gesagt(text)
        frage += 1
        fensterOffen = true
        return .frage(frage)
    }

    func gilt(_ nummer: Int) -> Bool { nummer == frage && fensterOffen }

    func fensterZu() {
        fensterOffen = false
        if !feldOffen { begleiter?.loesen(.frage) }
    }
}

extension Begleittext {
    static func seitPause(eingaben: Bool, veraendert: Bool) -> String {
        let getan = eingaben ? "hat er im Programm etwas getan" : "hat er im Programm nichts getan"
        let bild = veraendert ? (eingaben ? "und das Bild hat sich verändert" : "aber das Bild hat sich verändert")
                              : (eingaben ? "aber das Bild ist gleich geblieben" : "und das Bild ist gleich geblieben")
        return "Seit er die Begleitung angehalten hat, \(getan), \(bild)."
    }

    static let nochNichtAusgefuehrt = "Diesen Schritt hatte er noch nicht ausgeführt, als er die Begleitung angehalten hat."
    static let kurzVorPause = "Kurz bevor er die Begleitung angehalten hat, hat er etwas getan. Ob das dieser Schritt war, hat die App nicht mehr geprüft."
    static let obDieserSchritt = "Ob er dabei diesen Schritt ausgeführt hat, weiß die App nicht."
    static let danachAngehalten = "Danach hat er die Begleitung angehalten."
}
