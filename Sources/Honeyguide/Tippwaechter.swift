import Foundation

struct Tippwaechter: Sendable {
    enum Zeugnis: String, Sendable {
        case fertig
        case unfertig
        case nichts
    }

    enum Grund: String, Sendable {
        case enter
        case zeuge
        case abschluss
        case wirkung
        case takt
        case notnagel
    }

    enum Urteil: Equatable, Sendable {
        case warten(bis: Double?)
        case urteilen(Grund)
    }

    static let stilleFaktor = 1.5
    static let stilleMin = 0.6
    static let stilleMax = 2.5
    static let stilleErsteTaste = 1.0
    static let nachWirkung = 0.4
    static let notnagel = 8.0
    static let tastenJeVerworfen = 2

    let zeichen: Int
    let enter: Bool
    let enterErkannt: Bool
    private var enterUm: Double?
    private(set) var tasten: [Double] = []
    private(set) var verworfen = 0
    private var wirkungUm: Double?
    private var zeugnisse: [(urteil: Zeugnis, stand: Double)] = []

    init(text: String, enter: Bool, enterErkannt: Bool = false) {
        zeichen = text.count
        self.enter = enter
        self.enterErkannt = enterErkannt
    }

    var sperre: Int { zeichen + (enter ? 1 : 0) + Self.tastenJeVerworfen * verworfen }
    var offen: Bool { tasten.count >= sperre }

    var stille: Double {
        guard tasten.count >= 2, let erste = tasten.first, let letzte = tasten.last else { return Self.stilleErsteTaste }
        let mittel = (letzte - erste) / Double(tasten.count - 1)
        return min(Self.stilleMax, max(Self.stilleMin, Self.stilleFaktor * mittel))
    }

    mutating func taste(um zeit: Double) {
        tasten.append(zeit)
    }

    mutating func enterGedrueckt(um zeit: Double) {
        enterUm = zeit
    }

    mutating func wirkung(um zeit: Double) {
        wirkungUm = max(wirkungUm ?? zeit, zeit)
    }

    mutating func zeuge(_ urteil: Zeugnis, standVon zeit: Double) {
        guard let erste = tasten.first, zeit >= erste else { return }
        let stelle = zeugnisse.firstIndex { $0.stand > zeit } ?? zeugnisse.count
        zeugnisse.insert((urteil, zeit), at: stelle)
    }

    mutating func aufrufVerworfen(sperreWarOffen: Bool) {
        if sperreWarOffen { verworfen += 1 }
    }

    var letztesZeugnis: Zeugnis? {
        guard let letzte = tasten.last, let z = zeugnisse.last, z.stand >= letzte else { return nil }
        return z.urteil
    }

    func entscheide(jetzt: Double) -> Urteil {
        guard let letzte = tasten.last else { return .warten(bis: nil) }
        if enter, enterErkannt {
            if let e = enterUm, e >= letzte { return .urteilen(.enter) }
            return jetzt >= letzte + Self.notnagel ? .urteilen(.notnagel) : .warten(bis: letzte + Self.notnagel)
        }
        let frisch = zeugnisse.last.flatMap { $0.stand >= letzte ? $0 : nil }
        if enter {
            if tasten.count >= 2, let davor = zeugnisse.last(where: { $0.stand < letzte }),
               davor.stand >= tasten[tasten.count - 2], davor.urteil == .fertig, let f = frisch, f.urteil != .unfertig {
                return .urteilen(.abschluss)
            }
        } else if frisch?.urteil == .fertig {
            return .urteilen(.zeuge)
        }
        var termin = letzte + Self.notnagel
        var grund = Grund.notnagel
        let zeugeLiest = frisch.map { $0.urteil != .nichts } ?? false
        if offen, !zeugeLiest {
            let nachTakt = letzte + stille
            if nachTakt < termin {
                termin = nachTakt
                grund = .takt
            }
            if enter, let w = wirkungUm, w >= letzte {
                let nachWirkung = max(letzte + Self.nachWirkung, w)
                if nachWirkung < termin {
                    termin = nachWirkung
                    grund = .wirkung
                }
            }
        }
        return jetzt >= termin ? .urteilen(grund) : .warten(bis: termin)
    }

