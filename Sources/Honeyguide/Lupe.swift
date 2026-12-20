import AppKit
import ImageIO
import UniformTypeIdentifiers

@MainActor
final class Lupe {
    static let systemprompt = "Du siehst einen oder mehrere Ausschnitte eines Bildschirmfotos in Original-Auflösung, untereinander, jeweils oben mit "
        + "einem Buchstaben beschriftet. Ist das gesuchte Bedienelement in einem davon zu sehen, antworte nur mit seinem Mittelpunkt als x,y in "
        + "Pixeln dieses ganzen Bildes (0,0 oben links), danach ein Wort: sicher oder unsicher. Ist es in keinem zu sehen, antworte nur: nein"
    private static let ausschnittBreite = 1100, ausschnittHoehe = 620, balken = 44
    private static let frist: Duration = .seconds(8)

    struct Ergebnis: @unchecked Sendable {
        var befehl: StiftBefehl
        var stufe: String
        var punktVoll: CGPoint?
        var info: [String: Any] = [:]
    }

    private let verbindung = ClaudeVerbindung(systemprompt: Lupe.systemprompt, ohneZwischenspeicher: true)

    func starten() { verbindung.starten() }
    func beenden() { verbindung.beenden() }

    static func noetig(_ b: StiftBefehl) -> Bool {
        b.sicherheit == "unsicher" && !punkte(b).isEmpty
    }

    static func punkte(_ b: StiftBefehl) -> [CGPoint] {
        b.anker.compactMap { a -> CGPoint? in
            guard a.hasPrefix("@"), !a.contains("-") else { return nil }
            let z = a.dropFirst().split(separator: ",").compactMap { Double($0) }
            return z.count == 2 ? CGPoint(x: z[0], y: z[1]) : nil
        }.prefix(3).map { $0 }
    }

    static func nurErste(_ b: StiftBefehl) -> StiftBefehl {
        var neu = b
        let p = punkte(b)
        if b.sicherheit != nil, p.count > 1, let erster = b.anker.first(where: { $0.hasPrefix("@") && !$0.contains("-") }) {
            neu.anker = b.anker.filter { !($0.hasPrefix("@") && !$0.contains("-")) || $0 == erster }
        }
        return neu
    }

    private var letzte: Task<Ergebnis, Never>?

    func pruefen(_ b: StiftBefehl, aufnahme a: Aufnahme, gesucht: String) async -> Ergebnis {
        let vorher = letzte
        let t = Task { @MainActor in
            _ = await vorher?.value
            return await self.pruefenAllein(b, aufnahme: a, gesucht: gesucht)
        }
        letzte = t
        return await t.value
    }

