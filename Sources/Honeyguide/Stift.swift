import AppKit
import ImageIO
import QuartzCore

struct CodeRaster: Sendable {
    let x0: CGFloat
    let zeichenBreite: CGFloat
    let y0: CGFloat
    let zeilenHoehe: CGFloat
    let treffer: Int
    let restfehlerX: CGFloat
    let restfehlerY: CGFloat
    let groessterFehlerX: CGFloat
    let sichtbarVon: Int
    let sichtbarBis: Int

    func rahmen(zeile: Int, von: Int, bis: Int) -> CGRect {
        CGRect(x: x0 + CGFloat(von) * zeichenBreite, y: y0 + CGFloat(zeile) * zeilenHoehe - zeilenHoehe / 2,
               width: CGFloat(bis - von) * zeichenBreite, height: zeilenHoehe)
    }

    nonisolated(unsafe) static var tabBreite = 4

    static func spalte(_ text: String, bis index: Int, tabs: Int = CodeRaster.tabBreite) -> Int {
        var s = 0
        for z in text.prefix(index) { s += z == "\t" ? tabs - s % tabs : 1 }
        return s
    }

    private static func gerade(_ punkte: [(x: CGFloat, y: CGFloat)]) -> (a: CGFloat, b: CGFloat)? {
        guard punkte.count >= 2 else { return nil }
        let n = CGFloat(punkte.count)
        let sx = punkte.reduce(0) { $0 + $1.x }, sy = punkte.reduce(0) { $0 + $1.y }
        let sxx = punkte.reduce(0) { $0 + $1.x * $1.x }, sxy = punkte.reduce(0) { $0 + $1.x * $1.y }
        let nenner = n * sxx - sx * sx
        guard abs(nenner) > 0.001 else { return nil }
        let b = (n * sxy - sx * sy) / nenner
        return ((sy - b * sx) / n, b)
    }

    private static func medianGerade(_ punkte: [(x: CGFloat, y: CGFloat)]) -> (a: CGFloat, b: CGFloat)? {
        var steigungen: [CGFloat] = []
        for i in punkte.indices {
            for j in punkte.indices where j > i && abs(punkte[j].x - punkte[i].x) > 0.001 {
                steigungen.append((punkte[j].y - punkte[i].y) / (punkte[j].x - punkte[i].x))
            }
        }
        guard !steigungen.isEmpty else { return nil }
        steigungen.sort()
        let b = steigungen[steigungen.count / 2]
        let achsen = punkte.map { $0.y - b * $0.x }.sorted()
        return (achsen[achsen.count / 2], b)
    }

    private static func robusteGerade(_ start: [(x: CGFloat, y: CGFloat)], grenze: CGFloat) -> (a: CGFloat, b: CGFloat, punkte: [(x: CGFloat, y: CGFloat)])? {
        guard var g = medianGerade(start) else { return nil }
        var punkte = start
        for _ in 0..<4 {
            let rest = punkte.map { abs($0.y - (g.a + g.b * $0.x)) }.sorted()
            let median = rest[rest.count / 2]
            let schranke = max(grenze, median * 2.5)
            let gut = punkte.filter { abs($0.y - (g.a + g.b * $0.x)) <= schranke }
            if gut.count == punkte.count { break }
            punkte = gut
            guard let neu = gerade(punkte) else { return nil }
            g = neu
        }
        guard let g = gerade(punkte) else { return nil }
        return (g.a, g.b, punkte)
    }

    static func kalibrieren(lage: VSCodeLage?, texte: [Stelle]) -> CodeRaster? {
        guard let datei = lage?.datei else { return nil }
        tabBreite = datei.tabs ?? 4
        func schluessel(_ s: String) -> String { s.filter { !$0.isWhitespace } }
        var anzahl: [String: Int] = [:]
        var nachSchluessel: [String: VSCodeLage.Zeile] = [:]
        for z in datei.zeilen {
            let k = schluessel(z.text)
            guard k.count >= 6 else { continue }
            anzahl[k, default: 0] += 1
            nachSchluessel[k] = z
        }
        var paare: [(zeile: VSCodeLage.Zeile, stelle: Stelle)] = []
        var offen: [Stelle] = []
        for t in texte {
            let k = schluessel(t.name)
            if anzahl[k] == 1, let z = nachSchluessel[k] { paare.append((z, t)) } else if k.count >= 6 { offen.append(t) }
        }
        if let mitte = paare.map(\.zeile.nr).sorted().dropFirst(paare.count / 2).first {
            let nahe = datei.zeilen.filter { abs($0.nr - mitte) <= 80 && anzahl[schluessel($0.text)] == 1 }
            let vergeben = Set(paare.map(\.zeile.nr))
            for t in offen {
                let k = schluessel(t.name)
                if let z = nahe.first(where: { !vergeben.contains($0.nr) && Sehen.aehnlich(k, schluessel($0.text)) > 0.9 }) { paare.append((z, t)) }
            }
        }
        var ys: [(x: CGFloat, y: CGFloat)] = []
        var xs: [(x: CGFloat, y: CGFloat)] = []
        for (zeile, t) in paare {
            let code = zeile.text.trimmingCharacters(in: .whitespaces)
            let einzug = zeile.text.prefix { $0 == " " || $0 == "\t" }.count
            ys.append((CGFloat(zeile.nr), t.rahmen.midY))
            xs.append((CGFloat(spalte(zeile.text, bis: einzug)), t.rahmen.minX))
            xs.append((CGFloat(spalte(zeile.text, bis: einzug + code.count)), t.rahmen.maxX))
        }
        guard let gy = robusteGerade(ys, grenze: 3), let gx = robusteGerade(xs, grenze: 3), gy.punkte.count >= 2 else { return nil }
        func fehler(_ g: (a: CGFloat, b: CGFloat, punkte: [(x: CGFloat, y: CGFloat)])) -> CGFloat {
            g.punkte.reduce(0) { $0 + abs($1.y - (g.a + g.b * $1.x)) } / CGFloat(g.punkte.count)
        }
        guard gy.punkte.count >= 3, fehler(gx) <= 2.5, fehler(gy) <= 2.5, abs(gy.b) > 8 else { return nil }
        let nummern = gy.punkte.map { Int($0.x) }
        func imBild(_ nr: Int) -> Bool? {
            guard let z = datei.zeilen.first(where: { $0.nr == nr }) else { return false }
            let k = schluessel(z.text)
            if k.isEmpty { return nil }
            let y = gy.a + gy.b * CGFloat(nr)
            return texte.contains { t in
                abs(t.rahmen.midY - y) < gy.b * 0.5 && t.rahmen.minX > gx.a - 4 && {
                    let stueck = schluessel(t.name)
                    return k.contains(stueck) || Sehen.aehnlich(stueck, k) > 0.55
                }()
            }
        }
        func ausdehnen(_ start: Int, _ schritt: Int) -> Int {
            var letzte = start, nr = start + schritt, luecke = 0
            while nr >= 1, nr <= datei.zeilenzahl, luecke <= 3 {
                switch imBild(nr) {
                case true?: letzte = nr; luecke = 0
                case false?: return letzte
                case nil: luecke += 1
                }
                nr += schritt
            }
            return letzte
        }
        return CodeRaster(x0: gx.a, zeichenBreite: gx.b, y0: gy.a, zeilenHoehe: gy.b, treffer: gy.punkte.count,
                          restfehlerX: fehler(gx), restfehlerY: fehler(gy),
                          groessterFehlerX: gx.punkte.map { abs($0.y - (gx.a + gx.b * $0.x)) }.max() ?? 0,
                          sichtbarVon: ausdehnen(nummern.min() ?? 1, -1), sichtbarBis: ausdehnen(nummern.max() ?? 1, 1))
    }
}

struct StiftBefehl: Sendable {
    var art: String
    var anker: [String] = []
    var texte: [String] = []
    var farbe: String?
    var sicherheit: String?
}

enum StiftSprache {
    static let arten: Set<String> = ["ring", "strich", "marker", "notiz", "pfeil", "weg", "nummer", "blass", "spot", "tausch", "frei", "klammer", "zuerst"]
    private static let farben: Set<String> = ["rot", "gruen", "grün", "blau", "orange", "gelb", "lila"]