    enum Hinweis: Equatable, Sendable {
        case nein
        case warten(bis: Double)
        case jetzt(vorsichtig: Bool)
    }

    static let hinweisAb = 1.5

    func enterHinweis(jetzt: Double) -> Hinweis {
        guard enter, enterErkannt, let letzte = tasten.last else { return .nein }
        if let e = enterUm, e >= letzte { return .nein }
        let vorsichtig: Bool
        switch letztesZeugnis {
        case .fertig?:
            vorsichtig = false
        case .unfertig?:
            return .nein
        case .nichts?, nil:
            if zeugnisse.contains(where: { $0.urteil != .nichts }) || tasten.count < zeichen { return .nein }
            vorsichtig = true
        }
        let termin = letzte + max(Self.hinweisAb, stille)
        return jetzt >= termin ? .jetzt(vorsichtig: vorsichtig) : .warten(bis: termin)
    }
}

enum Tippvergleich {
    static func genau(_ text: String) -> String {
        String(String.UnicodeScalarView(text.lowercased().unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }))
    }

    static func kern(_ text: String) -> String {
        String(String.UnicodeScalarView(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }

    static func zeugnis(inhalt: String, erwartet: String) -> Tippwaechter.Zeugnis {
        let soll = genau(erwartet)
        guard !soll.isEmpty else { return .nichts }
        let ist = genau(inhalt)
        if ist.hasSuffix(soll) { return .fertig }
        if endetMitAnfang(ist, von: soll) || endetMitAnfang(kern(inhalt), von: kern(erwartet)) { return .unfertig }
        return .nichts
    }

    static func zeugnis(vorher: String, jetzt: String, erwartet: String) -> Tippwaechter.Zeugnis {
        let v = Array(genau(vorher)), j = Array(genau(jetzt)), s = Array(genau(erwartet))
        guard !s.isEmpty else { return .nichts }
        let (a, e) = bereich(v, j)
        guard a < e else { return .nichts }
        if e - a <= s.count {
            for p in max(0, e - s.count)...a where p + s.count <= j.count && Array(j[p..<(p + s.count)]) == s { return .fertig }
        }
        if e - a < s.count {
            for l in (e - a)..<s.count where l > 0 && l <= e && Array(j[(e - l)..<e]) == Array(s[..<l]) { return .unfertig }
        }
        let k = kern(String(j[a..<e])), ks = kern(erwartet)
        if !k.isEmpty, k.count < ks.count, ks.hasPrefix(k) { return .unfertig }
        return .nichts
    }

    static func bereich<T: Equatable>(_ vorher: [T], _ jetzt: [T]) -> (a: Int, e: Int) {
        var vorne = 0
        while vorne < vorher.count, vorne < jetzt.count, vorher[vorne] == jetzt[vorne] { vorne += 1 }
        var hinten = 0
        while hinten < vorher.count - vorne, hinten < jetzt.count - vorne, vorher[vorher.count - 1 - hinten] == jetzt[jetzt.count - 1 - hinten] { hinten += 1 }
        return (vorne, jetzt.count - hinten)
    }

    static func dazu(vorher: String, jetzt: String) -> String {
        let j = Array(jetzt)
        let (a, e) = bereich(Array(vorher), j)
        return String(j[a..<e])
    }

    private static func endetMitAnfang(_ ist: String, von soll: String) -> Bool {
        var anfang = soll
        while !anfang.isEmpty {
            anfang.removeLast()
            if !anfang.isEmpty, ist.hasSuffix(anfang) { return true }
        }
        return false
    }
}
