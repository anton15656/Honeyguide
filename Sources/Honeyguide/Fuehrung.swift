import Foundation

struct FuehrungsSchritt: Sendable {
    var striche: [StiftBefehl] = []
    var text = ""
    var geschlossen = false
}

enum Fuehrung {
    static func schritte(aus rohtext: String, amEnde: Bool) -> [FuehrungsSchritt] {
        var zeilen = rohtext.components(separatedBy: "\n")
        var schritte: [FuehrungsSchritt] = []
        var offeneZeile: String?
        if !amEnde, let letzte = zeilen.popLast(), !letzte.isEmpty { offeneZeile = letzte }
        func anhaengen(_ zeile: String) {
            if schritte.isEmpty { schritte.append(FuehrungsSchritt()) }
            schritte[schritte.count - 1].text += zeile + "\n"
        }
        for zeile in zeilen {
            let sauber = zeile.trimmingCharacters(in: .whitespaces)
            let ohneZeichen = sauber.filter { $0 != "*" && $0 != "`" }
            if ohneZeichen.uppercased().hasPrefix("BRAUCHE:") { continue }
            if ohneZeichen.hasPrefix("✎") {
                guard let befehl = StiftSprache.lesen(sauber) else { continue }
                let textDa = schritte.last.map { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? true
                if textDa {
                    if !schritte.isEmpty { schritte[schritte.count - 1].geschlossen = true }
                    schritte.append(FuehrungsSchritt())
                }
                schritte[schritte.count - 1].striche.append(befehl)
            } else {
                anhaengen(zeile)
            }
        }
        if let offeneZeile {
            let ohneZeichen = offeneZeile.trimmingCharacters(in: .whitespaces).filter { $0 != "*" && $0 != "`" }
            if !ohneZeichen.hasPrefix("✎"), !ohneZeichen.uppercased().hasPrefix("BRAUCHE"), ohneZeichen.count > 8 || schritte.last?.text.isEmpty == false {
                anhaengen(offeneZeile)
            }
        }
        for i in schritte.indices {
            schritte[i].text = schritte[i].text.replacingOccurrences(of: "\n\n\n+", with: "\n\n", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        schritte.removeAll { $0.striche.isEmpty && $0.text.isEmpty }
        if amEnde, !schritte.isEmpty { schritte[schritte.count - 1].geschlossen = true }
        return schritte
    }
}