    private static func zerlegen(_ zeile: String) -> [String] {
        var teile: [String] = []
        var aktuell = ""
        var inText = false
        var davor: Character = " "
        for z in zeile {
            defer { davor = z }
            if z == "\"" && davor != "\\" { inText.toggle(); aktuell.append(z); continue }
            if z.isWhitespace && !inText {
                if !aktuell.isEmpty { teile.append(aktuell); aktuell = "" }
                continue
            }
            aktuell.append(z)
        }
        if !aktuell.isEmpty { teile.append(aktuell) }
        return teile
    }

    static func lesen(_ zeile: String) -> StiftBefehl? {
        var teile = zerlegen(zeile.trimmingCharacters(in: .whitespaces))
        guard !teile.isEmpty else { return nil }
        if teile[0] == "✎" { teile.removeFirst() }
        guard let art = teile.first, arten.contains(art) else { return nil }
        var b = StiftBefehl(art: art)
        for t in teile.dropFirst() {
            if t == ">" { continue }
            if farben.contains(t) { b.farbe = t; continue }
            if t == "sicher" || t == "unsicher" { b.sicherheit = t; continue }
            if t.hasPrefix("\"") && t.hasSuffix("\"") && t.count >= 2 {
                b.texte.append(String(t.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\""))
                continue
            }
            b.anker.append(t)
        }
        return b
    }
}

struct StiftLage {
    let aufnahme: Aufnahme
    let raster: CodeRaster?

    enum Fehler: Error, CustomStringConvertible {
        case unbekannt(String), nichtImText(String, String), nichtSichtbar(String), keinRaster, mehrdeutig(String, String)
        var description: String {
            switch self {
            case .unbekannt(let a): return "Stelle unbekannt: \(a)"
            case .nichtImText(let t, let a): return "„\(t)“ steht nicht in \(a)"
            case .nichtSichtbar(let a): return "nicht zu sehen: \(a)"
            case .keinRaster: return "kein Code-Raster"
            case .mehrdeutig(let t, let a): return "„\(t)“ steht mehrfach in \(a), und es fehlt #n"
            }
        }
    }

    func rahmen(_ anker: String) throws -> CGRect {
        var kern = anker
        var teilText: String?
        var vorkommen = 1
        if let auf = anker.firstIndex(of: "\""), let zu = anker.lastIndex(of: "\""), auf != zu {
            teilText = String(anker[anker.index(after: auf)..<zu]).replacingOccurrences(of: "\\\"", with: "\"")
            let danach = anker[anker.index(after: zu)...]
            if danach.hasPrefix("#"), let n = Int(danach.dropFirst()) { vorkommen = n }
            kern = String(anker[..<auf])
        }
        if kern.hasPrefix("@") {
            let f = aufnahme.fensterRahmen
            let bw = aufnahme.bildGroesse.width > 0 ? aufnahme.bildGroesse.width : 1000
            let bh = aufnahme.bildGroesse.height > 0 ? aufnahme.bildGroesse.height : 1000
            let ecken = kern.dropFirst().split(separator: "-")
            if ecken.count == 2 {
                let a = ecken[0].split(separator: ",").compactMap { Double($0) }, b = ecken[1].split(separator: ",").compactMap { Double($0) }
                guard a.count == 2, b.count == 2 else { throw Fehler.unbekannt(anker) }
                return CGRect(x: f.minX + min(a[0], b[0]) / bw * f.width, y: f.minY + min(a[1], b[1]) / bh * f.height,
                              width: abs(b[0] - a[0]) / bw * f.width, height: abs(b[1] - a[1]) / bh * f.height)
            }
            let z = kern.dropFirst().split(separator: ",").compactMap { Double($0) }
            guard z.count == 2 else { throw Fehler.unbekannt(anker) }
            return CGRect(x: f.minX + z[0] / bw * f.width - 12, y: f.minY + z[1] / bh * f.height - 12, width: 24, height: 24)
        }
        if kern.hasPrefix("c") { return try codeRahmen(kern, teilText: teilText, vorkommen: vorkommen, anker: anker) }
        guard let s = aufnahme.stelle(kern) else { throw Fehler.unbekannt(anker) }
        guard let teilText else { return s.rahmen }
        guard let r = s.name.range(of: teilText, options: .caseInsensitive), !s.name.isEmpty else {
            throw Fehler.nichtImText(teilText, kern)
        }
        let n = CGFloat(s.name.count)
        let von = CGFloat(s.name.distance(from: s.name.startIndex, to: r.lowerBound)) / n
        let bis = CGFloat(s.name.distance(from: s.name.startIndex, to: r.upperBound)) / n
        return CGRect(x: s.rahmen.minX + von * s.rahmen.width, y: s.rahmen.minY, width: (bis - von) * s.rahmen.width, height: s.rahmen.height)
    }

    private func codeRahmen(_ kern: String, teilText: String?, vorkommen: Int, anker: String) throws -> CGRect {
        guard let raster, let datei = aufnahme.vscode?.datei else { throw Fehler.keinRaster }
        let bereich = sichtbar(raster, datei)
        if kern.contains("-") {
            let z = kern.split(separator: "-").compactMap { Int($0.drop { !$0.isNumber }) }
            guard z.count == 2, z[0] <= z[1] else { throw Fehler.unbekannt(anker) }
            let oben = max(z[0], bereich[0]), unten = min(z[1], bereich[1])
            guard oben <= unten else { throw Fehler.nichtSichtbar(anker) }
            let laengste = datei.zeilen.filter { $0.nr >= oben && $0.nr <= unten }
                .map { CodeRaster.spalte($0.text, bis: $0.text.count) }.max() ?? 1
            let a = raster.rahmen(zeile: oben, von: 0, bis: laengste + 2), b = raster.rahmen(zeile: unten, von: 0, bis: 1)
            return CGRect(x: a.minX - 2, y: a.minY, width: a.width + 2, height: b.maxY - a.minY)
        }
        guard let nr = Int(kern.dropFirst()), let zeile = datei.zeilen.first(where: { $0.nr == nr }) else { throw Fehler.unbekannt(anker) }
        guard nr >= bereich[0], nr <= bereich[1] else { throw Fehler.nichtSichtbar(anker) }
        let text = zeile.text
        if let teilText {
            if vorkommen == 1, !anker.contains("#"), text.components(separatedBy: teilText).count > 2 { throw Fehler.mehrdeutig(teilText, kern) }
            var suche = text.startIndex..<text.endIndex
            var gefunden: Range<String.Index>?
            for _ in 0..<vorkommen {
                guard let r = text.range(of: teilText, range: suche) else { throw Fehler.nichtImText(teilText, kern) }
                gefunden = r
                suche = r.upperBound..<text.endIndex
            }
            let von = text.distance(from: text.startIndex, to: gefunden!.lowerBound)
            let bis = text.distance(from: text.startIndex, to: gefunden!.upperBound)
            return raster.rahmen(zeile: nr, von: CodeRaster.spalte(text, bis: von), bis: CodeRaster.spalte(text, bis: bis))
        }
        let einzug = text.prefix { $0 == " " || $0 == "\t" }.count
        let ende = text.trimmingCharacters(in: .whitespaces).count + einzug
        return raster.rahmen(zeile: nr, von: CodeRaster.spalte(text, bis: einzug), bis: max(CodeRaster.spalte(text, bis: ende), CodeRaster.spalte(text, bis: einzug) + 1))
    }

    private func sichtbar(_ raster: CodeRaster, _ datei: VSCodeLage.Datei) -> [Int] {
        guard let b = datei.sichtbar.first, b.count == 2, b[1] > b[0] else { return [raster.sichtbarVon, raster.sichtbarBis] }
        return [min(b[0], raster.sichtbarVon), max(b[1], raster.sichtbarBis)]
    }

    var codeRechts: CGFloat? {
        guard let raster, let datei = aufnahme.vscode?.datei else { return nil }
        let bereich = sichtbar(raster, datei)
        let laengste = datei.zeilen.filter { $0.nr >= bereich[0] && $0.nr <= bereich[1] }
            .map { CodeRaster.spalte($0.text, bis: $0.text.count) }.max() ?? 0
        return raster.x0 + CGFloat(laengste) * raster.zeichenBreite
    }

