import Foundation

enum Nachricht {
    enum Baustein: String, CaseIterable, Sendable {
        case liste, bild, text, code, terminal
    }

    enum CodeWunsch: Sendable, Hashable {
        case ganz
        case bereich(Int, Int)
        case suche(String)
    }

    struct Paket {
        let inhalt: [[String: Any]]
        let text: String
        let art: String
        let geschickt: Set<Baustein>
        var bekannt = Set<Int>()
        var gesehen: Set<Int> { Nachricht.gesehen(in: text).union(bekannt) }
    }

    struct RundenWissen {
        struct Datei {
            var inhalt: String
            var zeilen = Set<Int>()
            var terminal = ""
            var aufbau = false
        }
        var dateien: [String: Datei] = [:]

        mutating func merken(_ a: Aufnahme?, texte: [String]) {
            guard let lage = a?.vscode, let d = lage.datei else { return }
            let schluessel = Nachricht.schluessel(d)
            let inhalt = Nachricht.inhalt(d)
            var eintrag = dateien[schluessel].flatMap { $0.inhalt == inhalt ? $0 : nil } ?? Datei(inhalt: inhalt)
            for text in texte {
                eintrag.zeilen.formUnion(Nachricht.codeZeilen(in: text))
                if text.contains("Aufbau der Datei") { eintrag.aufbau = true }
            }
            eintrag.terminal = Nachricht.terminalText(lage)
            dateien[schluessel] = eintrag
        }
    }

