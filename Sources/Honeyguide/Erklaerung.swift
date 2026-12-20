import AppKit

enum StiftFarbe {
    static func ns(_ name: String?) -> NSColor { roh(Einstellungen.farbname(name)) }

    static func roh(_ name: String?) -> NSColor {
        switch name {
        case "rot": return NSColor(srgbRed: 1.00, green: 0.42, blue: 0.42, alpha: 1)
        case "gruen", "grün": return NSColor(srgbRed: 0.36, green: 0.84, blue: 0.54, alpha: 1)
        case "blau": return NSColor(srgbRed: 0.42, green: 0.71, blue: 1.00, alpha: 1)
        case "gelb": return NSColor(srgbRed: 1.00, green: 0.84, blue: 0.40, alpha: 1)
        case "lila": return NSColor(srgbRed: 0.76, green: 0.62, blue: 1.00, alpha: 1)
        default: return NSColor(srgbRed: 1.00, green: 0.72, blue: 0.30, alpha: 1)
        }
    }
}

struct ErklaerBlock: Identifiable, Equatable, Sendable {
    enum Kastenart: String, Sendable { case merke, achtung, tipp, beispiel }
    enum Art: Equatable, Sendable {
        case ueberschrift(String)
        case absatz(String)
        case liste([ListenPunkt])
        case tabelle(kopf: [String], zeilen: [[String]])
        case code(sprache: String, text: String)
        case kasten(Kastenart, String)
    }
    struct ListenPunkt: Equatable, Sendable {
        var marke: String
        var text: String
    }
    let id: Int
    let art: Art
}

struct ErklaerKarte: Identifiable, Equatable, Sendable {
    let id: Int
    var titel: String?
    var bloecke: [ErklaerBlock]
    var farbe: String?
    var stellen: [String: String?] = [:]
}

enum Erklaerung {

    static func karte(aus s: FuehrungsSchritt, nummer: Int, amEnde: Bool) -> ErklaerKarte {
        var bloecke = self.bloecke(s.text, amEnde: amEnde)
        var titel: String?
        if case .ueberschrift(let t)? = bloecke.first?.art {
            titel = t
            bloecke.removeFirst()
        }
        var stellen: [String: String?] = [:]
        for b in s.striche {
            let farbe = b.art == "tausch" ? "rot" : b.farbe
            for anker in b.anker {
                if let t = zitat(in: anker) { stellen[t] = .some(farbe) }
            }
            if b.art == "tausch", let neu = b.texte.first { stellen[neu] = .some("gruen") }
        }
        let zeichen = s.striche.last { $0.art != "klammer" } ?? s.striche.first
        return ErklaerKarte(id: nummer, titel: titel, bloecke: bloecke, farbe: zeichen?.art == "tausch" ? "rot" : zeichen?.farbe, stellen: stellen)
    }

    private static func zitat(in anker: String) -> String? {
        guard let von = anker.firstIndex(of: "\""), let bis = anker.lastIndex(of: "\""), von < bis else { return nil }
        let t = String(anker[anker.index(after: von)..<bis])
        return t.isEmpty ? nil : t
    }