    private func pruefenAllein(_ b: StiftBefehl, aufnahme a: Aufnahme, gesucht: String) async -> Ergebnis {
        let start = Date()
        let kandidaten = Self.punkte(b)
        var ersatz = Ergebnis(befehl: Self.nurErste(b), stufe: "gelb_offen")
        ersatz.info = ["kandidaten": kandidaten.map { [Int($0.x), Int($0.y)] }]
        guard let voll = a.voll?.bild, a.bildGroesse.width > 0, a.bildGroesse.height > 0 else {
            ersatz.info["lupe_fehler"] = "kein Bild in Original-Auflösung"
            return ersatz
        }
        let sx = CGFloat(voll.width) / a.bildGroesse.width, sy = CGFloat(voll.height) / a.bildGroesse.height
        let imVollbild = kandidaten.map { CGPoint(x: $0.x * sx, y: $0.y * sy) }
        ersatz.punktVoll = imVollbild.first
        guard let t = Self.tafel(voll, imVollbild), let jpeg = Self.jpeg(t.bild, qualitaet: 0.92) else {
            ersatz.info["lupe_fehler"] = "Tafel ließ sich nicht bauen"
            return ersatz
        }
        let tw = t.bild.width, th = t.bild.height
        let inhalt: [[String: Any]] = [
            ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()]],
            ["type": "text", "text": "Bild: \(tw) x \(th) Pixel, \(t.lage.count) Ausschnitt\(t.lage.count == 1 ? "" : "e"). Gesucht: " + gesucht],
        ]
        let antwort = await fragen(inhalt)
        verbindung.neueRunde()
        ersatz.info["lupe_ms"] = millisekunden(seit: start)
        ersatz.info["lupe_text"] = String(antwort.text.prefix(120))
        ersatz.info["lupe_usd"] = antwort.usd
        ersatz.info["tafeln"] = t.lage.count
        if let fehler = antwort.fehler { ersatz.info["lupe_fehler"] = fehler; return ersatz }
        var haupt: CGPoint?
        if let q = Self.punktLesen(antwort.text, tw, th) {
            for l in t.lage where CGFloat(l.oben) <= q.y && q.y <= CGFloat(l.oben + t.hoehe) {
                haupt = CGPoint(x: CGFloat(l.x0) + q.x, y: CGFloat(l.y0) + q.y - CGFloat(l.oben))
            }
        }
        let text = antwort.text.lowercased()
        let sicher = text.contains("sicher") && !text.contains("unsicher")
        guard let haupt else { return ersatz }
        var ergebnis = ersatz
        ergebnis.punktVoll = haupt
        ergebnis.stufe = sicher ? "gelb_aufgeloest" : "gelb_offen"
        var neu = b
        let anker = String(format: "@%.1f,%.1f", haupt.x / sx, haupt.y / sy)
        var ersetzt = false
        neu.anker = b.anker.compactMap { a in
            guard a.hasPrefix("@"), !a.contains("-") else { return a }
            if ersetzt { return nil }
            ersetzt = true
            return anker
        }
        ergebnis.befehl = neu
        ergebnis.info["lupe_punkt"] = [Int(haupt.x / sx), Int(haupt.y / sy)]
        return ergebnis
    }

    private struct Antwort { var text = ""; var usd = 0.0; var fehler: String? }

    @MainActor private final class Sammler {
        var a = Antwort()
        var fortsetzung: CheckedContinuation<Antwort, Never>?
        func ende(_ fehler: String? = nil) {
            guard let f = fortsetzung else { return }
            fortsetzung = nil
            a.fehler = fehler
            f.resume(returning: a)
        }
    }

    private func fragen(_ inhalt: [[String: Any]]) async -> Antwort {
        let s = Sammler()
        return await withCheckedContinuation { (fortsetzung: CheckedContinuation<Antwort, Never>) in
            s.fortsetzung = fortsetzung
            verbindung.fragen(inhalt) { ereignis in
                switch ereignis {
                case .text(let stueck): s.a.text += stueck
                case .fertig(let e):
                    if s.a.text.isEmpty { s.a.text = e.text }
                    s.a.usd = e.kostenUSD ?? 0
                    s.ende()
                case .fehler(let meldung): s.ende(meldung)
                default: break
                }
            }
            Task { @MainActor [frist = Self.frist] in
                try? await Task.sleep(for: frist)
                s.ende("Lupe nicht rechtzeitig fertig")
            }
        }
    }

    static func punktLesen(_ text: String, _ w: Int, _ h: Int) -> CGPoint? {
        guard let muster = try? NSRegularExpression(pattern: #"(\d{1,5}(?:\.\d+)?)\s*[,;]\s*(\d{1,5}(?:\.\d+)?)"#) else { return nil }
        let ns = text as NSString
        guard let m = muster.matches(in: text, range: NSRange(location: 0, length: ns.length)).last,
              let x = Double(ns.substring(with: m.range(at: 1))), let y = Double(ns.substring(with: m.range(at: 2))) else { return nil }
        return (0...Double(w)).contains(x) && (0...Double(h)).contains(y) ? CGPoint(x: x, y: y) : nil
    }

    struct Tafel { let bild: CGImage; let lage: [(x0: Int, y0: Int, oben: Int)]; let hoehe: Int }

    static func tafel(_ bild: CGImage, _ punkte: [CGPoint]) -> Tafel? {
        let W = bild.width, H = bild.height
        let cw = min(W, ausschnittBreite), ch = min(H, ausschnittHoehe)
        var teile: [(Int, Int)] = []
        for p in punkte {
            let x0 = min(max(0, Int((p.x - CGFloat(cw) / 2).rounded())), W - cw)
            let y0 = min(max(0, Int((p.y - CGFloat(ch) / 2).rounded())), H - ch)
            if teile.contains(where: { abs(x0 - $0.0) < cw / 2 && abs(y0 - $0.1) < ch / 2 }) { continue }
            teile.append((x0, y0))
        }
        guard !teile.isEmpty else { return nil }
        let gesamt = teile.count * (ch + balken)
        guard let farbraum = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: cw, height: gesamt, bitsPerComponent: 8, bytesPerRow: 0, space: farbraum,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.setFillColor(CGColor(gray: 1, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: cw, height: gesamt))
        let schrift = CTFontCreateWithName("Helvetica" as CFString, 32, nil)
        var lage: [(x0: Int, y0: Int, oben: Int)] = []
        for (i, (x0, y0)) in teile.enumerated() {
            let oben = i * (ch + balken)
            c.setFillColor(CGColor(srgbRed: 30 / 255, green: 30 / 255, blue: 30 / 255, alpha: 1))
            c.fill(CGRect(x: 0, y: gesamt - oben - balken, width: cw, height: balken))
            let zeile = CTLineCreateWithAttributedString(NSAttributedString(string: ["A", "B", "C"][i],
                                                                            attributes: [.font: schrift, .foregroundColor: NSColor.white]))
            c.textPosition = CGPoint(x: 12, y: CGFloat(gesamt - oben - 34))
            CTLineDraw(zeile, c)
            guard let stueck = bild.cropping(to: CGRect(x: x0, y: y0, width: cw, height: ch)) else { return nil }
            c.draw(stueck, in: CGRect(x: 0, y: gesamt - oben - balken - ch, width: cw, height: ch))
            lage.append((x0, y0, oben + balken))
        }
        guard let fertig = c.makeImage() else { return nil }
        return Tafel(bild: fertig, lage: lage, hoehe: ch)
    }

    static func jpeg(_ bild: CGImage, qualitaet: Double) -> Data? {
        let daten = NSMutableData()
        guard let ziel = CGImageDestinationCreateWithData(daten, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(ziel, bild, [kCGImageDestinationLossyCompressionQuality: qualitaet] as CFDictionary)
        return CGImageDestinationFinalize(ziel) ? daten as Data : nil
    }
}