    func editorAuftraege(_ b: StiftBefehl) throws -> [[String: Any]] {
        guard let datei = aufnahme.vscode?.datei else { throw Fehler.keinRaster }
        func spanne(_ anker: String) throws -> [String: Any] {
            var kern = anker
            var teil: String?
            var vorkommen = 1
            if let auf = anker.firstIndex(of: "\""), let zu = anker.lastIndex(of: "\""), auf != zu {
                teil = String(anker[anker.index(after: auf)..<zu]).replacingOccurrences(of: "\\\"", with: "\"")
                let danach = anker[anker.index(after: zu)...]
                if danach.hasPrefix("#"), let n = Int(danach.dropFirst()) { vorkommen = n }
                kern = String(anker[..<auf])
            }
            guard kern.hasPrefix("c") else { throw Fehler.unbekannt(anker) }
            if kern.contains("-") {
                let z = kern.split(separator: "-").compactMap { Int($0.drop { !$0.isNumber }) }
                guard z.count == 2 else { throw Fehler.unbekannt(anker) }
                return ["zeile": z[0], "bisZeile": z[1]]
            }
            guard let nr = Int(kern.dropFirst()), let zeile = datei.zeilen.first(where: { $0.nr == nr }) else { throw Fehler.unbekannt(anker) }
            guard let teil else { return ["zeile": nr] }
            if vorkommen == 1, !anker.contains("#"), zeile.text.components(separatedBy: teil).count > 2 { throw Fehler.mehrdeutig(teil, kern) }
            var suche = zeile.text.startIndex..<zeile.text.endIndex
            var gefunden: Range<String.Index>?
            for _ in 0..<vorkommen {
                guard let r = zeile.text.range(of: teil, range: suche) else { throw Fehler.nichtImText(teil, kern) }
                gefunden = r
                suche = r.upperBound..<zeile.text.endIndex
            }
            return ["zeile": nr, "von": zeile.text[..<gefunden!.lowerBound].utf16.count, "bis": zeile.text[..<gefunden!.upperBound].utf16.count]
        }
        func auftrag(_ form: String, _ anker: String, text: String? = nil) throws -> [String: Any] {
            var a = try spanne(anker)
            a["pfad"] = datei.pfad
            a["form"] = form
            if let f = b.farbe { a["farbe"] = f }
            if let text { a["text"] = text }
            return a
        }
        switch b.art {
        case "ring", "strich", "marker", "spot", "blass":
            return try b.anker.map { try auftrag(b.art, $0) }
        case "zuerst":
            return try b.anker.prefix(1).map { try auftrag("ring", $0) }
        case "klammer":
            guard let anker = b.anker.first, let erste = StiftLage.codeZeile(anker) else { throw Fehler.unbekannt("zu wenige Stellen") }
            var liste = [try auftrag("klammer", anker)]
            if let text = b.texte.first { liste.append(try auftrag("notiz", "c\(erste)", text: text)) }
            return liste
        case "notiz", "tausch", "nummer":
            guard let anker = b.anker.first else { throw Fehler.unbekannt("zu wenige Stellen") }
            return [try auftrag(b.art, anker, text: b.texte.first ?? "")]
        case "pfeil":
            guard b.anker.count == 2, let von = StiftLage.codeZeile(b.anker[0]) else { throw Fehler.unbekannt("zu wenige Stellen") }
            let schild = (b.texte.first.map { L("← line %ld: %@", von, $0) }) ?? L("← comes from line %ld", von)
            return [try auftrag("strich", b.anker[0]), try auftrag("strich", b.anker[1]), try auftrag("notiz", b.anker[1], text: schild)]
        case "weg", "frei":
            return try b.anker.map { try auftrag("strich", $0) }
        default:
            throw Fehler.unbekannt(b.art)
        }
    }

    static func codeZeile(_ anker: String) -> Int? {
        guard anker.hasPrefix("c") else { return nil }
        return Int(anker.dropFirst().prefix { $0.isNumber })
    }

    func istSichtbar(anker: String) -> Bool {
        guard anker.hasPrefix("c") else { return true }
        let kern = anker.prefix { $0 != "\"" }
        let z = kern.split(separator: "-").compactMap { Int($0.drop { !$0.isNumber }) }
        guard let von = z.first else { return true }
        return (von...max(von, z.last ?? von)).contains { istSichtbar(zeile: $0) }
    }

    func istSichtbar(zeile: Int) -> Bool {
        guard let raster, let datei = aufnahme.vscode?.datei else { return false }
        let b = sichtbar(raster, datei)
        return zeile >= b[0] && zeile <= b[1]
    }

    func deckt(_ k: CGRect) -> Bool {
        guard let raster, let datei = aufnahme.vscode?.datei else { return false }
        let von = Int(((k.minY - raster.y0) / raster.zeilenHoehe).rounded())
        let bis = Int(((k.maxY - raster.y0) / raster.zeilenHoehe).rounded())
        return datei.zeilen.contains { z in
            guard z.nr >= von, z.nr <= bis else { return false }
            let einzug = z.text.prefix { $0 == " " || $0 == "\t" }.count
            let links = raster.x0 + CGFloat(CodeRaster.spalte(z.text, bis: einzug)) * raster.zeichenBreite
            let rechts = raster.x0 + CGFloat(CodeRaster.spalte(z.text, bis: z.text.count)) * raster.zeichenBreite
            return z.text.trimmingCharacters(in: .whitespaces).isEmpty == false && k.maxX > links && k.minX < rechts
        }
    }

    func codeRechts(zwischen a: CGRect, _ b: CGRect) -> CGFloat? {
        guard let raster, let datei = aufnahme.vscode?.datei else { return nil }
        let von = Int(((min(a.midY, b.midY) - raster.y0) / raster.zeilenHoehe).rounded())
        let bis = Int(((max(a.midY, b.midY) - raster.y0) / raster.zeilenHoehe).rounded())
        let laengste = datei.zeilen.filter { $0.nr >= von && $0.nr <= bis }.map { CodeRaster.spalte($0.text, bis: $0.text.count) }.max() ?? 0
        return raster.x0 + CGFloat(laengste) * raster.zeichenBreite
    }

    func codeEnde(bei rahmen: CGRect) -> CGFloat? {
        guard let raster, let datei = aufnahme.vscode?.datei else { return nil }
        let nr = Int(((rahmen.midY - raster.y0) / raster.zeilenHoehe).rounded())
        guard let zeile = datei.zeilen.first(where: { $0.nr == nr }) else { return nil }
        let text = zeile.text.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        let ende = raster.x0 + CGFloat(CodeRaster.spalte(text, bis: text.count)) * raster.zeichenBreite
        if !imCode(rahmen, ende: ende) { return nil }
        return ende
    }

    func imCode(_ rahmen: CGRect, ende: CGFloat? = nil) -> Bool {
        guard let raster, let datei = aufnahme.vscode?.datei else { return false }
        var e = ende
        if e == nil {
            let nr = Int(((rahmen.midY - raster.y0) / raster.zeilenHoehe).rounded())
            guard let zeile = datei.zeilen.first(where: { $0.nr == nr }) else { return false }
            let text = zeile.text.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            e = raster.x0 + CGFloat(CodeRaster.spalte(text, bis: text.count)) * raster.zeichenBreite
        }
        return rahmen.maxX >= raster.x0 - 2 * raster.zeichenBreite && rahmen.minX <= (e ?? 0) + 4 * raster.zeichenBreite
    }
}

@MainActor
final class Stift {
    private var fenster: NSWindow?
    private var wurzel: CALayer?
    private var belegt: [CGRect] = []
    private var strichNummer = 0
    private var spuren = 0
    var meide: [CGRect] = []
    private let hell: Bool
    private let aufBild: CGSize?
    var bezug: CGRect = .zero
    var sofort = false
    private(set) var gezeichnet: [CGRect] = []
    var schablone = false
    var unruhe: Unruhe?
    var inhalt: Inhalt?
    struct SchildBezug {
        var rahmen: CGRect
        var teile: [CGRect]
        var linie: Bool
    }
    private(set) var schrittBezuege: [SchildBezug] = []
    var schabloneStaerke: CGFloat = 0.22
    private(set) var schrittStellen: [CGRect] = []
    private(set) var schrittSchilder: [CGRect] = []
    private(set) var schrittLinien: [CGRect] = []
    private var schabloneSchicht: CAShapeLayer?
    private var ohneBewegung: Bool { sofort || Aussehen.bewegungReduzieren }