    static func bloecke(_ text: String, amEnde: Bool) -> [ErklaerBlock] {
        let zeilen = text.components(separatedBy: "\n")
        var arten: [ErklaerBlock.Art] = []
        var absatz: [String] = []
        func absatzSchliessen() {
            guard !absatz.isEmpty else { return }
            arten.append(.absatz(absatz.joined(separator: " ")))
            absatz = []
        }
        var i = 0
        while i < zeilen.count {
            let zeile = zeilen[i]
            let sauber = zeile.trimmingCharacters(in: .whitespaces)
            if sauber.hasPrefix("```") {
                absatzSchliessen()
                let sprache = String(sauber.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                i += 1
                while i < zeilen.count, !zeilen[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(zeilen[i])
                    i += 1
                }
                i += 1
                if code.last == "" { code.removeLast() }
                arten.append(.code(sprache: sprache, text: code.joined(separator: "\n")))
                continue
            }
            if sauber.hasPrefix("|") {
                absatzSchliessen()
                var teil: [String] = []
                while i < zeilen.count, zeilen[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    teil.append(zeilen[i].trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                let reichtBisEnde = i >= zeilen.count
                if !amEnde, reichtBisEnde, let letzte = teil.last, !letzte.hasSuffix("|") || teil.count == 1 { teil.removeLast() }
                if teil.count >= 2, istTrennzeile(teil[1]) {
                    let kopf = zellen(teil[0])
                    let reihen = teil.dropFirst(2).map { reihe -> [String] in
                        var z = zellen(reihe)
                        while z.count < kopf.count { z.append("") }
                        return Array(z.prefix(kopf.count))
                    }
                    arten.append(.tabelle(kopf: kopf, zeilen: reihen))
                } else if amEnde || !reichtBisEnde {
                    arten.append(.absatz(teil.joined(separator: " ")))
                }
                continue
            }
            if sauber.hasPrefix("#") {
                let t = sauber.drop { $0 == "#" }
                if t.first == " " {
                    absatzSchliessen()
                    arten.append(.ueberschrift(t.trimmingCharacters(in: .whitespaces)))
                    i += 1
                    continue
                }
            }
            if sauber.hasPrefix(">") {
                absatzSchliessen()
                var inhalt: [String] = []
                while i < zeilen.count, zeilen[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    inhalt.append(zeilen[i].trimmingCharacters(in: .whitespaces).dropFirst().trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                var art = ErklaerBlock.Kastenart.merke
                if let erste = inhalt.first, erste.hasPrefix("[!"), let zu = erste.firstIndex(of: "]") {
                    let name = erste[erste.index(erste.startIndex, offsetBy: 2)..<zu].lowercased()
                    art = ErklaerBlock.Kastenart(rawValue: name) ?? .merke
                    inhalt[0] = String(erste[erste.index(after: zu)...]).trimmingCharacters(in: .whitespaces)
                    if inhalt[0].isEmpty { inhalt.removeFirst() }
                } else if inhalt.first?.hasPrefix("[") == true, !amEnde, inhalt.count == 1, !(inhalt[0].contains("]")) {
                    continue
                }
                if !inhalt.isEmpty { arten.append(.kasten(art, inhalt.joined(separator: " "))) }
                continue
            }
            if let punkt = listenPunkt(sauber) {
                absatzSchliessen()
                var punkte = [punkt]
                i += 1
                while i < zeilen.count {
                    let n = zeilen[i].trimmingCharacters(in: .whitespaces)
                    if let p = listenPunkt(n) {
                        punkte.append(p)
                    } else if !n.isEmpty, zeilen[i].hasPrefix("  ") {
                        punkte[punkte.count - 1].text += " " + n
                    } else {
                        break
                    }
                    i += 1
                }
                arten.append(.liste(punkte))
                continue
            }
            if sauber.isEmpty || sauber == "---" || sauber == "***" {
                absatzSchliessen()
            } else {
                absatz.append(sauber)
            }
            i += 1
        }
        absatzSchliessen()
        return arten.enumerated().map { ErklaerBlock(id: $0.offset, art: $0.element) }
    }

    private static func listenPunkt(_ z: String) -> ErklaerBlock.ListenPunkt? {
        for m in ["- ", "• ", "* "] where z.hasPrefix(m) { return .init(marke: "•", text: String(z.dropFirst(2))) }
        guard let punkt = z.firstIndex(of: "."), z[..<punkt].allSatisfy(\.isNumber), !z[..<punkt].isEmpty,
              z[z.index(after: punkt)...].hasPrefix(" ") else { return nil }
        return .init(marke: String(z[...punkt]), text: String(z[z.index(punkt, offsetBy: 2)...]))
    }

    private static func istTrennzeile(_ z: String) -> Bool {
        let c = zellen(z)
        return !c.isEmpty && c.allSatisfy { !$0.isEmpty && $0.allSatisfy { "-: ".contains($0) } && $0.contains("-") }
    }

    static func zellen(_ zeile: String) -> [String] {
        var z = zeile
        if z.hasPrefix("|") { z.removeFirst() }
        if z.hasSuffix("|"), !z.hasSuffix("\\|") { z.removeLast() }
        var ergebnis: [String] = []
        var puffer = ""
        var imCode = false
        var vorher: Character?
        for c in z {
            if c == "`" { imCode.toggle() }
            if c == "|", !imCode, vorher != "\\" {
                ergebnis.append(puffer.trimmingCharacters(in: .whitespaces))
                puffer = ""
            } else {
                if c == "|", vorher == "\\" { puffer.removeLast() }
                puffer.append(c)
            }
            vorher = c
        }
        ergebnis.append(puffer.trimmingCharacters(in: .whitespaces))
        return ergebnis
    }

    struct Stueck: Equatable {
        enum Art: Equatable { case normal, fett, code, farbig(String) }
        var text: String
        var art: Art
    }

    static func stuecke(_ text: String) -> [Stueck] {
        var ergebnis: [Stueck] = []
        var puffer = ""
        var art = Stueck.Art.normal
        func schliessen() {
            if !puffer.isEmpty { ergebnis.append(Stueck(text: puffer, art: art)) }
            puffer = ""
        }
        var i = text.startIndex
        while i < text.endIndex {
            let rest = text[i...]
            if rest.first == "`" {
                schliessen()
                art = art == .code ? .normal : .code
                i = text.index(after: i)
            } else if art != .code, rest.hasPrefix("**") {
                schliessen()
                art = art == .fett ? .normal : .fett
                i = text.index(i, offsetBy: 2)
            } else if art == .normal, rest.first == "{", let trenner = rest.firstIndex(of: "|"),
                      ["rot", "gruen", "grün", "blau", "orange", "gelb", "lila"].contains(String(rest[rest.index(after: i)..<trenner])) {
                schliessen()
                art = .farbig(String(rest[rest.index(after: i)..<trenner]))
                i = text.index(after: trenner)
            } else if case .farbig = art, rest.first == "}" {
                schliessen()
                art = .normal
                i = text.index(after: i)
            } else {
                puffer.append(text[i])
                i = text.index(after: i)
            }
        }
        schliessen()
        return ergebnis
    }

    static func ohneZeichen(_ text: String) -> String { stuecke(text).map(\.text).joined() }

    static func ohneKleber(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{2060}", with: "")
            .replacingOccurrences(of: "\u{2009}", with: "")
    }

    @MainActor static func zwischenablageReinigen() {
        let tafel = NSPasteboard.general
        guard let text = tafel.string(forType: .string) else { return }
        let sauber = ohneKleber(text)
        guard sauber != text else { return }
        tafel.clearContents()
        tafel.setString(sauber, forType: .string)
    }

    static func wunschBreite(_ karte: ErklaerKarte, grenze: CGFloat, basis: CGFloat = 480) -> CGFloat {
        let rand: CGFloat = 36
        var breite = basis
        let mono = Aussehen.mono(.hinweis)
        for b in karte.bloecke {
            switch b.art {
            case .code(_, let text):
                let laengste = text.components(separatedBy: "\n").map(\.count).max() ?? 0
                let zeichen = ("0" as NSString).size(withAttributes: [.font: mono]).width
                breite = max(breite, CGFloat(laengste) * zeichen + 28 + rand)
            case .tabelle(let kopf, let zeilen):
                let summe = spalten(kopf: kopf, zeilen: zeilen, verfuegbar: .greatestFiniteMagnitude).reduce(0, +)
                breite = max(breite, summe + rand)
            default: break
            }
        }
        return min(ceil(breite), max(basis, grenze))
    }

    static let zellenRand: CGFloat = 10

    static func spalten(kopf: [String], zeilen: [[String]], verfuegbar: CGFloat) -> [CGFloat] {
        let schrift = Aussehen.schrift(.text, .semibold)
        let mono = Aussehen.mono(.hinweis, .medium)
        func masse(_ zelle: String) -> (ganz: CGFloat, wort: CGFloat) {
            var ganz: CGFloat = 0, wort: CGFloat = 0
            for s in stuecke(zelle) {
                if s.art == .code {
                    let b = ((s.text + "  ") as NSString).size(withAttributes: [.font: mono]).width
                    ganz += b
                    wort = max(wort, min(b, 200))
                } else {
                    ganz += (s.text as NSString).size(withAttributes: [.font: schrift]).width
                    for w in s.text.split(separator: " ") {
                        wort = max(wort, min((String(w) as NSString).size(withAttributes: [.font: schrift]).width, 160))
                    }
                }
            }
            return (ceil(ganz), ceil(wort))
        }
        var natuerlich = [CGFloat](repeating: 0, count: kopf.count)
        var mindest = [CGFloat](repeating: 0, count: kopf.count)
        for reihe in [kopf] + zeilen {
            for (i, zelle) in reihe.enumerated() where i < kopf.count {
                let m = masse(zelle)
                natuerlich[i] = max(natuerlich[i], m.ganz + 2 * zellenRand + 2)
                mindest[i] = max(mindest[i], m.wort + 2 * zellenRand + 2)
            }
        }
        let summe = natuerlich.reduce(0, +)
        guard summe > verfuegbar else { return natuerlich }
        let sockel = mindest.reduce(0, +)
        guard sockel < verfuegbar else { return mindest.map { $0 * verfuegbar / sockel } }
        let spielraum = verfuegbar - sockel
        let gewuenscht = zip(natuerlich, mindest).map { $0 - $1 }.reduce(0, +)
        return zip(natuerlich, mindest).map { n, m in m + (n - m) * spielraum / max(gewuenscht, 1) }
    }

    enum CodeArt { case normal, kommentar, text, zahl, wort, variable }

    private static let woerter: Set<String> = [
        "def", "class", "return", "if", "elif", "else", "for", "while", "in", "not", "and", "or", "import", "from", "as", "with", "try", "except",
        "finally", "raise", "lambda", "pass", "break", "continue", "None", "True", "False", "self", "then", "fi", "do", "done", "case", "esac",
        "function", "local", "export", "set", "cd", "echo", "let", "var", "func", "struct", "enum", "guard", "const", "true", "false", "null", "print",
    ]

    static func einfaerben(_ zeile: String) -> [(String, CodeArt)] {
        var teile: [(String, CodeArt)] = []
        var puffer = ""
        func schliessen() {
            guard !puffer.isEmpty else { return }
            teile.append((puffer, woerter.contains(puffer) ? .wort : (puffer.first?.isNumber == true ? .zahl : .normal)))
            puffer = ""
        }
        var i = zeile.startIndex
        while i < zeile.endIndex {
            let c = zeile[i]
            let vorher = i > zeile.startIndex ? zeile[zeile.index(before: i)] : " "
            if (c == "#" && (vorher == " " || i == zeile.startIndex)) || zeile[i...].hasPrefix("//") {
                schliessen()
                teile.append((String(zeile[i...]), .kommentar))
                return teile
            }
            if c == "\"" || c == "'" {
                schliessen()
                var j = zeile.index(after: i)
                while j < zeile.endIndex, zeile[j] != c {
                    if zeile[j] == "\\", zeile.index(after: j) < zeile.endIndex { j = zeile.index(after: j) }
                    j = zeile.index(after: j)
                }
                let bis = j < zeile.endIndex ? zeile.index(after: j) : zeile.endIndex
                teile.append((String(zeile[i..<bis]), .text))
                i = bis
                continue
            }
            if c == "$" {
                schliessen()
                var j = zeile.index(after: i)
                if j < zeile.endIndex, zeile[j] == "{" {
                    while j < zeile.endIndex, zeile[j] != "}" { j = zeile.index(after: j) }
                    if j < zeile.endIndex { j = zeile.index(after: j) }
                } else {
                    while j < zeile.endIndex, zeile[j].isLetter || zeile[j].isNumber || zeile[j] == "_" { j = zeile.index(after: j) }
                }
                teile.append((String(zeile[i..<j]), .variable))
                i = j
                continue
            }
            if c.isLetter || c.isNumber || c == "_" {
                puffer.append(c)
            } else {
                schliessen()
                teile.append((String(c), .normal))
            }
            i = zeile.index(after: i)
        }
        schliessen()
        return teile
    }
}
