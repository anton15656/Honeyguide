import CoreGraphics
import Foundation

struct Schritt: Sendable, Equatable {
    enum Art: String, Sendable { case klick, doppelklick, rechtsklick, dreifachklick, zieh, scroll, tippe, taste, fertig, unlesbar }

    var art: Art
    var punkt: CGPoint?
    var nach: CGPoint?
    var richtung: String?
    var text: String?
    var enter = false
    var tasten: [String] = []
    var name: String?
    var roh: String

    var istKlick: Bool { [.klick, .doppelklick, .rechtsklick, .dreifachklick].contains(art) }

    private static let tastenNamen: [String: String] = [
        "command": "cmd", "⌘": "cmd", "control": "ctrl", "strg": "ctrl", "⌃": "ctrl", "option": "alt", "opt": "alt", "⌥": "alt", "⇧": "shift",
        "return": "enter", "eingabe": "enter", "escape": "esc", "delete": "backspace", "del": "backspace", "leertaste": "space", " ": "space",
        "pfeil runter": "down", "pfeil hoch": "up", "pfeil links": "left", "pfeil rechts": "right",
    ]

    static func lesen(_ zeile: String) -> Schritt {
        var r = zeile.trimmingCharacters(in: .whitespaces)
        r = ersetzen("[„“”]", in: r, durch: "\"")
        r = ersetzen(#"@\s*x\s*,\s*y\s*(?=\d)"#, in: r, durch: "@")
        let punkte = funde(#"@\s*(\d+(?:\.\d+)?)\s*,\s*(\d+(?:\.\d+)?)"#, in: r).compactMap { f -> CGPoint? in
            guard let x = Double(f[1]), let y = Double(f[2]) else { return nil }
            return CGPoint(x: x, y: y)
        }
        let name = funde(#""([^"]+)"\s*$"#, in: r).first?[1]
        let wort = r.split(separator: " ").first.map { $0.lowercased() } ?? ""
        var s = Schritt(art: .unlesbar, roh: zeile.trimmingCharacters(in: .whitespaces))
        if let klick = Art(rawValue: wort), [.klick, .doppelklick, .rechtsklick, .dreifachklick].contains(klick), let p = punkte.first {
            s.art = klick
            s.punkt = p
        } else if wort == "zieh", punkte.count >= 2 {
            s.art = .zieh
            s.punkt = punkte[0]
            s.nach = punkte[1]
        } else if wort == "scroll" {
            s.art = .scroll
            s.richtung = funde(#"\b(runter|hoch|links|rechts)\b"#, in: r.lowercased()).first?[1]
            s.punkt = punkte.first
        } else if wort == "tippe" {
            s.art = .tippe
            s.text = funde(#""(.*)""#, in: r, optionen: [.dotMatchesLineSeparators]).first?[1] ?? String(r.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            s.enter = !funde(#""\s*enter\b"#, in: r.lowercased()).isEmpty
        } else if wort == "taste" {
            s.art = .taste
            let rest = String(r.dropFirst(5)).trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            s.tasten = rest.components(separatedBy: "+").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
                .map { tastenNamen[$0] ?? $0 }
        } else if wort == "fertig" {
            s.art = .fertig
        }
        if let name, s.art != .tippe, s.art != .unlesbar { s.name = name }
        return s
    }

    static func gleich(_ a: Schritt, _ b: Schritt, radius: CGFloat) -> Bool {
        func nah(_ p: CGPoint?, _ q: CGPoint?) -> Bool {
            guard let p, let q else { return p == nil && q == nil }
            return hypot(p.x - q.x, p.y - q.y) <= radius
        }
        guard a.art == b.art else { return false }
        switch a.art {
        case .klick, .doppelklick, .rechtsklick, .dreifachklick: return nah(a.punkt, b.punkt)
        case .zieh: return nah(a.punkt, b.punkt) && nah(a.nach, b.nach)
        case .scroll: return a.richtung == b.richtung
        case .tippe: return a.text == b.text && a.enter == b.enter
        case .taste: return a.tasten.sorted() == b.tasten.sorted()
        case .fertig: return true
        case .unlesbar: return false
        }
    }
}

struct Antwort: Sendable {
    var anders = false
    var schritt: Schritt?
    var satz = ""
    var woran = ""

    static func lesen(_ text: String) -> Antwort {
        var a = Antwort()
        var urteilGelesen = false
        for roh in text.components(separatedBy: .newlines) {
            let z = sauber(roh)
            if z.isEmpty { continue }
            if a.schritt == nil {
                if !urteilGelesen, !funde(#"^(OK|NEIN|ANDERS)\W*$"#, in: z, optionen: [.caseInsensitive]).isEmpty {
                    urteilGelesen = true
                    a.anders = !z.uppercased().hasPrefix("OK")
                } else if z.hasPrefix("✎") {
                    a.schritt = Schritt.lesen(String(z.dropFirst()))
                }
            } else if z.hasPrefix("→") {
                if a.woran.isEmpty { a.woran = String(z.dropFirst()).trimmingCharacters(in: .whitespaces) }
            } else if !z.hasPrefix("✎"), a.satz.isEmpty {
                a.satz = z
            }
        }
        return a
    }

    static func stiftZeile(_ text: String, amEnde: Bool) -> String? {
        var zeilen = text.components(separatedBy: "\n")
        if !amEnde { zeilen.removeLast() }
        for roh in zeilen {
            let z = sauber(roh)
            if z.hasPrefix("✎") { return String(z.dropFirst()).trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }

    private static func sauber(_ zeile: String) -> String {
        zeile.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "`*")).trimmingCharacters(in: .whitespaces)
    }
}

enum Beleg {
    enum Treffer: String, Sendable {
        case getroffen
        case daneben
        case nichts
    }

    enum Folge: String, Sendable {
        case vor
        case bleibt
        case neu
    }

    struct Befund: Sendable {
        var treffer: Treffer
        var bild: Bildvergleich.Stand
        var folge: Folge
        var satz: String?
        var kreuz: CGPoint?
        var abstand: Double?
        var eingabe: Eingabe.Art?
        var stelle = false

        var ohneWirkung: Bool { bild == .unveraendert && !stelle }
    }

    static func radius(breite: CGFloat) -> CGFloat { 40 / 1440 * breite }

    static let ausgefuehrtVeraendert = "Beleg der App: Der Schritt wurde ausgeführt, und das Bild hat sich danach sichtbar verändert."
    static let ausgefuehrtKaum = "Beleg der App: Der Schritt wurde ausgeführt. Im Bild hat sich dabei kaum etwas verändert."
    static let ohneZutun = "Beleg der App: Diesen Schritt hat er noch nicht ausgeführt. Ohne sein Zutun hat sich das Bild sichtbar verändert."
    static let waehrendAufrufVonSelbst = "Während die App nachdachte, hat sich das Bild ohne sein Zutun verändert."
    static let waehrendAufrufGetan = "Während die App nachdachte, hat er etwas getan, und das Bild hat sich danach verändert."
    static let nichtFeststellbar = " Ob sich das Bild dadurch verändert hat, kann die App hier nicht feststellen."
    static let getipptStelle = "Beleg der App: Er hat getippt. Im Bild hat sich an einer Stelle etwas verändert."
    static let feldFertig = " Im Feld steht der Text der Karte."
    static let feldUnfertig = " Im Feld steht erst ein Teil davon."
    static let nichtMitgelesen = " Was er getippt hat, liest die App nicht mit."

    static func treffer(_ schritt: Schritt, ziel: CGPoint?, zielNach: CGPoint?, flaeche: CGRect?, eingaben: [Eingabe], radius: CGFloat)
        -> (treffer: Treffer, eingabe: Eingabe?, abstand: Double?) {
        guard let letzte = eingaben.last else { return (.nichts, nil, nil) }
        func abstand(_ p: CGPoint, _ q: CGPoint) -> Double { Double(hypot(p.x - q.x, p.y - q.y)) }
        switch schritt.art {
        case .klick, .doppelklick, .rechtsklick, .dreifachklick:
            let klicks = eingaben.filter { $0.art == .klick || $0.art == .rechtsklick }
            guard let ziel, let naechster = klicks.min(by: { abstand($0.ort, ziel) < abstand($1.ort, ziel) }) else { return (.daneben, letzte, nil) }
            let d = abstand(naechster.ort, ziel)
            let drin = flaeche.map { $0.insetBy(dx: -4, dy: -4).contains(naechster.ort) } ?? false
            return d <= Double(radius) || drin ? (.getroffen, naechster, d) : (.daneben, klicks.last, abstand(klicks.last!.ort, ziel))
        case .zieh:
            guard let ziel, let zielNach else { return (.daneben, letzte, nil) }
            let passend = eingaben.first { $0.art == .zieh && abstand($0.ort, ziel) <= 2 * Double(radius) && abstand($0.ende ?? $0.ort, zielNach) <= 2 * Double(radius) }
            return passend.map { (.getroffen, $0, abstand($0.ort, ziel)) } ?? (.daneben, letzte, nil)
        case .scroll:
            return eingaben.first { $0.art == .scroll }.map { (.getroffen, $0, nil) } ?? (.daneben, letzte, nil)
        case .tippe, .taste:
            return eingaben.last { $0.art == .taste }.map { (.getroffen, $0, nil) } ?? (.daneben, letzte, nil)
        case .fertig, .unlesbar:
            return (.daneben, letzte, nil)
        }
    }

    static func befund(_ schritt: Schritt, treffer t: (treffer: Treffer, eingabe: Eingabe?, abstand: Double?), bild: Bildvergleich.Stand,
                       stelle: Bool = false, gelesen: Tippwaechter.Zeugnis? = nil) -> Befund {
        var b = Befund(treffer: t.treffer, bild: bild, folge: .bleibt, abstand: t.abstand, eingabe: t.eingabe?.art)
        switch t.treffer {
        case .nichts:
            if bild == .veraendert {
                b.folge = .neu
                b.satz = ohneZutun
            }
        case .getroffen:
            b.folge = .vor
            let art = t.eingabe?.art
            let wie = art == .taste ? "Er hat getippt" : art == .scroll ? "Er hat gescrollt" : nil
            let getippt = art == .taste && schritt.art == .tippe
            let nachsatz = art != .taste ? "" : !getippt ? nichtMitgelesen
                : gelesen == .fertig ? feldFertig : gelesen == .unfertig ? feldUnfertig : nichtMitgelesen
            b.stelle = getippt && stelle
            if b.stelle, bild == .unveraendert || bild == .kaum {
                b.satz = getipptStelle + nachsatz
                return b
            }
            switch bild {
            case .veraendert:
                b.satz = wie.map { "Beleg der App: \($0), und das Bild hat sich danach sichtbar verändert.\(nachsatz)" } ?? ausgefuehrtVeraendert
            case .kaum:
                b.satz = wie.map { "Beleg der App: \($0). Im Bild hat sich dabei kaum etwas verändert.\(nachsatz)" } ?? ausgefuehrtKaum
            case .unveraendert:
                b.satz = "Beleg der App: \(wie ?? "Der Klick saß auf dem Ziel"), aber im Bild hat sich danach nichts sichtbar verändert, auch nach 1,5 Sekunden nicht.\(nachsatz)"
            case .unklar:
                b.satz = "Beleg der App: \(wie ?? "Der Schritt wurde ausgeführt").\(nichtFeststellbar)\(nachsatz)"
            }
        case .daneben:
            guard bild != .unveraendert else { return b }
            b.folge = .neu
            let was: String
            switch t.eingabe?.art {
            case .klick, .rechtsklick:
                was = "Er hat woanders geklickt, die Stelle ist im Bild mit einem Kreuz markiert."
                b.kreuz = t.eingabe?.ort
            case .zieh:
                was = "Er hat stattdessen etwas mit der Maus gezogen, das Ende ist im Bild mit einem Kreuz markiert."
                b.kreuz = t.eingabe?.ende ?? t.eingabe?.ort
            case .scroll: was = "Er hat stattdessen gescrollt."
            case .taste: was = "Er hat stattdessen getippt. Was, liest die App nicht mit."
            case nil: was = "Er hat etwas anderes getan."
            }
            let danach = bild == .veraendert ? " Das Bild hat sich danach sichtbar verändert." : bild == .kaum ? " Im Bild hat sich dabei ein wenig verändert." : nichtFeststellbar
            b.satz = "Beleg der App: Diesen Schritt hat er nicht ausgeführt. \(was)\(danach)"
        }
        return b
    }
}

enum Begleittext {
    static let hinweisSchritt = "Hinweis der App: Diesen Schritt hast du jetzt zweimal genannt, und beide Male hat sich das Bild danach nicht sichtbar verändert. Nenne einen anderen Weg zum Ziel."
    static let hinweisStand = "Hinweis der App: Genau dieser Stand des Bildschirms war schon zweimal da. Nenne einen anderen Weg zum Ziel."

    static func nachricht(ziel: String, erledigt: [String], letzter: String?, beleg: String?, hinweis: String?, breite: Int, hoehe: Int) -> String {
        var stand = Aufgabenstand(ziel: ziel)
        for (i, e) in erledigt.enumerated() { stand.erledigt(e, karte: i + 1, nachweis: .gesehen) }
        return nachricht(stand: stand, letzter: letzter, beleg: beleg, hinweis: hinweis, breite: breite, hoehe: hoehe)
    }

    static func nachricht(stand: Aufgabenstand, letzter: String?, beleg: String?, hinweis: String?, breite: Int, hoehe: Int) -> String {
        var z = stand.zeilen()
        if let letzter {
            z += ["", "Letzter Schritt: \(letzter)"]
            if let beleg { z.append(beleg) }
        } else if let beleg {
            z += ["", beleg]
        }
        if let hinweis { z += ["", hinweis] }
        z += ["", "Bild: \(breite) × \(hoehe) Pixel"]
        return z.joined(separator: "\n")
    }

    static func anleitung() -> String? {
        var orte: [URL] = []
        if let imPaket = Bundle.main.url(forResource: "begleiten", withExtension: "md") { orte.append(imPaket) }
        for ort in orte {
            if let text = try? String(contentsOf: ort, encoding: .utf8) {
                let sauber = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !sauber.isEmpty { return sauber }
            }
        }
        return nil
    }
}

enum Bildhelfer {
    static func aufKante(_ bild: CGImage, _ kante: Int) -> CGImage? {
        let faktor = min(1, CGFloat(kante) / CGFloat(max(bild.width, bild.height)))
        guard faktor < 1 else { return bild }
        let b = Int((CGFloat(bild.width) * faktor).rounded()), h = Int((CGFloat(bild.height) * faktor).rounded())
        guard let c = leinwand(b, h, wie: bild) else { return nil }
        c.interpolationQuality = .high
        c.draw(bild, in: CGRect(x: 0, y: 0, width: b, height: h))
        return c.makeImage()
    }

    static func mitKreuz(_ bild: CGImage, bei pixel: CGPoint) -> CGImage? {
        let b = bild.width, h = bild.height
        guard let c = leinwand(b, h, wie: bild) else { return nil }
        c.draw(bild, in: CGRect(x: 0, y: 0, width: b, height: h))
        let x = pixel.x, y = CGFloat(h) - pixel.y, arm: CGFloat = 9
        c.setLineCap(.round)
        for (farbe, breite) in [(CGColor(gray: 0, alpha: 0.9), CGFloat(6)), (CGColor(srgbRed: 1, green: 0, blue: 1, alpha: 1), CGFloat(3))] {
            c.setStrokeColor(farbe)
            c.setLineWidth(breite)
            c.strokeLineSegments(between: [CGPoint(x: x - arm, y: y - arm), CGPoint(x: x + arm, y: y + arm),
                                           CGPoint(x: x - arm, y: y + arm), CGPoint(x: x + arm, y: y - arm)])
        }
        return c.makeImage()
    }

    static func ausschnitt(_ bild: CGImage, um pixel: CGPoint, seite: Int) -> CGImage? {
        let s = min(seite, bild.width, bild.height)
        let x = min(max(0, Int(pixel.x.rounded()) - s / 2), bild.width - s), y = min(max(0, Int(pixel.y.rounded()) - s / 2), bild.height - s)
        return bild.cropping(to: CGRect(x: x, y: y, width: s, height: s))
    }

    private static func leinwand(_ b: Int, _ h: Int, wie bild: CGImage) -> CGContext? {
        func neu(_ raum: CGColorSpace) -> CGContext? {
            CGContext(data: nil, width: b, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: raum, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        }
        return bild.colorSpace.flatMap { $0.model == .rgb ? neu($0) : nil } ?? neu(CGColorSpaceCreateDeviceRGB())
    }
}

func funde(_ muster: String, in text: String, optionen: NSRegularExpression.Options = []) -> [[String]] {
    guard let r = try? NSRegularExpression(pattern: muster, options: optionen) else { return [] }
    let ns = text as NSString
    return r.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
        (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
    }
}

private func ersetzen(_ muster: String, in text: String, durch neu: String) -> String {
    text.replacingOccurrences(of: muster, with: neu, options: .regularExpression)
}