    nonisolated(unsafe) private static let ortWoerter = try! Regex(#"\bwo\b|wie (öffne|finde|starte|schließe|schliesse|installiere|blende|teile|mache|lege|suche|lade|wechsle|stelle)|knopf|menü|einstellung|leiste|reiter|\btab\b|fenster|terminal|explorer|\bgit\b|klick"#)
        .ignoresCase().wordBoundaryKind(.simple)
    nonisolated(unsafe) private static let fehlerWoerter = try! Regex(#"heißt das|fehler|stürzt|absturz|funktioniert nicht|geht nicht|repariere|behebe|kaputt|warum findet|error|traceback"#)
        .ignoresCase()
    nonisolated(unsafe) private static let sichtbarWoerter = try! Regex(#"farbe|\brot\b|gelb|grün|blau|symbol|icon|wellenlinie|unterstrichen|aussehen|\bbild\b|das da"#)
        .ignoresCase().wordBoundaryKind(.simple)
    nonisolated(unsafe) private static let zeilenNummer = #/line (\d+)/#
    nonisolated(unsafe) private static let nameInAnfuehrung = #/['"]([A-Za-z_][A-Za-z0-9_]*)['"]/#

    private static let ganzeDateiBis = 120
    private static let fensterZeilen = 200
    private static let deckelZeichen = 16_000
    private static let bereichBis = 300
    private static let sucheBis = 40
    private static let ganzAbrufBis = 1500
    private static let ganzAbrufZeichen = 90_000
    private static let aufbauBis = 80
    private static let definitionZeilen = 12

    nonisolated(unsafe) private static let definition = try! Regex(#"^\s*(async\s+def|def|class|func|function|fn|struct|enum|interface)\b|^[A-Za-z_]\w*\s*=[^=]"#)
        .wordBoundaryKind(.simple)
    nonisolated(unsafe) private static let aufruf = #/([A-Za-z_]\w*)\s*\(/#
    nonisolated(unsafe) private static let tracebackStelle = #/File "([^"]+)", line (\d+)/#

    static func paket(frage: String, aufnahme: Aufnahme?, wissen: RundenWissen = RundenWissen()) -> Paket {
        guard let a = aufnahme, a.erlaubt else {
            let text = Self.text(frage: frage, aufnahme: aufnahme)
            return Paket(inhalt: [["type": "text", "text": text]], text: text, art: "ohne", geschickt: [])
        }
        if let lage = a.vscode, let d = lage.datei, d.zeilen.count > ganzeDateiBis, frage.contains(ortWoerter) {
            let (text, bekannt) = nichtsZweimal(ortBeiLangerDatei(frage: frage, a, lage, d), lage, wissen)
            return Paket(inhalt: bildBaustein(a) + [["type": "text", "text": text]], text: text, art: "ort-lang",
                         geschickt: vorhanden(a).subtracting([.code, .text]), bekannt: bekannt)
        }
        guard let lage = a.vscode, !frage.contains(ortWoerter) else {
            let (text, bekannt) = nichtsZweimal(Self.text(frage: frage, aufnahme: a), a.vscode, wissen)
            let nurFenster = a.vscode?.datei.map { Self.fenster($0).count < $0.zeilenzahl } ?? false
            return Paket(inhalt: bildBaustein(a) + [["type": "text", "text": text]], text: text,
                         art: a.vscode == nil ? "voll" : "ort", geschickt: vorhanden(a).subtracting(nurFenster ? [.code] : []), bekannt: bekannt)
        }
        return belege(frage: frage, a, lage, wissen)
    }

    static func mitRueckblick(_ p: Paket, frage: String, antwort: String) -> Paket {
        let rueckblick = "Zuletzt hat er gefragt: \(frage)\nDeine Antwort: \(antwort.prefix(600))\n\n"
        let marke = "<bildschirm>\n"
        let text = p.text.range(of: marke).map { p.text.replacingCharacters(in: $0, with: marke + rueckblick) }
            ?? marke + rueckblick + "</bildschirm>\n\n" + p.text
        let inhalt = p.inhalt.map { $0["type"] as? String == "text" ? ["type": "text", "text": text] as [String: Any] : $0 }
        return Paket(inhalt: inhalt, text: text, art: p.art, geschickt: p.geschickt, bekannt: p.bekannt)
    }

    static func mitStand(_ p: Paket, stand: String) -> Paket {
        let marke = "<bildschirm>\n"
        let text = p.text.range(of: marke).map { p.text.replacingCharacters(in: $0, with: marke + stand + "\n\n") }
            ?? marke + stand + "\n</bildschirm>\n\n" + p.text
        let inhalt = p.inhalt.map { $0["type"] as? String == "text" ? ["type": "text", "text": text] as [String: Any] : $0 }
        return Paket(inhalt: inhalt, text: text, art: p.art, geschickt: p.geschickt, bekannt: p.bekannt)
    }

    static func mitVorbild(_ p: Paket, jpeg: Data) -> Paket {
        let zeile = Aufgabenstand.vorbildZeile
        let text = p.text.contains(zeile) ? p.text : zeile + "\n\n" + p.text
        let bild: [String: Any] = ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()]]
        let inhalt = [bild] + p.inhalt.map { $0["type"] as? String == "text" ? ["type": "text", "text": text] as [String: Any] : $0 }
        return Paket(inhalt: inhalt, text: text, art: p.art, geschickt: p.geschickt, bekannt: p.bekannt)
    }

    fileprivate static func schluessel(_ d: VSCodeLage.Datei) -> String { d.pfad.isEmpty ? d.relativ : d.pfad }

    fileprivate static func inhalt(_ d: VSCodeLage.Datei) -> String { d.zeilen.map(\.text).joined(separator: "\n") }

    private static func nichtsZweimal(_ text: String, _ lage: VSCodeLage?, _ wissen: RundenWissen) -> (String, Set<Int>) {
        guard let lage, let d = lage.datei, let e = wissen.dateien[schluessel(d)] else { return (text, []) }
        guard e.inhalt == inhalt(d) else {
            guard let anfang = text.range(of: "<bildschirm>\n") else { return (text, []) }
            let satz = "<bildschirm>\nDie Datei \(d.name) wurde seit eben geändert. Frühere Zeilen und Nummern dieser Datei gelten nicht mehr, nur das hier:\n"
            return (text.replacingCharacters(in: anfang, with: satz), [])
        }
        let terminalGleich = e.terminal == terminalText(lage)
        var aus: [String] = []
        var neu = 0, wegGelassen = 0
        var imAufbau = false, imTerminal = false
        for zeile in text.components(separatedBy: "\n") {
            if zeile.hasPrefix("Aufbau der Datei") {
                imAufbau = e.aufbau
            } else if imAufbau, !(codeNummerImAufbau(zeile) || zeile.hasPrefix("… weitere")) {
                imAufbau = false
            }
            if imAufbau { continue }
            if zeile.hasPrefix("Terminal, Ausgabe des letzten Befehls"), terminalGleich {
                aus.append("Terminal: Ausgabe wie zuvor, unverändert.")
                imTerminal = true
                continue
            }
            if imTerminal {
                if zeile.hasPrefix("Abrufbar") || zeile.hasPrefix("</bildschirm>") { imTerminal = false } else { continue }
            }
            if let nummer = codeNummer(zeile) {
                if e.zeilen.contains(nummer) {
                    wegGelassen += 1
                    continue
                }
                neu += 1
            }
            if zeile.hasPrefix("… Zeilen") { continue }
            if zeile.hasPrefix("Code der offenen Datei") {
                aus.append("\u{0}")
                continue
            }
            aus.append(zeile)
        }
        var satz = e.zeilen.count >= d.zeilenzahl ? "Code: Du kennst die ganze Datei, sie ist unverändert."
            : "Code: Die \(e.zeilen.count) Zeilen, die du aus dieser Datei hast, sind unverändert. Die Datei hat \(d.zeilenzahl) Zeilen, die übrigen kennst du nicht."
        if neu > 0 { satz += " Neu dazu:" }
        if let stelle = aus.firstIndex(of: "\u{0}") {
            aus[stelle] = satz
        } else if wegGelassen > 0, let kopf = aus.firstIndex(where: { $0.hasPrefix("Offene Datei:") }) {
            aus.insert(satz, at: kopf + 1)
        }
        return (aus.joined(separator: "\n"), e.zeilen)
    }

    private static func codeNummer(_ zeile: String) -> Int? {
        guard zeile.first == "c" else { return nil }
        let ziffern = zeile.dropFirst().prefix { $0.isNumber }
        return !ziffern.isEmpty && zeile.dropFirst(ziffern.count + 1).hasPrefix(" | ") ? Int(ziffern) : nil
    }

    private static func codeNummerImAufbau(_ zeile: String) -> Bool {
        guard zeile.first == "c" else { return false }
        let ziffern = zeile.dropFirst().prefix { $0.isNumber }
        return !ziffern.isEmpty && zeile.dropFirst(ziffern.count + 1).first == " "
    }

    fileprivate static func codeZeilen(in text: String) -> Set<Int> {
        Set(text.components(separatedBy: "\n").compactMap(codeNummer))
    }

    private static func ortBeiLangerDatei(frage: String, _ a: Aufnahme, _ lage: VSCodeLage, _ d: VSCodeLage.Datei) -> String {
        var s = "<bildschirm>\n" + kopf(a) + elementeText(a) + "\nVS Code, genau über die Brücke:\n" + dateiKopf(d)
        if !lage.probleme.isEmpty { s += "Probleme in dieser Datei:\n" + problemZeilen(lage) }
        if !lage.terminal.isEmpty { s += "Terminal in VS Code, die letzten Befehle:\n" + terminalText(lage) }
        let andere = lage.offeneDateien.filter { $0 != d.name }
        if !andere.isEmpty { s += "Weitere offene Dateien: \(andere.joined(separator: ", "))\n" }
        s += aufbau(d) + "Abrufbar, wenn du es brauchst: " + codeAbrufbar(d) + (a.textzeilen.isEmpty ? "" : ", text") + "\n"
        return s + "</bildschirm>\n\n" + frageZeile(frage)
    }

    private static func belege(frage: String, _ a: Aufnahme, _ lage: VSCodeLage, _ wissen: RundenWissen) -> Paket {
        var geschickt = Set<Baustein>()
        var s = "<bildschirm>\n" + kopf(a) + "Lage:\n"
        if let d = lage.datei {
            s += dateiKopf(d)
            if !lage.probleme.isEmpty { s += "Probleme in dieser Datei:\n" + problemZeilen(lage) }
        } else {
            s += "Keine Datei im Editor offen.\n"
        }
        if !lage.terminal.isEmpty {
            let befehle: [String] = lage.terminal.map { b in "`" + String(einzeilig(b.befehl).suffix(60)) + "` (" + ende(b) + ")" }
            s += "Terminal, letzte Befehle: " + befehle.joined(separator: "; ") + "\n"
        }
        if let d = lage.datei, !d.zeilen.isEmpty {
            if d.zeilen.count <= ganzeDateiBis {
                s += "Code der offenen Datei:\n" + d.zeilen.map(codeZeile).joined(separator: "\n") + "\n"
                geschickt.insert(.code)
            } else {
                s += "Code der offenen Datei, Ausschnitt (\(d.zeilenzahl) Zeilen insgesamt):\n" + mitLuecken(ausschnitt(d, lage), d) + "\n" + aufbau(d)
            }
        }
        if let letzter = lage.terminal.last, !(letzter.fertig && letzter.exitCode == 0) || frage.contains(fehlerWoerter) {
            s += "Terminal, Ausgabe des letzten Befehls:\n" + String(letzterBlock(lage).suffix(1500)) + "\n"
            geschickt.insert(.terminal)
        }
        let mitBild = frage.contains(sichtbarWoerter) && a.bildJPEG != nil
        if mitBild { geschickt.insert(.bild) }
        let abrufbar = Baustein.allCases.filter { vorhanden(a).contains($0) && !geschickt.contains($0) }
        if !abrufbar.isEmpty {
            s += "Abrufbar, wenn du es brauchst: " + abrufbar.map { beschreibung($0, a) }.joined(separator: ", ") + "\n"
        }
        s += "</bildschirm>\n\n" + frageZeile(frage)
        let (text, bekannt) = nichtsZweimal(s, lage, wissen)
        return Paket(inhalt: (mitBild ? bildBaustein(a) : []) + [["type": "text", "text": text]], text: text, art: "belege", geschickt: geschickt, bekannt: bekannt)
    }

    static func fenster(_ d: VSCodeLage.Datei) -> [VSCodeLage.Zeile] {
        guard d.zeilen.count > fensterZeilen, let erste = d.zeilen.first?.nr, let letzte = d.zeilen.last?.nr else { return d.zeilen }
        var mitte = d.cursor
        if let von = d.sichtbar.first, let bis = d.sichtbar.last, von.count == 2, bis.count == 2 {
            mitte = Int((Double(von[0] + bis[1]) / 2).rounded())
        }
        let ende = min(letzte, max(erste + fensterZeilen - 1, mitte + fensterZeilen / 2))
        let anfang = ende - fensterZeilen + 1
        return d.zeilen.filter { $0.nr >= anfang && $0.nr <= ende }
    }

    private static func ausschnitt(_ d: VSCodeLage.Datei, _ lage: VSCodeLage) -> [VSCodeLage.Zeile] {
        let fehler = tracebackZeilen(d, lage)
        let harte = lage.probleme.filter { $0.schwere == "Fehler" }.map(\.zeile)
        let weiche = lage.probleme.filter { $0.schwere != "Fehler" }.map(\.zeile)
        var gruppen: [ClosedRange<Int>] = (fehler + harte).map { ($0 - 5)...($0 + 5) } + definitionenDerAufrufe(fehler, d)
        if let erster = d.sichtbar.first, let letzter = d.sichtbar.last, erster.count == 2, letzter.count == 2, erster[0] <= letzter[1] {
            gruppen.append(erster[0]...letzter[1])
        }
        let anker = (fehler + harte + [d.sichtbar.first?.first ?? d.cursor])[0]
        let meldung = letzterBlock(lage) + problemZeilen(lage)
        let namen = Set(meldung.matches(of: nameInAnfuehrung).map { String($0.output.1) }).sorted()
        var weitere = Set<Int>()
        for name in namen {
            let treffer = d.zeilen.filter { $0.text.contains(name) && alsWort(name, in: $0.text) }.map(\.nr)
            guard let erster = treffer.first else { continue }
            gruppen.append((erster - 1)...(erster + 1))
            weitere.formUnion(treffer.dropFirst())
        }
        gruppen += weitere.sorted { (abs($0 - anker), $0) < (abs($1 - anker), $1) }.map { ($0 - 1)...($0 + 1) }
        gruppen += weiche.map { ($0 - 5)...($0 + 5) }

        let nachNummer = Dictionary(d.zeilen.map { ($0.nr, $0) }, uniquingKeysWith: { erste, _ in erste })
        var nummern = Set<Int>()
        var zeichen = 0
        for gruppe in gruppen {
            let neu = gruppe.filter { nachNummer[$0] != nil && !nummern.contains($0) }
            let groesse = neu.reduce(0) { $0 + (nachNummer[$1]?.text.count ?? 0) + 8 }
            if nummern.count + neu.count > fensterZeilen || zeichen + groesse > deckelZeichen { continue }
            nummern.formUnion(neu)
            zeichen += groesse
        }
        return nummern.sorted().compactMap { nachNummer[$0] }
    }

    private static func tracebackZeilen(_ d: VSCodeLage.Datei, _ lage: VSCodeLage) -> [Int] {
        let text = terminalText(lage)
        let stellen = text.matches(of: tracebackStelle)
        if stellen.isEmpty { return text.matches(of: zeilenNummer).compactMap { Int($0.output.1) } }
        return stellen.filter { ($0.output.1 as NSString).lastPathComponent == d.name }.compactMap { Int($0.output.2) }
    }

    private static func definitionenDerAufrufe(_ fehler: [Int], _ d: VSCodeLage.Datei) -> [ClosedRange<Int>] {
        let nachNummer = Dictionary(d.zeilen.map { ($0.nr, $0.text) }, uniquingKeysWith: { erste, _ in erste })
        var namen = fehler.flatMap { (nachNummer[$0] ?? "").matches(of: aufruf).map { String($0.output.1) } }
        var erledigt = Set<String>()
        var gruppen: [ClosedRange<Int>] = []
        while !namen.isEmpty {
            let name = namen.removeFirst()
            guard erledigt.insert(name).inserted else { continue }
            guard let anfang = d.zeilen.first(where: { istDefinition(von: name, in: $0.text) })?.nr else { continue }
            var von = anfang
            while let davor = nachNummer[von - 1]?.trimmingCharacters(in: .whitespaces), davor.hasPrefix("@") {
                von -= 1
                namen.append(String(davor.dropFirst().prefix { $0 != "(" }))
            }
            gruppen.append(von...(anfang + definitionZeilen - 1))
        }
        return gruppen
    }

    private static func istDefinition(von name: String, in text: String) -> Bool {
        guard text.contains(name) else { return false }
        var rest = Substring(text).drop { $0.isWhitespace }
        if rest.hasPrefix("async ") { rest = rest.dropFirst(6).drop { $0.isWhitespace } }
        guard rest.hasPrefix("def ") || rest.hasPrefix("class ") else { return false }
        rest = rest.drop { !$0.isWhitespace }.drop { $0.isWhitespace }
        guard rest.hasPrefix(name) else { return false }
        let danach = rest.dropFirst(name.count).first
        return danach == nil || !(danach!.isLetter || danach!.isNumber || danach! == "_")
    }

    private static func mitLuecken(_ zeilen: [VSCodeLage.Zeile], _ d: VSCodeLage.Datei) -> String {
        var aus: [String] = []
        var vorher = 0
        for zeile in zeilen {
            if zeile.nr > vorher + 1 { aus.append("… Zeilen \(vorher + 1)–\(zeile.nr - 1) ausgelassen") }
            aus.append(codeZeile(zeile))
            vorher = zeile.nr
        }
        if vorher < d.zeilenzahl { aus.append("… Zeilen \(vorher + 1)–\(d.zeilenzahl) ausgelassen") }
        return aus.joined(separator: "\n")
    }

    private static func aufbau(_ d: VSCodeLage.Datei) -> String {
        var eintraege = d.zeilen.filter { $0.text.prefixMatch(of: definition) != nil }
        let gekuerzt = eintraege.count > aufbauBis
        if gekuerzt { eintraege = eintraege.filter { !($0.text.first?.isWhitespace ?? false) } }
        var s = "Aufbau der Datei (nur Funktionen und Klassen" + (gekuerzt ? ", ohne eingerückte" : "") + "):\n"
        for e in eintraege.prefix(aufbauBis) {
            s += "c\(e.nr) \(e.text.trimmingCharacters(in: .whitespaces).prefix(70))\n"
        }
        return s + (eintraege.count > aufbauBis ? "… weitere nicht aufgeführt\n" : "")
    }

    private static func alsWort(_ name: String, in text: String) -> Bool {
        guard let muster = try? Regex(#"\b"# + name + #"\b"#).wordBoundaryKind(.simple) else { return false }
        return text.contains(muster)
    }

    static func vorhanden(_ a: Aufnahme) -> Set<Baustein> {
        var s = Set<Baustein>()
        if !a.elemente.isEmpty { s.insert(.liste) }
        if a.bildJPEG != nil { s.insert(.bild) }
        if !a.textzeilen.isEmpty { s.insert(.text) }
        if let d = a.vscode?.datei, !d.zeilen.isEmpty { s.insert(.code) }
        if let lage = a.vscode, !lage.terminal.isEmpty { s.insert(.terminal) }
        return s
    }

    static func nachtragNoetig(ersteZeile: String, geschickt: Set<Baustein>, gesehen: Set<Int>, aufnahme: Aufnahme?)
        -> (teile: [Baustein], code: [CodeWunsch], grund: String)? {
        guard let a = aufnahme else { return nil }
        let offen = vorhanden(a).subtracting(geschickt)
        let zeile = ersteZeile.filter { $0 != "*" && $0 != "`" }.trimmingCharacters(in: .whitespaces)
        if zeile.uppercased().hasPrefix("BRAUCHE:") {
            let gewuenscht = zeile.dropFirst(8).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            let code = offen.contains(.code) ? gewuenscht.compactMap(codeWunsch) : []
            let teile = Baustein.allCases.filter { $0 == .code ? !code.isEmpty : gewuenscht.contains($0.rawValue) && offen.contains($0) }
            return teile.isEmpty ? nil : (teile, code, "brauche")
        }
        let nummern: [String]
        if zeile.hasPrefix("✎") {
            nummern = StiftSprache.lesen(zeile)?.anker ?? []
        } else if zeile.uppercased().hasPrefix("ZIEL:") {
            nummern = [zeile.dropFirst(5).trimmingCharacters(in: .whitespaces).lowercased()]
        } else {
            return nil
        }
        for nummer in nummern {
            if nummer.hasPrefix("e"), offen.contains(.liste) { return ([.liste], [], "pruefung") }
            if nummer.hasPrefix("t"), offen.contains(.text) { return ([.text], [], "pruefung") }
            if nummer.hasPrefix("@"), offen.contains(.bild) { return ([.bild], [], "pruefung") }
            let ziffern = nummer.dropFirst().prefix { $0.isNumber }
            if nummer.hasPrefix("c"), let n = Int(ziffern), !gesehen.contains(n), offen.contains(.code), n <= a.vscode?.datei?.zeilenzahl ?? 0 {
                return ([.code], [.bereich(max(1, n - 20), n + 20)], "pruefung")
            }
        }
        return nil
    }

    private static func codeWunsch(_ wunsch: String) -> CodeWunsch? {
        if wunsch == "code" || wunsch == "code ganz" { return .ganz }
        if wunsch.hasPrefix("suche ") {
            let text = wunsch.dropFirst(6).trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : .suche(text)
        }
        guard wunsch.hasPrefix("code "),
              let m = wunsch.dropFirst(5).wholeMatch(of: #/\s*(\d+)\s*[-–]\s*(\d+)\s*/#), let von = Int(m.output.1), let bis = Int(m.output.2) else { return nil }
        return .bereich(von, bis)
    }

    static func gesehen(in text: String) -> Set<Int> {
        var nummern = Set<Int>()
        for zeile in text.split(separator: "\n") where zeile.first == "c" {
            let ziffern = zeile.dropFirst().prefix { $0.isNumber }
            if let n = Int(ziffern), zeile.dropFirst(ziffern.count + 1).first == " " { nummern.insert(n) }
        }
        return nummern
    }

    static func ganzeDatei(_ code: [CodeWunsch], aufnahme a: Aufnahme) -> Bool {
        code.contains(.ganz) && (a.vscode?.datei).map(passtGanz) == true
    }

    private static func passtGanz(_ d: VSCodeLage.Datei) -> Bool {
        d.zeilenzahl <= ganzAbrufBis && d.zeilen.reduce(0) { $0 + $1.text.count } <= ganzAbrufZeichen
    }

    static func nachtrag(_ teile: Set<Baustein>, code: [CodeWunsch] = [.ganz], aufnahme a: Aufnahme) -> [[String: Any]] {
        (teile.contains(.bild) ? bildBaustein(a) : []) + [["type": "text", "text": nachtragText(teile, code: code, aufnahme: a)]]
    }

    static func nachtragText(_ teile: Set<Baustein>, code: [CodeWunsch] = [.ganz], aufnahme a: Aufnahme) -> String {
        var s = "<bildschirm>\nNachtrag:\n"
        if teile.contains(.liste) { s += "Elemente (Nummer, Art, Name):\n" + elementZeilen(a) }
        if teile.contains(.code), let d = a.vscode?.datei {
            for wunsch in code { s += codeNachtrag(wunsch, d) }
        }
        if teile.contains(.terminal), let lage = a.vscode {
            s += "Terminal in VS Code, die letzten Befehle:\n"
                + String(terminalText(lage).trimmingCharacters(in: .whitespacesAndNewlines).suffix(3000)) + "\n"
        }
        if teile.contains(.text) { s += "Text am Bildschirm (Texterkennung, Nummer und Text):\n" + textZeilen(a) }
        return s + "</bildschirm>"
    }

    private static func codeNachtrag(_ wunsch: CodeWunsch, _ d: VSCodeLage.Datei) -> String {
        switch wunsch {
        case .ganz:
            guard passtGanz(d) else {
                return "Die Datei ist mit \(d.zeilenzahl) Zeilen zu groß auf einmal. Nimm Bereiche oder suche.\n"
            }
            let umfang = d.zeilen.count == d.zeilenzahl ? "ganz" : "Zeilen \(d.zeilen.first?.nr ?? 1)–\(d.zeilen.last?.nr ?? 1) von \(d.zeilenzahl)"
            return "Code der offenen Datei, \(umfang):\n" + d.zeilen.map(codeZeile).joined(separator: "\n") + "\n"
        case .bereich(let von, let bis):
            let ende = min(bis, von + bereichBis - 1)
            let zeilen = d.zeilen.filter { $0.nr >= von && $0.nr <= ende }
            guard let erste = zeilen.first?.nr, let letzte = zeilen.last?.nr else {
                return "Die Zeilen \(von)–\(bis) gibt es nicht, die Datei hat \(d.zeilenzahl) Zeilen.\n"
            }
            return "Code, Zeilen \(erste)–\(letzte) von \(d.zeilenzahl):\n" + zeilen.map(codeZeile).joined(separator: "\n") + "\n"
        case .suche(let text):
            let treffer = d.zeilen.filter { $0.text.range(of: text, options: .caseInsensitive) != nil }.prefix(sucheBis)
            return "Zeilen mit „\(text)“ (\(treffer.count)" + (treffer.count == sucheBis ? ", höchstens \(sucheBis)" : "") + "):\n"
                + (treffer.isEmpty ? "(keine)\n" : treffer.map { codeZeile($0) + "\n" }.joined())
        }
    }

    private static func beschreibung(_ b: Baustein, _ a: Aufnahme) -> String {
        switch b {
        case .liste: return "liste (\(a.elemente.count) Bedienelemente mit Nummern)"
        case .bild: return "bild"
        case .text: return "text (\(a.textzeilen.count) Zeilen Texterkennung)"
        case .code:
            guard let d = a.vscode?.datei else { return "code" }
            return codeAbrufbar(d)
        case .terminal: return "terminal (Ausgabe der letzten Befehle)"
        }
    }

    private static func codeAbrufbar(_ d: VSCodeLage.Datei) -> String {
        let ganz = passtGanz(d) ? ", code ganz (ca. \(d.zeilenzahl * 12 / 100 * 100) Token)" : ", die ganze Datei ist zu groß (\(d.zeilenzahl) Zeilen), nimm Bereiche"
        return "code von-bis, suche name" + ganz
    }

    static func nachKlick(frage: String, was: String, aufnahme a: Aufnahme) -> Paket {
        let zeile = "Er hat „\(was)“ gemacht. Das ist der Bildschirm jetzt. Mach mit der nächsten Karte deiner Erklärung weiter."
        let text = "<bildschirm>\n" + kopf(a) + elementeText(a) + (a.vscode.map(vscodeText) ?? "") + textzeilenText(a) + "</bildschirm>\n\n"
            + zeile + "\n" + frageZeile(frage)
        return Paket(inhalt: bildBaustein(a) + [["type": "text", "text": text]], text: text, art: "nach-klick", geschickt: vorhanden(a))
    }

    static func frageZeile(_ frage: String) -> String {
        (Antwortsprache.zeile(fuer: frage).map { $0 + "\n" } ?? "") + "Frage: \(frage)"
    }

    static func text(frage: String, aufnahme: Aufnahme?) -> String {
        guard let a = aufnahme else { return frageZeile(frage) }
        return "<bildschirm>\n" + kopf(a) + elementeText(a) + (a.vscode.map(vscodeText) ?? "") + textzeilenText(a)
            + "</bildschirm>\n\n" + frageZeile(frage)
    }

    static func zeichen(aufnahme a: Aufnahme) -> [String: Int] {
        ["elemente": elementeText(a).count, "bruecke": a.vscode.map(vscodeText)?.count ?? 0, "texterkennung": textzeilenText(a).count,
         "bild_bytes": a.bildJPEG?.count ?? 0]
    }

    private static func bildBaustein(_ a: Aufnahme) -> [[String: Any]] {
        guard let jpeg = a.bildJPEG else { return [] }
        return [["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()]]]
    }

    private static func kopf(_ a: Aufnahme) -> String {
        var s = "App: \(a.appName)"
        if !a.fensterTitel.isEmpty { s += " · Fenster: \(a.fensterTitel)" }
        s += "\n"
        if a.bildJPEG != nil, a.bildGroesse.width > 0 {
            s += "Bild: \(Int(a.bildGroesse.width)) × \(Int(a.bildGroesse.height)) Pixel\n"
        }
        if !a.erlaubt {
            s += "In dieser App sieht Honeyguide nicht hin, weil der Nutzer sie ausgenommen hat. Es gibt kein Bild und keine Liste.\n"
        }
        return s
    }

    private static func elementeText(_ a: Aufnahme) -> String {
        a.elemente.isEmpty ? "" : "\nElemente (Nummer, Art, Name):\n" + elementZeilen(a)
    }

    private static func elementZeilen(_ a: Aufnahme) -> String {
        a.elemente.map { $0.name.isEmpty ? "\($0.nummer) \($0.art)\n" : "\($0.nummer) \($0.art) \($0.name)\n" }.joined()
    }

    private static func textzeilenText(_ a: Aufnahme) -> String {
        a.textzeilen.isEmpty ? "" : "\nText am Bildschirm (Texterkennung, Nummer und Text):\n" + textZeilen(a)
    }

    private static func textZeilen(_ a: Aufnahme) -> String {
        a.textzeilen.map { "\($0.nummer) \($0.name)\n" }.joined()
    }

    static func vscodeText(_ lage: VSCodeLage) -> String {
        var s = "\nVS Code, genau über die Brücke:\n"
        if let d = lage.datei {
            s += dateiKopf(d)
            for zeile in fenster(d) { s += codeZeile(zeile) + "\n" }
            if !lage.probleme.isEmpty { s += "Probleme in dieser Datei:\n" + problemZeilen(lage) }
        } else {
            s += "Keine Datei im Editor offen.\n"
        }
        if !lage.terminal.isEmpty { s += "Terminal in VS Code, die letzten Befehle:\n" + terminalText(lage) }
        let andere = lage.offeneDateien.filter { $0 != lage.datei?.name }
        if !andere.isEmpty { s += "Weitere offene Dateien: \(andere.joined(separator: ", "))\n" }
        if let d = lage.datei, fenster(d).count < d.zeilenzahl {
            s += aufbau(d) + "Abrufbar, wenn du es brauchst: " + codeAbrufbar(d) + "\n"
        }
        return s
    }

    private static func dateiKopf(_ d: VSCodeLage.Datei) -> String {
        var kopf = "Offene Datei: \(d.relativ) (\(d.sprache), \(d.zeilenzahl) Zeilen"
        if d.ungespeichert { kopf += ", ungespeicherte Änderungen" }
        kopf += ")"
        if let erster = d.sichtbar.first, let letzter = d.sichtbar.last, erster.count == 2, letzter.count == 2 {
            kopf += " · sichtbar: Zeilen \(erster[0])–\(letzter[1])"
        }
        kopf += " · Cursor in Zeile \(d.cursor)\n"
        if let auswahl = d.auswahl { kopf += "Markiert: Zeilen \(auswahl.von)–\(auswahl.bis)\n" }
        return kopf
    }

    private static func codeZeile(_ z: VSCodeLage.Zeile) -> String { "c\(z.nr) | \(z.text)" }

    private static func problemZeilen(_ lage: VSCodeLage) -> String {
        lage.probleme.map { "c\($0.zeile) \($0.schwere): \($0.text)" + ($0.quelle.map { " (\($0))" } ?? "") + "\n" }.joined()
    }

    fileprivate static func terminalText(_ lage: VSCodeLage) -> String {
        var s = ""
        for (i, b) in lage.terminal.enumerated() {
            s += "$ \(b.befehl)   (\(ende(b)))\n"
            let ausgabe = gekuerzt(b, grenze: i == lage.terminal.count - 1 ? 2000 : 300)
            if !ausgabe.isEmpty { s += ausgabe + "\n" }
        }
        return s
    }

    private static func letzterBlock(_ lage: VSCodeLage) -> String {
        guard let b = lage.terminal.last else { return "" }
        return ("$ \(b.befehl)   (\(ende(b)))\n" + gekuerzt(b, grenze: 2000)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func gekuerzt(_ b: VSCodeLage.Befehl, grenze: Int) -> String {
        let ausgabe = b.ausgabe.trimmingCharacters(in: .whitespacesAndNewlines)
        return ausgabe.count > grenze ? "… " + ausgabe.suffix(grenze) : ausgabe
    }

    private static func ende(_ b: VSCodeLage.Befehl) -> String {
        b.fertig ? "beendet mit Exit-Code \(b.exitCode.map(String.init) ?? "unbekannt")" : "läuft noch"
    }

    private static func einzeilig(_ befehl: String) -> String {
        var s = befehl.replacingOccurrences(of: "\n", with: " ")
        while s.last?.isWhitespace == true { s.removeLast() }
        return s
    }
}