    init(hellerHintergrund: Bool = false, aufBild: CGSize? = nil) {
        hell = hellerHintergrund
        self.aufBild = aufBild
    }

    private func vorbereiten() -> CALayer {
        if let wurzel { return wurzel }
        let w = CALayer()
        w.isGeometryFlipped = true
        if let aufBild {
            w.frame = CGRect(origin: .zero, size: aufBild)
        } else {
            let hauptHoehe = NSScreen.screens.first?.frame.height ?? 0
            let gesucht = NSRect(x: bezug.midX, y: hauptHoehe - bezug.midY, width: 1, height: 1)
            let schirm = NSScreen.screens.first { $0.frame.intersects(gesucht) }?.frame ?? NSScreen.screens.first?.frame ?? .zero
            let f = Ebenenfenster(contentRect: schirm, styleMask: .borderless, backing: .buffered, defer: false)
            f.isOpaque = false
            f.backgroundColor = .clear
            f.hasShadow = false
            f.ignoresMouseEvents = true
            f.isReleasedWhenClosed = false
            f.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)))
            f.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let ansicht = NSView(frame: NSRect(origin: .zero, size: schirm.size))
            ansicht.wantsLayer = true
            f.contentView = ansicht
            w.frame = ansicht.bounds
            w.bounds = CGRect(x: schirm.minX, y: hauptHoehe - schirm.maxY, width: schirm.width, height: schirm.height)
            ansicht.layer?.addSublayer(w)
            f.orderFrontRegardless()
            fenster = f
        }
        wurzel = w
        return w
    }

    func wegraeumen() {
        fenster?.orderOut(nil)
        fenster = nil
        wurzel?.removeFromSuperlayer()
        wurzel = nil
        belegt = []
        gezeichnet = []
        strichNummer = 0
        spuren = 0
        gruppen = []
        zeigerSchicht = nil
        schrittStellen = []
        schrittSchilder = []
        schrittLinien = []
        schrittSchildListe = []
        schrittBezuege = []
        schabloneSchicht = nil
    }

    func zeigerVergessen() { zeigerStelle = nil }

    private func farbe(_ name: String?) -> NSColor {
        schablone && hell ? Aussehen.Palette(dunkel: false, kontrast: false, deckend: true).stift(name) : StiftFarbe.ns(name)
    }

    private struct Gruppe {
        let art: String
        let schichten: [CALayer]
        var belegt: [CGRect]
    }
    private struct Schild {
        let schicht: CALayer
        var rahmen: CGRect
        let teile: [CGRect]
        var linie: CALayer?
        let farbe: NSColor
        let verbindung: Bool
    }
    private var schrittSchildListe: [Schild] = []
    private var gruppen: [Gruppe] = []
    private var zeigerSchicht: CAShapeLayer?
    private var zeigerStelle: CGPoint?
    private var zeigerSchritt = 0

    func daempfen() {
        schrittStellen = []
        schrittSchilder = []
        schrittLinien = []
        schrittSchildListe = []
        schrittBezuege = []
        CATransaction.begin()
        CATransaction.setAnimationDuration(ohneBewegung ? 0 : 0.22)
        for g in gruppen where g.art != "klammer" && g.art != "blass" {
            for s in g.schichten where s.name != "puls" { s.opacity = s.zPosition == 10 ? 0 : 0.28 }
            belegt.removeAll { g.belegt.contains($0) }
        }
        for g in gruppen where g.art == "klammer" {
            for s in g.schichten { s.opacity = s.zPosition == 10 ? 0.7 : 0.45 }
        }
        CATransaction.commit()
        if schablone { schabloneSetzen() }
    }

    private func puls(_ r: CGRect, _ c: NSColor) {
        guard !ohneBewegung else { return }
        let form = CAShapeLayer()
        let box = r.insetBy(dx: -3, dy: -1)
        form.path = CGPath(roundedRect: box, cornerWidth: 5, cornerHeight: 5, transform: nil)
        form.bounds = box
        form.position = CGPoint(x: box.midX, y: box.midY)
        form.fillColor = nil
        form.strokeColor = c.cgColor
        form.lineWidth = 1.5
        form.opacity = 0
        form.name = "puls"
        vorbereiten().addSublayer(form)
        let wachsen = CABasicAnimation(keyPath: "transform.scale")
        wachsen.fromValue = 1
        wachsen.toValue = min(1.35, 1 + 16 / max(box.width, 1))
        let weg = CABasicAnimation(keyPath: "opacity")
        weg.fromValue = 0.9
        weg.toValue = 0
        let beides = CAAnimationGroup()
        beides.animations = [wachsen, weg]
        beides.duration = 0.5
        beides.timingFunction = Self.raus
        form.add(beides, forKey: "puls")
    }

    @discardableResult
    func zeigeHin(_ r: CGRect) -> Double {
        let wurzel = vorbereiten()
        let ziel = CGPoint(x: r.minX + 1, y: r.maxY - 1)
        let form: CAShapeLayer
        if let z = zeigerSchicht, z.superlayer != nil {
            form = z
        } else {
            form = CAShapeLayer()
            let p = CGMutablePath()
            p.move(to: .zero)
            p.addLine(to: CGPoint(x: 3.2, y: 12.5))
            p.addLine(to: CGPoint(x: 5.8, y: 8.3))
            p.addLine(to: CGPoint(x: 10.5, y: 7.2))
            p.closeSubpath()
            form.path = p
            form.fillColor = farbe(nil).cgColor
            form.strokeColor = NSColor(white: 0.08, alpha: 0.9).cgColor
            form.lineWidth = 1
            form.lineJoin = .round
            form.zPosition = 20
            wurzel.addSublayer(form)
            zeigerSchicht = form
        }
        let start = zeigerStelle ?? meide.first.map { CGPoint(x: $0.minX, y: $0.midY) } ?? ziel
        zeigerStelle = ziel
        zeigerSchritt += 1
        let schritt = zeigerSchritt
        if ohneBewegung {
            form.position = ziel
            form.opacity = 0
            return 0
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        form.position = ziel
        form.opacity = 1
        CATransaction.commit()
        let abstand = hypot(ziel.x - start.x, ziel.y - start.y)
        let dauer = abstand < 2 ? 0 : min(0.42, 0.18 + Double(abstand) / 2400)
        if dauer > 0 {
            let bahn = CGMutablePath()
            bahn.move(to: start)
            let hub = min(46, abstand * 0.14)
            bahn.addQuadCurve(to: ziel, control: CGPoint(x: (start.x + ziel.x) / 2, y: (start.y + ziel.y) / 2 - hub))
            let flug = CAKeyframeAnimation(keyPath: "position")
            flug.path = bahn
            flug.duration = dauer
            flug.calculationMode = .paced
            flug.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.1, 1)
            form.add(flug, forKey: "flug")
        }
        Task { @MainActor [weak self, weak form] in
            try? await Task.sleep(for: .seconds(dauer + 0.9))
            guard let self, let form, self.zeigerSchritt == schritt else { return }
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.3)
            form.opacity = 0
            CATransaction.commit()
        }
        return dauer
    }

    func zeichne(_ b: StiftBefehl, lage: StiftLage) -> String? {
        let vorher = Set((vorbereiten().sublayers ?? []).map(ObjectIdentifier.init))
        let belegtVorher = belegt.count
        defer {
            let neu = (vorbereiten().sublayers ?? []).filter { !vorher.contains(ObjectIdentifier($0)) && $0 !== zeigerSchicht && $0 !== schabloneSchicht }
            if !neu.isEmpty { gruppen.append(Gruppe(art: b.art, schichten: neu, belegt: Array(belegt.dropFirst(belegtVorher)))) }
        }
        do {
            let rahmen = try b.anker.map { try lage.rahmen($0) }
            gezeichnet += rahmen
            if b.art != "blass" && b.art != "spot" { schrittStellen += b.art == "klammer" ? [] : rahmen }
            let c = farbe(b.farbe)
            defer { if schablone { schilderAusweichen(); schabloneSetzen() } }
            switch b.art {
            case "ring": try fordern(rahmen, 1); ring(um: rahmen[0], c); puls(rahmen[0], c)
            case "zuerst":
                try fordern(rahmen, 1)
                ring(um: rahmen[0], c)
                puls(rahmen[0], c)
                notiz(b.texte.first ?? "Klick", bei: rahmen[0], c, lage: lage)
            case "strich": try fordern(rahmen, 1); strich(unter: rahmen[0], c); puls(rahmen[0], c)
            case "marker": try fordern(rahmen, 1); leuchte(rahmen[0], c); puls(rahmen[0], c)
            case "klammer":
                try fordern(rahmen, 1)
                klammer(rahmen[0], text: b.texte.first, c, lage: lage)
            case "notiz":
                try fordern(rahmen, 1)
                notiz(b.texte.first ?? "", bei: rahmen[0], c, lage: lage)
            case "pfeil":
                try fordern(rahmen, 2)
                pfeil(von: rahmen[0], nach: rahmen[1], c, text: b.texte.first, lage: lage)
            case "weg":
                try fordern(rahmen, 2)
                weg(rahmen.map { CGPoint(x: $0.midX, y: $0.midY) }, c, text: b.texte.first, lage: lage)
            case "nummer":
                try fordern(rahmen, 1)
                nummer(b.texte.first ?? "1", an: rahmen[0], c, lage: lage)
            case "blass": try fordern(rahmen, 1); blass(rahmen[0])
            case "spot": try fordern(rahmen, 1); spot(rahmen, fenster: lage.aufnahme.fensterRahmen)
            case "tausch":
                try fordern(rahmen, 1)
                tausch(rahmen[0], durch: b.texte.first ?? "", lage: lage)
            case "frei":
                try fordern(rahmen, 2)
                frei(rahmen.map { CGPoint(x: $0.midX, y: $0.midY) }, c)
            default: return "unbekannt: \(b.art)"
            }
            strichNummer += 1
            return nil
        } catch {
            return "\(error)"
        }
    }

    private func fordern(_ rahmen: [CGRect], _ n: Int) throws {
        if rahmen.count < n { throw StiftLage.Fehler.unbekannt("zu wenige Stellen") }
    }

    private static let raus = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)

    @discardableResult
    private func linie(_ pfad: CGPath, _ c: NSColor, breite: CGFloat = 1.5, dauer: Double = 0.22, verzoegerung: Double = 0, punkte: [NSNumber]? = nil, saum: Bool = true) -> CAShapeLayer {
        let form = CAShapeLayer()
        form.path = pfad
        form.fillColor = nil
        form.strokeColor = c.cgColor
        form.lineWidth = breite
        form.lineCap = .round
        form.lineJoin = .round
        form.lineDashPattern = punkte
        if saum {
            form.shadowColor = NSColor.black.cgColor
            form.shadowOpacity = 0.3
            form.shadowRadius = 1.5
            form.shadowOffset = .zero
        }
        vorbereiten().addSublayer(form)
        if ohneBewegung { return form }
        let ziehen = CABasicAnimation(keyPath: "strokeEnd")
        ziehen.fromValue = 0
        ziehen.toValue = 1
        ziehen.duration = dauer
        ziehen.beginTime = CACurrentMediaTime() + verzoegerung
        ziehen.fillMode = .backwards
        ziehen.timingFunction = Self.raus
        form.add(ziehen, forKey: "ziehen")
        return form
    }

    private func toenung(_ r: CGRect, _ c: NSColor, _ staerke: CGFloat, rand: Bool = true) {
        let box = r.insetBy(dx: -2, dy: 0.5)
        let form = CAShapeLayer()
        form.path = CGPath(roundedRect: box, cornerWidth: min(4, box.height / 2), cornerHeight: min(4, box.height / 2), transform: nil)
        form.fillColor = c.withAlphaComponent(staerke).cgColor
        if rand {
            form.strokeColor = c.withAlphaComponent(0.4).cgColor
            form.lineWidth = 0.75
        }
        vorbereiten().addSublayer(form)
        einblenden(form)
    }

    private func leuchte(_ r: CGRect, _ c: NSColor) {
        let box = r.insetBy(dx: -1, dy: 0)
        let form = CAShapeLayer()
        form.path = CGPath(roundedRect: box, cornerWidth: 3, cornerHeight: 3, transform: nil)
        form.fillColor = c.withAlphaComponent(0.32).cgColor
        form.strokeColor = c.cgColor
        form.lineWidth = 1.25
        form.shadowColor = c.cgColor
        form.shadowOpacity = 0.55
        form.shadowRadius = 6
        form.shadowOffset = .zero
        vorbereiten().addSublayer(form)
        einblenden(form)
    }

    private func ring(um r: CGRect, _ c: NSColor) {
        let gross = r.height > 40
        let box = r.insetBy(dx: gross ? -2 : -4, dy: gross ? -2 : -1.5)
        let radius = gross ? 10 : min(6, box.height / 2)
        let form = CAShapeLayer()
        form.path = CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)
        form.fillColor = c.withAlphaComponent(gross ? 0.05 : 0.12).cgColor
        form.strokeColor = c.cgColor
        form.lineWidth = 1.5
        form.shadowColor = c.cgColor
        form.shadowOpacity = 0.35
        form.shadowRadius = 5
        form.shadowOffset = .zero
        vorbereiten().addSublayer(form)
        if schablone { skizzieren(form) } else { einblenden(form) }
    }

    private func skizzieren(_ form: CAShapeLayer, dauer: Double = 0.28) {
        guard !ohneBewegung else { return }
        let ziehen = CABasicAnimation(keyPath: "strokeEnd")
        ziehen.fromValue = 0
        ziehen.toValue = 1
        ziehen.duration = dauer
        ziehen.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0.05, 0.25, 1)
        form.add(ziehen, forKey: "ziehen")
        let fuellen = CABasicAnimation(keyPath: "fillColor")
        fuellen.fromValue = form.fillColor.map { $0.copy(alpha: 0) } ?? nil
        fuellen.toValue = form.fillColor
        fuellen.duration = dauer
        form.add(fuellen, forKey: "fuellen")
    }

    private func schabloneSetzen() {
        let w = vorbereiten()
        guard !schrittStellen.isEmpty, schabloneStaerke > 0 else {
            schabloneSchicht?.removeFromSuperlayer()
            schabloneSchicht = nil
            return
        }
        let loecher = CGMutablePath()
        for r in schrittStellen { loecher.addRoundedRect(in: r.insetBy(dx: -7, dy: -5), cornerWidth: 8, cornerHeight: 8) }
        let pfad = CGPath(rect: w.bounds, transform: nil).subtracting(loecher.union(loecher))
        let staerke = min(0.7, schabloneStaerke + (Aussehen.kontrastErhoehen ? 0.1 : 0))
        if let form = schabloneSchicht, form.superlayer != nil {
            form.path = pfad
            return
        }
        let form = CAShapeLayer()
        form.path = pfad
        form.fillColor = NSColor.black.withAlphaComponent(staerke).cgColor
        form.zPosition = -20
        form.name = "schablone"
        w.insertSublayer(form, at: 0)
        einblenden(form)
        schabloneSchicht = form
    }

    private func strich(unter r: CGRect, _ c: NSColor) {
        let y = r.maxY - 2
        let pfad = CGMutablePath()
        pfad.move(to: CGPoint(x: r.minX, y: y))
        pfad.addLine(to: CGPoint(x: r.maxX, y: y))
        linie(pfad, c, breite: 1.5, dauer: 0.16)
    }

    private func klammer(_ r: CGRect, text: String?, _ c: NSColor, lage: StiftLage) {
        let flaeche = CAShapeLayer()
        let box = CGRect(x: r.minX - 3, y: r.minY + 0.5, width: r.width + 8, height: r.height - 1)
        flaeche.path = CGPath(roundedRect: box, cornerWidth: 5, cornerHeight: 5, transform: nil)
        flaeche.fillColor = c.withAlphaComponent(0.07).cgColor
        vorbereiten().insertSublayer(flaeche, at: 0)
        einblenden(flaeche)
        let balken = CGMutablePath()
        balken.addRoundedRect(in: CGRect(x: r.minX - 8, y: r.minY + 2, width: 2.5, height: r.height - 4), cornerWidth: 1.25, cornerHeight: 1.25)
        let b = CAShapeLayer()
        b.path = balken
        b.fillColor = c.cgColor
        vorbereiten().addSublayer(b)
        einblenden(b)
        belegt.append(CGRect(x: box.minX, y: box.minY, width: 0, height: box.height))
        guard let text, !text.isEmpty else { return }
        let s = schild(text, c)
        let bb = s.bounds.width, bh = s.bounds.height
        var plaetze = [CGPoint(x: box.maxX + 8, y: r.minY + 1), CGPoint(x: box.minX + 2, y: r.minY - bh + 1), CGPoint(x: box.minX + 2, y: r.maxY - 1)]
        if let feld = meide.first { plaetze.append(CGPoint(x: feld.minX - bb - 10, y: r.minY + 1)) }
        let f = lage.aufnahme.fensterRahmen
        let passt = plaetze.first { p in
            let k = CGRect(x: p.x, y: p.y, width: bb, height: bh)
            return istFrei(k, f) && !lage.deckt(k.insetBy(dx: 0, dy: 3))
        } ?? plaetze[plaetze.count - 1]
        let k = CGRect(x: passt.x, y: passt.y, width: bb, height: bh)
        belegt.append(k)
        schrittSchilder.append(k)
        schrittBezuege.append(SchildBezug(rahmen: k, teile: [box], linie: false))
        setzen(s, k)
        einblenden(s)
    }

    private func schild(_ text: String, _ c: NSColor?, maxBreite: CGFloat = 280, schrift: NSFont = Aussehen.schrift(.hinweis, .medium), textFarbe: NSColor? = nil) -> CALayer {
        let p = Aussehen.palette
        let inhalt = NSAttributedString(string: text, attributes: [.font: schrift, .foregroundColor: textFarbe ?? p.text])
        let g = inhalt.boundingRect(with: NSSize(width: maxBreite, height: 400), options: [.usesLineFragmentOrigin, .usesFontLeading])
        let tb = ceil(g.width) + 1, th = ceil(g.height) + 1
        let links: CGFloat = c == nil ? 8 : 20
        let aussen = CALayer()
        aussen.bounds = CGRect(x: 0, y: 0, width: tb + links + 8, height: max(22, th + 8))
        aussen.backgroundColor = p.grund.cgColor
        aussen.cornerRadius = 7
        aussen.borderWidth = p.randBreite
        aussen.borderColor = p.rand.cgColor
        aussen.shadowColor = NSColor.black.cgColor
        aussen.shadowOpacity = p.schatten
        aussen.shadowRadius = 6
        aussen.shadowOffset = CGSize(width: 0, height: 2)
        aussen.zPosition = 10
        if let c {
            let punkt = CALayer()
            punkt.frame = CGRect(x: 8, y: aussen.bounds.height / 2 - 3, width: 6, height: 6)
            punkt.backgroundColor = c.cgColor
            punkt.cornerRadius = 3
            aussen.addSublayer(punkt)
        }
        let t = CATextLayer()
        t.string = inhalt
        t.isWrapped = true
        t.contentsScale = 2
        t.frame = CGRect(x: links, y: (aussen.bounds.height - th) / 2, width: tb, height: th)
        aussen.addSublayer(t)
        return aussen
    }

    private func setzen(_ s: CALayer, _ k: CGRect) {
        s.frame = k
        vorbereiten().addSublayer(s)
    }

    private func istFrei(_ k: CGRect, _ f: CGRect) -> Bool {
        k.minX >= f.minX + 4 && k.maxX <= f.maxX - 4 && k.minY >= f.minY + 4 && k.maxY <= f.maxY - 4
            && !belegt.contains { $0.insetBy(dx: -3, dy: -2).intersects(k) } && !meide.contains { $0.insetBy(dx: -6, dy: -6).intersects(k) }
    }

    private func notiz(_ text: String, bei r: CGRect, _ c: NSColor, lage: StiftLage, verbindung: Bool = true) {
        let s = schild(text, c)
        let b = s.bounds.width, h = s.bounds.height
        let f = lage.aufnahme.fensterRahmen
        var kandidaten: [CGPoint] = []
        let ende = lage.codeEnde(bei: r)
        if schablone, ende == nil, let k = schildPlatz(CGSize(width: b, height: h), an: [r]) {
            belegt.append(k)
            schrittSchilder.append(k)
            let linie = verbindung && Self.abstand(k, r) > 10 ? verbinden(r, k, c) : nil
            setzen(s, k)
            einblenden(s, verzoegerung: ohneBewegung ? 0 : 0.18)
            schrittSchildListe.append(Schild(schicht: s, rahmen: k, teile: [r], linie: linie, farbe: c, verbindung: verbindung))
            schrittBezuege.append(SchildBezug(rahmen: k, teile: [r], linie: linie != nil))
            return
        }
        if let ende { kandidaten.append(CGPoint(x: max(ende, r.maxX) + 12, y: r.midY - h / 2)) }
        kandidaten += [CGPoint(x: r.maxX + 10, y: r.midY - h / 2), CGPoint(x: r.minX, y: r.maxY + 6), CGPoint(x: r.minX, y: r.minY - h - 6),
                       CGPoint(x: r.minX - b - 10, y: r.midY - h / 2)]
        if let rechts = lage.codeRechts { kandidaten.append(CGPoint(x: rechts + 34, y: r.midY - h / 2)) }
        let passt = kandidaten.first { p in
            let k = CGRect(x: p.x, y: p.y, width: b, height: h)
            return istFrei(k, f) && !lage.deckt(k)
        } ?? kandidaten[0]
        let k = CGRect(x: passt.x, y: passt.y, width: b, height: h)
        belegt.append(k)
        schrittSchilder.append(k)
        let von = CGPoint(x: (ende ?? r.maxX) + 3, y: r.midY)
        let mitLinie = verbindung && k.minX > r.maxX && (k.minX - von.x > 26 || abs(k.midY - von.y) > 4)
        if mitLinie {
            let pfad = CGMutablePath()
            pfad.move(to: von)
            pfad.addLine(to: CGPoint(x: k.minX, y: k.midY))
            linie(pfad, c.withAlphaComponent(0.4), breite: 1, dauer: 0.12, saum: false)
        }
        schrittBezuege.append(SchildBezug(rahmen: k, teile: [r] + (ende.map { [CGRect(x: $0, y: r.minY, width: 1, height: r.height)] } ?? []), linie: mitLinie))
        setzen(s, k)
        einblenden(s)
    }

    private func platzgeber(linien: Bool = true) -> Platzgeber {
        Platzgeber(unruhe: unruhe, schirm: vorbereiten().bounds, hart: gezeichnet, belegt: linien ? belegt + schrittLinien : belegt,
                   meide: [], inhalt: inhalt)
    }

    private func schildPlatz(_ g: CGSize, an teile: [CGRect]) -> CGRect? {
        func suche(_ p: Platzgeber) -> CGRect? { p.schild(g, an: teile, ausser: teile) }
        if let k = suche(platzgeber()) { return k }
        var p = platzgeber(linien: false)
        if let k = suche(p) { return k }
        p.belegt = []
        return suche(p)
    }

    private static func naechstes(_ teile: [CGRect], zu k: CGRect) -> CGRect? { teile.min { abstand(k, $0) < abstand(k, $1) } }

    private static func abstand(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let dx = max(0, max(a.minX - b.maxX, b.minX - a.maxX)), dy = max(0, max(a.minY - b.maxY, b.minY - a.maxY))
        return hypot(dx, dy)
    }

    private static func strecke(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(b.x - a.x, b.y - a.y) }

    @discardableResult
    private func verbinden(_ r: CGRect, _ k: CGRect, _ c: NSColor) -> CALayer {
        func naechster(_ von: CGRect, zu p: CGPoint) -> CGPoint { CGPoint(x: min(max(p.x, von.minX), von.maxX), y: min(max(p.y, von.minY), von.maxY)) }
        let a = naechster(r.insetBy(dx: -3, dy: -3), zu: CGPoint(x: k.midX, y: k.midY))
        let b = naechster(k, zu: a)
        let pfad = CGMutablePath()
        pfad.move(to: a)
        pfad.addLine(to: b)
        return linie(pfad, c.withAlphaComponent(0.55), breite: 1, dauer: 0.12, saum: false)
    }

    private func schilderAusweichen() {
        for i in schrittSchildListe.indices {
            let alt = schrittSchildListe[i].rahmen
            guard schrittStellen.contains(where: { $0.insetBy(dx: -4, dy: -3).intersects(alt) }), let j = belegt.firstIndex(of: alt) else { continue }
            belegt[j] = .null
            guard let neu = schildPlatz(alt.size, an: schrittSchildListe[i].teile) else {
                belegt[j] = alt
                continue
            }
            belegt[j] = neu
            if let n = schrittSchilder.firstIndex(of: alt) { schrittSchilder[n] = neu }
            for g in gruppen.indices { if let n = gruppen[g].belegt.firstIndex(of: alt) { gruppen[g].belegt[n] = neu } }
            CATransaction.begin()
            CATransaction.setAnimationDuration(ohneBewegung ? 0 : 0.2)
            schrittSchildListe[i].schicht.frame = neu
            CATransaction.commit()
            schrittSchildListe[i].linie?.removeFromSuperlayer()
            schrittSchildListe[i].linie = nil
            let d = schrittSchildListe[i]
            if d.verbindung, let nah = Self.naechstes(d.teile, zu: neu), Self.abstand(neu, nah) > 10 { schrittSchildListe[i].linie = verbinden(nah, neu, d.farbe) }
            schrittSchildListe[i].rahmen = neu
            if let n = schrittBezuege.firstIndex(where: { $0.rahmen == alt }) {
                schrittBezuege[n].rahmen = neu
                schrittBezuege[n].linie = schrittSchildListe[i].linie != nil
            }
        }
    }

    private func einblenden(_ schicht: CALayer, verzoegerung: Double = 0) {
        if ohneBewegung { return }
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 0
        a.toValue = 1
        a.duration = 0.14
        a.beginTime = CACurrentMediaTime() + verzoegerung
        a.fillMode = .backwards
        a.timingFunction = Self.raus
        schicht.add(a, forKey: "einblenden")
    }

    private func pfeil(von a: CGRect, nach b: CGRect, _ c: NSColor, text: String?, lage: StiftLage) {
        let f = lage.aufnahme.fensterRahmen
        let uebereinander = abs(a.midY - b.midY) > abs(a.midX - b.midX) * 0.6
        var start: CGPoint, ziel: CGPoint, c1: CGPoint, c2: CGPoint
        if let endeA = lage.codeEnde(bei: a), let endeB = lage.codeEnde(bei: b), let rechts = lage.codeRechts(zwischen: a, b), abs(a.midY - b.midY) > 2 {
            toenung(a, c, 0.16)
            toenung(b, c, 0.16)
            var spur = rechts + 14 + CGFloat(spuren) * 8
            spuren = (spuren + 1) % 3
            let oben = min(a.midY, b.midY), unten = max(a.midY, b.midY)
            for k in belegt where k.width > 0 && k.minX < spur + 2 && k.maxX > spur - 2 && k.maxY > oben && k.minY < unten { spur = k.maxX + 8 }
            start = CGPoint(x: endeA + 5, y: a.midY)
            ziel = CGPoint(x: endeB + 5, y: b.midY)
            let radius = min(10, abs(ziel.y - start.y) / 2)
            let runter: CGFloat = ziel.y > start.y ? 1 : -1
            let pfad = CGMutablePath()
            pfad.move(to: start)
            pfad.addLine(to: CGPoint(x: spur - radius, y: start.y))
            pfad.addQuadCurve(to: CGPoint(x: spur, y: start.y + runter * radius), control: CGPoint(x: spur, y: start.y))
            pfad.addLine(to: CGPoint(x: spur, y: ziel.y - runter * radius))
            pfad.addQuadCurve(to: CGPoint(x: spur - radius, y: ziel.y), control: CGPoint(x: spur, y: ziel.y))
            pfad.addLine(to: ziel)
            c2 = CGPoint(x: spur, y: ziel.y)
            linie(pfad, c, dauer: 0.3)
            pfeilspitze(ziel, aus: c2, c, verzoegerung: 0.26)
            belegt.append(CGRect(x: spur - 1, y: oben, width: 2, height: unten - oben))
            if let text, !text.isEmpty {
                notiz(text, bei: CGRect(x: spur + 1, y: (a.midY + b.midY) / 2 - 8, width: 1, height: 16), c, lage: lage, verbindung: false)
            }
            return
        } else if lage.codeEnde(bei: a) != nil, lage.codeEnde(bei: b) != nil {
            let links = a.midX < b.midX
            toenung(a, c, 0.16)
            toenung(b, c, 0.16)
            start = CGPoint(x: a.midX, y: a.minY + 1)
            ziel = CGPoint(x: b.midX, y: b.minY + 1)
            let hub = min(14, a.height * 0.8)
            c1 = CGPoint(x: start.x + (links ? 8 : -8), y: start.y - hub)
            c2 = CGPoint(x: ziel.x + (links ? -8 : 8), y: ziel.y - hub)
            let pfad = CGMutablePath()
            pfad.move(to: start)
            pfad.addCurve(to: ziel, control1: c1, control2: c2)
            linie(pfad, c, dauer: 0.22)
            pfeilspitze(ziel, aus: c2, c, verzoegerung: 0.18)
            if let text, !text.isEmpty { notiz(text, bei: b, c, lage: lage) }
            return
        } else if uebereinander {
            let rechts = max(a.maxX, b.maxX)
            let bogen = min(rechts + 34 + abs(a.midY - b.midY) * 0.10, f.maxX - 30)
            start = CGPoint(x: a.maxX + 4, y: a.midY)
            ziel = CGPoint(x: b.maxX + 4, y: b.midY)
            c1 = CGPoint(x: bogen, y: a.midY)
            c2 = CGPoint(x: bogen, y: b.midY)
        } else {
            let links = a.midX < b.midX
            start = CGPoint(x: links ? a.maxX + 4 : a.minX - 4, y: a.midY)
            ziel = CGPoint(x: links ? b.minX - 4 : b.maxX + 4, y: b.midY)
            let abstand = hypot(ziel.x - start.x, ziel.y - start.y)
            let hub = min(50, abstand * 0.22)
            c1 = CGPoint(x: start.x + (ziel.x - start.x) * 0.3, y: start.y - hub)
            c2 = CGPoint(x: start.x + (ziel.x - start.x) * 0.7, y: ziel.y - hub)
        }
        if schablone { (c1, c2) = platzgeber().pfeilweg(von: start, nach: ziel, ausser: [a, b]) }
        let pfad = CGMutablePath()
        pfad.move(to: start)
        pfad.addCurve(to: ziel, control1: c1, control2: c2)
        linie(pfad, c, breite: 1.75, dauer: 0.3)
        pfeilspitze(ziel, aus: c2, c, verzoegerung: 0.26)
        if schablone {
            let laenge = Self.strecke(start, c1) + Self.strecke(c1, c2) + Self.strecke(c2, ziel)
            let n = max(12, Int((laenge / 8).rounded(.up)))
            for i in 0...n {
                let t = CGFloat(i) / CGFloat(n), u = 1 - t
                let p = CGPoint(x: u * u * u * start.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * ziel.x,
                                y: u * u * u * start.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * ziel.y)
                schrittLinien.append(CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4))
            }
        }
        if let text, !text.isEmpty {
            let s = schild(text, c, maxBreite: 240)
            let mitte = CGPoint(x: 0.125 * start.x + 0.375 * c1.x + 0.375 * c2.x + 0.125 * ziel.x,
                                y: 0.125 * start.y + 0.375 * c1.y + 0.375 * c2.y + 0.125 * ziel.y)
            var k = CGRect(x: mitte.x + 8, y: mitte.y - s.bounds.height / 2, width: s.bounds.width, height: s.bounds.height)
            if k.maxX > f.maxX - 4 { k.origin.x = mitte.x - k.width - 8 }
            let mitteBox = CGRect(x: mitte.x - 3, y: mitte.y - 3, width: 6, height: 6)
            let beziehung = (1...9).map { i -> CGRect in
                let t = CGFloat(i) / 10, u = 1 - t
                let p = CGPoint(x: u * u * u * start.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * ziel.x,
                                y: u * u * u * start.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * ziel.y)
                return CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)
            } + [a, b]
            let mitBeziehung = schablone
            let teile = mitBeziehung ? [mitteBox] + beziehung : [mitteBox]
            if schablone, let frei = schildPlatz(s.bounds.size, an: teile) { k = frei }
            belegt.append(k)
            schrittSchilder.append(k)
            var verbindung: CALayer?
            if mitBeziehung, let nah = Self.naechstes(teile, zu: k), Self.abstand(k, nah) > 10 { verbindung = verbinden(nah, k, c) }
            setzen(s, k)
            einblenden(s, verzoegerung: schablone && !ohneBewegung ? 0.3 : 0)
            if schablone {
                schrittSchildListe.append(Schild(schicht: s, rahmen: k, teile: teile, linie: verbindung, farbe: c, verbindung: mitBeziehung))
            }
            schrittBezuege.append(SchildBezug(rahmen: k, teile: [mitteBox] + beziehung, linie: verbindung != nil))
        }
    }

    private func pfeilspitze(_ ziel: CGPoint, aus c2: CGPoint, _ c: NSColor, verzoegerung: Double) {
        let winkel = atan2(ziel.y - c2.y, ziel.x - c2.x)
        let spitze = CGMutablePath()
        spitze.move(to: CGPoint(x: ziel.x - 7 * cos(winkel - 0.5), y: ziel.y - 7 * sin(winkel - 0.5)))
        spitze.addLine(to: ziel)
        spitze.addLine(to: CGPoint(x: ziel.x - 7 * cos(winkel + 0.5), y: ziel.y - 7 * sin(winkel + 0.5)))
        linie(spitze, c, breite: 1.5, dauer: 0.08, verzoegerung: verzoegerung)
    }

    private func weg(_ punkte: [CGPoint], _ c: NSColor, text: String?, lage: StiftLage) {
        let pfad = glatt(punkte)
        linie(pfad, c, breite: 2, dauer: 0.3, punkte: [0.1, 6])
        let punkt = CAShapeLayer()
        punkt.path = CGPath(ellipseIn: CGRect(x: -5, y: -5, width: 10, height: 10), transform: nil)
        punkt.fillColor = c.cgColor
        punkt.strokeColor = NSColor.white.cgColor
        punkt.lineWidth = 1.5
        vorbereiten().addSublayer(punkt)
        let lauf = CAKeyframeAnimation(keyPath: "position")
        lauf.path = pfad
        lauf.duration = 1.5
        lauf.repeatCount = .infinity
        lauf.calculationMode = .paced
        lauf.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        punkt.position = punkte[0]
        punkt.add(lauf, forKey: "lauf")
        if let text, !text.isEmpty, let letzter = punkte.last {
            notiz(text, bei: CGRect(x: letzter.x - 8, y: letzter.y - 8, width: 16, height: 16), c, lage: lage)
        }
    }

    private func nummer(_ text: String, an r: CGRect, _ c: NSColor, lage: StiftLage) {
        let hoehe: CGFloat = 16
        let schrift = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let mitte = NSMutableParagraphStyle()
        mitte.alignment = .center
        let inhalt = NSAttributedString(string: text, attributes: [.font: schrift, .foregroundColor: NSColor(white: 0, alpha: 0.85), .paragraphStyle: mitte])
        let breite = max(hoehe, ceil(inhalt.size().width) + 9)
        var k: CGRect
        if let ende = lage.codeEnde(bei: r) {
            toenung(r, c, 0.14, rand: false)
            k = CGRect(x: max(ende, r.maxX) + 8, y: r.midY - hoehe / 2, width: breite, height: hoehe)
            while belegt.contains(where: { $0.intersects(k) }) { k.origin.x += breite + 3 }
        } else {
            k = CGRect(x: r.minX - breite - 4, y: r.midY - hoehe / 2, width: breite, height: hoehe)
            if k.minX < lage.aufnahme.fensterRahmen.minX + 2 { k = CGRect(x: r.minX, y: r.minY - hoehe - 3, width: breite, height: hoehe) }
        }
        belegt.append(k)
        let kreis = CALayer()
        kreis.frame = k
        kreis.backgroundColor = c.cgColor
        kreis.cornerRadius = hoehe / 2
        kreis.zPosition = 10
        let t = CATextLayer()
        t.string = inhalt
        t.contentsScale = 2
        let zeile = ceil(schrift.ascender - schrift.descender)
        t.frame = CGRect(x: 0, y: (hoehe - zeile) / 2, width: breite, height: zeile)
        kreis.addSublayer(t)
        vorbereiten().addSublayer(kreis)
        einblenden(kreis)
    }

    private func blass(_ r: CGRect) {
        let form = CALayer()
        form.frame = r
        form.backgroundColor = (hell ? NSColor.white : NSColor(srgbRed: 0.09, green: 0.09, blue: 0.10, alpha: 1)).withAlphaComponent(0.62).cgColor
        vorbereiten().insertSublayer(form, at: 0)
        einblenden(form)
    }

    private func spot(_ stellen: [CGRect], fenster f: CGRect) {
        let pfad = CGMutablePath()
        pfad.addRect(f)
        for s in stellen { pfad.addRoundedRect(in: s.insetBy(dx: -6, dy: -4), cornerWidth: 7, cornerHeight: 7) }
        let form = CAShapeLayer()
        form.path = pfad
        form.fillRule = .evenOdd
        form.fillColor = NSColor.black.withAlphaComponent(0.36).cgColor
        vorbereiten().insertSublayer(form, at: 0)
        einblenden(form)
    }

    private func tausch(_ r: CGRect, durch text: String, lage: StiftLage) {
        let rot = farbe("rot"), gruen = farbe("gruen")
        toenung(r, rot, 0.14, rand: false)
        let pfad = CGMutablePath()
        pfad.move(to: CGPoint(x: r.minX - 1, y: r.midY))
        pfad.addLine(to: CGPoint(x: r.maxX + 1, y: r.midY))
        linie(pfad, rot, breite: 1.5, dauer: 0.14)
        let s = schild(text, nil, schrift: Aussehen.mono(.hinweis, .medium), textFarbe: Aussehen.palette.stift("gruen"))
        let b = s.bounds.width, h = s.bounds.height
        let oben = CGRect(x: r.minX - 8, y: r.minY - h - 2, width: b, height: h)
        let unten = CGRect(x: r.minX - 8, y: r.maxY + 2, width: b, height: h)
        func frei(_ k: CGRect) -> Bool { istFrei(k, lage.aufnahme.fensterRahmen) && !lage.deckt(k) }
        var k: CGRect
        if frei(oben) {
            k = oben
        } else if frei(unten) {
            k = unten
        } else if let ende = lage.codeEnde(bei: r) {
            k = CGRect(x: ende + 10, y: r.midY - h / 2, width: b, height: h)
        } else {
            k = oben
        }
        k.origin.x = max(k.origin.x, lage.aufnahme.fensterRahmen.minX + 4)
        belegt.append(k)
        schrittBezuege.append(SchildBezug(rahmen: k, teile: [r], linie: false))
        setzen(s, k)
        einblenden(s)
    }

    private func frei(_ punkte: [CGPoint], _ c: NSColor) {
        linie(glatt(punkte), c, breite: 1.75, dauer: 0.3)
    }

    private func glatt(_ p: [CGPoint]) -> CGPath {
        let pfad = CGMutablePath()
        guard let erster = p.first else { return pfad }
        pfad.move(to: erster)
        guard p.count > 2 else {
            if let letzter = p.last {
                let m = CGPoint(x: (erster.x + letzter.x) / 2, y: min(erster.y, letzter.y) - abs(erster.x - letzter.x) * 0.12)
                pfad.addQuadCurve(to: letzter, control: m)
            }
            return pfad
        }
        for i in 0..<(p.count - 1) {
            let p0 = p[max(i - 1, 0)], p1 = p[i], p2 = p[i + 1], p3 = p[min(i + 2, p.count - 1)]
            pfad.addCurve(to: p2, control1: CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6),
                          control2: CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6))
        }
        return pfad
    }
}
