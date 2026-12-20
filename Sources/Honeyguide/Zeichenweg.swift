import Foundation

enum Zeichenweg {

    static let zusatzA = "- Zusammenhänge, Abläufe, Ebenen: zeichne die Beziehung an den echten Stellen, `pfeil <von> > <nach> \"was passiert\"` "
        + "zwischen ihnen, `notiz` für kurze Schilder. Eine Beziehung je Karte, in der Reihenfolge, in der man es verstehen muss. "
        + "Kein eigenes Diagramm: Die echten Stellen sind das Bild."
    static let strichC = " · `zuerst <stelle> \"Klick\"` er muss das erst öffnen"
    static let zusatzC = "- Muss er erst etwas öffnen oder anklicken, damit das Nächste zu sehen ist: als letzte Karte `zuerst <stelle> \"Klick\"` "
        + "mit dem, was er tun soll, dann hör auf. Die App wartet auf seinen Klick und schickt dir das neue Bild; dann machst du mit der "
        + "nächsten Karte weiter, ohne zu wiederholen."

    private static let ankerGutZeigen = "- „Erkläre das“: erst `klammer` um die Blöcke zur Orientierung, dann Stelle für Stelle hinein, in der Reihenfolge, in der es abläuft.\n"
    private static let ankerStriche = "`frei <stelle> > <stelle> > …`."

    static func anleitung(basis: String) -> String? {
        guard basis.contains(ankerGutZeigen), basis.contains(ankerStriche) else { return nil }
        let text = basis.replacingOccurrences(of: ankerStriche, with: String(ankerStriche.dropLast()) + strichC + ".")
        return text.replacingOccurrences(of: ankerGutZeigen, with: ankerGutZeigen + zusatzA + "\n" + zusatzC + "\n")
    }
}
