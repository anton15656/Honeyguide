import AppKit

struct Unruhe: Sendable {
    let rahmen: CGRect
    let spalten: Int
    let zeilen: Int
    let werte: [Float]
    static let aussen: CGFloat = 0.35

    static func aus(bild: CGImage, rahmen: CGRect, zelle: CGFloat = 12, voll: Float = 22) -> Unruhe? {
        let spalten = max(1, Int((rahmen.width / zelle).rounded(.up))), zeilen = max(1, Int((rahmen.height / zelle).rounded(.up)))
        let k = 6, b = spalten * k, h = zeilen * k
        var grau = [UInt8](repeating: 0, count: b * h)
        guard let kontext = grau.withUnsafeMutableBytes({ zeiger -> CGContext? in
            CGContext(data: zeiger.baseAddress, width: b, height: h, bitsPerComponent: 8, bytesPerRow: b, space: CGColorSpaceCreateDeviceGray(),
                      bitmapInfo: CGImageAlphaInfo.none.rawValue)
        }) else { return nil }
        kontext.interpolationQuality = .medium
        kontext.draw(bild, in: CGRect(x: 0, y: 0, width: b, height: h))
        var werte = [Float](repeating: 0, count: spalten * zeilen)
        for zy in 0..<zeilen {
            for zx in 0..<spalten {
                var summe: Float = 0, n: Float = 0
                for py in (zy * k)..<min(h - 1, zy * k + k) {
                    for px in (zx * k)..<min(b - 1, zx * k + k) {
                        let hier = Float(grau[py * b + px])
                        summe += abs(hier - Float(grau[py * b + px + 1])) + abs(hier - Float(grau[(py + 1) * b + px]))
                        n += 2
                    }
                }
                werte[zy * spalten + zx] = n > 0 ? min(1, summe / n / voll) : 0
            }
        }
        return Unruhe(rahmen: rahmen, spalten: spalten, zeilen: zeilen, werte: werte)
    }

    func mittel(_ r: CGRect) -> CGFloat {
        guard r.width > 0, r.height > 0 else { return 0 }
        let innen = r.intersection(rahmen)
        let flaeche = r.width * r.height
        var summe: CGFloat = 0
        if !innen.isNull, innen.width > 0, innen.height > 0 {
            let zb = rahmen.width / CGFloat(spalten), zh = rahmen.height / CGFloat(zeilen)
            let x0 = max(0, Int((innen.minX - rahmen.minX) / zb)), x1 = min(spalten - 1, Int((innen.maxX - rahmen.minX - 0.001) / zb))
            let y0 = max(0, Int((innen.minY - rahmen.minY) / zh)), y1 = min(zeilen - 1, Int((innen.maxY - rahmen.minY - 0.001) / zh))
            var s: CGFloat = 0, n: CGFloat = 0
            if x0 <= x1, y0 <= y1 {
                for y in y0...y1 { for x in x0...x1 { s += CGFloat(werte[y * spalten + x]); n += 1 } }
            }
            summe = (n > 0 ? s / n : 0) * innen.width * innen.height
        }
        let draussen = flaeche - (innen.isNull ? 0 : innen.width * innen.height)
        return (summe + max(0, draussen) * Self.aussen) / flaeche
    }

    func wert(bei p: CGPoint) -> CGFloat {
        guard rahmen.contains(p) else { return Self.aussen }
        let x = min(spalten - 1, Int((p.x - rahmen.minX) / rahmen.width * CGFloat(spalten)))
        let y = min(zeilen - 1, Int((p.y - rahmen.minY) / rahmen.height * CGFloat(zeilen)))
        return CGFloat(werte[y * spalten + x])
    }
}

struct Inhalt: Sendable {
    var kaesten: [CGRect] = []
    private var gewichte: [CGFloat] = []
    var wichtig: [CGRect] = []
    private var freieKanten: [Double] = []
    private var raster: (rahmen: CGRect, spalten: Int, zeilen: Int)?

    init() {}

    init(aufnahme a: Aufnahme, unruhe: Unruhe?) {
        let f = a.fensterRahmen
        let grenze: CGFloat = 0.05 * max(1, f.width * f.height)
        let alle: [CGRect] = a.elemente.map(\.rahmen).filter { (r: CGRect) -> Bool in
            let flaeche: CGFloat = r.width * r.height
            return r.width > 1 && r.height > 1 && r.height <= 80 && flaeche <= grenze
        }
        let elemente: [CGRect] = unruhe.map { u in alle.compactMap { Self.sichtbar($0, in: u) } } ?? alle
        let zeilen: [Stelle] = a.rohText.isEmpty ? a.textzeilen : a.rohText
        let text: [CGRect] = zeilen.map(\.rahmen).filter { (r: CGRect) -> Bool in
            guard r.width > 1, r.height > 1 else { return false }
            let flaeche: CGFloat = r.width * r.height
            return !elemente.contains { (e: CGRect) -> Bool in
                let i = e.intersection(r)
                return !i.isNull && i.width * i.height >= 0.8 * flaeche
            }
        }
        self.init(kaesten: elemente + text, unruhe: unruhe)
    }

    static func sichtbar(_ r: CGRect, in u: Unruhe) -> CGRect? {
        let zb = u.rahmen.width / CGFloat(u.spalten), zh = u.rahmen.height / CGFloat(u.zeilen)
        let x0 = max(0, Int((r.minX - u.rahmen.minX) / zb)), x1 = min(u.spalten - 1, Int((r.maxX - u.rahmen.minX - 0.001) / zb))
        let y0 = max(0, Int((r.minY - u.rahmen.minY) / zh)), y1 = min(u.zeilen - 1, Int((r.maxY - u.rahmen.minY - 0.001) / zh))
        guard x0 <= x1, y0 <= y1 else { return nil }
        var links = Int.max, rechts = -1, oben = Int.max, unten = -1
        for y in y0...y1 {
            for x in x0...x1 where u.werte[y * u.spalten + x] >= 0.2 {
                links = min(links, x); rechts = max(rechts, x); oben = min(oben, y); unten = max(unten, y)
            }
        }
        guard rechts >= 0 else { return nil }
        let tinte = CGRect(x: u.rahmen.minX + CGFloat(links) * zb, y: u.rahmen.minY + CGFloat(oben) * zh,
                           width: CGFloat(rechts - links + 1) * zb, height: CGFloat(unten - oben + 1) * zh)
        let i = tinte.intersection(r)
        return i.isNull || i.width < 1 || i.height < 1 ? nil : i
    }

    init(kaesten: [CGRect], unruhe: Unruhe?) {
        self.kaesten = kaesten
        gewichte = kaesten.map { 1 + min(3, $0.width / 200) }
        guard let u = unruhe else { return }
        let zb = u.rahmen.width / CGFloat(u.spalten), zh = u.rahmen.height / CGFloat(u.zeilen)
        var bekannt = [Bool](repeating: false, count: u.spalten * u.zeilen)
        for k in kaesten {
            let x0 = max(0, Int((k.minX - u.rahmen.minX) / zb)), x1 = min(u.spalten - 1, Int((k.maxX - u.rahmen.minX) / zb))
            let y0 = max(0, Int((k.minY - u.rahmen.minY) / zh)), y1 = min(u.zeilen - 1, Int((k.maxY - u.rahmen.minY) / zh))
            guard x0 <= x1, y0 <= y1 else { continue }
            for y in y0...y1 { for x in x0...x1 { bekannt[y * u.spalten + x] = true } }
        }
        let b = u.spalten + 1
        var s = [Double](repeating: 0, count: b * (u.zeilen + 1))
        for y in 0..<u.zeilen {
            var zeile = 0.0
            for x in 0..<u.spalten {
                let i = y * u.spalten + x
                zeile += bekannt[i] ? 0 : Double(max(0, (u.werte[i] - 0.25) / 0.75))
                s[(y + 1) * b + x + 1] = s[y * b + x + 1] + zeile
            }
        }
        freieKanten = s
        raster = (u.rahmen, u.spalten, u.zeilen)
    }

    func verdeckt(_ r: CGRect, ausser: [CGRect] = []) -> CGFloat {
        var summe: CGFloat = 0
        for (i, k) in kaesten.enumerated() where k.intersects(r) {
            if !ausser.isEmpty, ausser.contains(where: { a in
                let j = a.intersection(k)
                return !j.isNull && j.width * j.height >= 0.5 * k.width * k.height
            }) { continue }
            let j = k.intersection(r)
            summe += gewichte[i] * (j.width * j.height) / (k.width * k.height)
        }
        for k in wichtig where k.intersects(r) {
            let j = k.intersection(r)
            summe += 4 * (j.width * j.height) / max(1, k.width * k.height)
        }
        return summe + 0.5 * kantenSumme(r)
    }

    private func kantenSumme(_ r: CGRect) -> CGFloat {
        guard let g = raster, !freieKanten.isEmpty else { return 0 }
        let zb = g.rahmen.width / CGFloat(g.spalten), zh = g.rahmen.height / CGFloat(g.zeilen)
        func f(_ x: CGFloat, _ y: CGFloat) -> Double {
            let fx = min(max((x - g.rahmen.minX) / zb, 0), CGFloat(g.spalten)), fy = min(max((y - g.rahmen.minY) / zh, 0), CGFloat(g.zeilen))
            let i = min(Int(fx), g.spalten - 1), j = min(Int(fy), g.zeilen - 1)
            let ax = Double(fx) - Double(i), ay = Double(fy) - Double(j)
            let b = g.spalten + 1
            let s00 = freieKanten[j * b + i], s10 = freieKanten[j * b + i + 1], s01 = freieKanten[(j + 1) * b + i], s11 = freieKanten[(j + 1) * b + i + 1]
            return s00 + ax * (s10 - s00) + ay * (s01 - s00) + ax * ay * (s11 - s10 - s01 + s00)
        }
        return CGFloat(max(0, f(r.maxX, r.maxY) - f(r.minX, r.maxY) - f(r.maxX, r.minY) + f(r.minX, r.minY)))
    }

    static func erwaehnt(_ text: String, in a: Aufnahme) -> [CGRect] {
        var woerter: [String] = []
        for muster in ["`([^`\\n]{2,80})`", "\\*\\*([^*\\n]{2,80})\\*\\*", "„([^“\\n]{2,80})“", "\"([^\"\\n]{2,80})\"", "\\{[a-z]+\\|([^}\\n]{2,80})\\}",
                       "(?<![\\p{L}\\d.,])(\\d+(?:[.,:]\\d+)*)(?![\\p{L}\\d])"] {
            guard let re = try? NSRegularExpression(pattern: muster) else { continue }
            let ns = text as NSString
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) where m.numberOfRanges > 1 {
                woerter.append(ns.substring(with: m.range(at: 1)))
            }
        }
        let stellen = a.elemente + a.textzeilen + (a.rohText.isEmpty ? [] : a.rohText)
        var treffer: [CGRect] = []
        for w in Set(woerter.map { $0.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)).lowercased() }) where w.count >= 2 {
            let zahl = w.allSatisfy { $0.isNumber || ",.:".contains($0) }
            let hier = stellen.filter { s in
                let n = s.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !n.isEmpty else { return false }
                if n == w { return true }
                if zahl { return n.split(whereSeparator: { $0 == " " || $0 == "\t" }).contains { $0 == Substring(w) } }
                return (w.count >= 4 && n.contains(w)) || (n.count >= 4 && n.count * 2 >= w.count && w.contains(n))
            }
            if hier.count <= 6 { treffer += hier.map(\.rahmen) }
        }
        var einmal: [CGRect] = []
        for r in treffer where !einmal.contains(r) { einmal.append(r) }
        return einmal
    }
}

struct Platzgeber: Sendable {
    var unruhe: Unruhe?
    var schirm: CGRect
    var hart: [CGRect] = []
    var belegt: [CGRect] = []
    var meide: [CGRect] = []
    var inhalt: Inhalt?

    private var inhaltOderKanten: Inhalt? { inhalt ?? unruhe.map { Inhalt(kaesten: [], unruhe: $0) } }

    func frei(_ k: CGRect) -> Bool {
        k.minX >= schirm.minX + 4 && k.maxX <= schirm.maxX - 4 && k.minY >= schirm.minY + 4 && k.maxY <= schirm.maxY - 4
            && !hart.contains { $0.insetBy(dx: -4, dy: -3).intersects(k) }
            && !belegt.contains { $0.insetBy(dx: -3, dy: -2).intersects(k) }
            && !meide.contains { $0.insetBy(dx: -6, dy: -6).intersects(k) }
    }

    private static func abstand(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let dx = max(0, max(a.minX - b.maxX, b.minX - a.maxX)), dy = max(0, max(a.minY - b.maxY, b.minY - a.maxY))
        return hypot(dx, dy)
    }

    func schild(_ groesse: CGSize, an teile: [CGRect], ausser: [CGRect]) -> CGRect? {
        let w = groesse.width, h = groesse.height
        let ih = inhaltOderKanten
        func abstandZu(_ k: CGRect) -> CGFloat { teile.map { Self.abstand(k, $0) }.min() ?? 0 }
        func wert(_ k: CGRect) -> CGFloat { 1.5 * (ih?.verdeckt(k, ausser: ausser) ?? 0) + abstandZu(k) / 40 }
        for stufe in [[6, 14, 28, 52, 90] as [CGFloat], [150]] {
            var kandidaten: [CGRect] = []
            for ziel in teile {
                for d in stufe {
                    kandidaten += [
                        CGRect(x: ziel.maxX + d, y: ziel.midY - h / 2, width: w, height: h),
                        CGRect(x: ziel.minX - d - w, y: ziel.midY - h / 2, width: w, height: h),
                        CGRect(x: ziel.minX, y: ziel.maxY + d, width: w, height: h),
                        CGRect(x: ziel.minX, y: ziel.minY - d - h, width: w, height: h),
                        CGRect(x: ziel.maxX - w, y: ziel.maxY + d, width: w, height: h),
                        CGRect(x: ziel.maxX - w, y: ziel.minY - d - h, width: w, height: h),
                        CGRect(x: ziel.midX - w / 2, y: ziel.maxY + d, width: w, height: h),
                        CGRect(x: ziel.midX - w / 2, y: ziel.minY - d - h, width: w, height: h),
                        CGRect(x: ziel.maxX + d, y: ziel.minY - h - d * 0.5, width: w, height: h),
                        CGRect(x: ziel.maxX + d, y: ziel.maxY + d * 0.5, width: w, height: h),
                    ]
                }
            }
            if let k = bester(kandidaten, wert: wert) { return k }
        }
        return nil
    }

    func zettel(_ groessen: [CGSize], nahe ziele: [CGRect], ohneZiel: CGRect?) -> CGRect? {
        let bezug = ziele.isEmpty ? (ohneZiel.map { [$0] } ?? []) : ziele
        let ih = inhaltOderKanten
        let huelle = bezug.dropFirst().reduce(bezug.first ?? CGRect(x: schirm.midX, y: schirm.midY, width: 1, height: 1)) { $0.union($1) }
        var beste: (CGRect, CGFloat)?
        for g in groessen {
            var kandidaten: [CGRect] = []
            let w = g.width, h = g.height
            for r in bezug.count > 1 ? [huelle] + bezug : [huelle] {
                for d: CGFloat in [12, 30, 70, 140] {
                    for y in [r.minY, r.midY - h / 2, r.maxY - h] {
                        kandidaten.append(CGRect(x: r.maxX + d, y: y, width: w, height: h))
                        kandidaten.append(CGRect(x: r.minX - d - w, y: y, width: w, height: h))
                    }
                    for x in [r.minX, r.midX - w / 2, r.maxX - w] {
                        kandidaten.append(CGRect(x: x, y: r.maxY + d, width: w, height: h))
                        kandidaten.append(CGRect(x: x, y: r.minY - d - h, width: w, height: h))
                    }
                }
            }
            let schritt: CGFloat = 40
            var y = schirm.minY + 8
            while y + h <= schirm.maxY - 8 {
                var x = schirm.minX + 8
                while x + w <= schirm.maxX - 8 {
                    kandidaten.append(CGRect(x: x, y: y, width: w, height: h))
                    x += schritt
                }
                y += schritt
            }
            let wert: (CGRect) -> CGFloat = { k in (ih?.verdeckt(k) ?? 0) + (bezug.map { Self.abstand(k, $0) }.min() ?? Self.abstand(k, huelle)) / 100 }
            let gefunden = bester(kandidaten, wert: wert)
            if let gefunden {
                let wert = wert(gefunden)
                if beste == nil || wert < beste!.1 - 0.02 { beste = (gefunden, wert) }
            }
        }
        return beste?.0
    }

    private func bester(_ kandidaten: [CGRect], wert: (CGRect) -> CGFloat) -> CGRect? {
        var beste: CGRect?, besterWert = CGFloat.infinity
        for k in kandidaten where frei(k) {
            let v = wert(k)
            if v < besterWert { besterWert = v; beste = k }
        }
        return beste
    }

    func pfeilweg(von start: CGPoint, nach ziel: CGPoint, ausser: [CGRect]) -> (CGPoint, CGPoint) {
        let dx = ziel.x - start.x, dy = ziel.y - start.y
        let laenge = max(1, hypot(dx, dy))
        let normal = CGPoint(x: -dy / laenge, y: dx / laenge)
        let hindernisse = hart.filter { h in !ausser.contains { $0.insetBy(dx: -2, dy: -2).intersects(h) } } + belegt
        var beste = (CGPoint.zero, CGPoint.zero), besterWert = CGFloat.infinity
        for faktor: CGFloat in [0.22, -0.22, 0.4, -0.4, 0.1, -0.1, 0.6, -0.6, 0] {
            let hub = faktor * laenge
            let c1 = CGPoint(x: start.x + dx * 0.3 + normal.x * hub, y: start.y + dy * 0.3 + normal.y * hub)
            let c2 = CGPoint(x: start.x + dx * 0.7 + normal.x * hub, y: start.y + dy * 0.7 + normal.y * hub)
            var wert: CGFloat = abs(faktor - 0.22) * 0.3
            for i in 1..<24 {
                let t = CGFloat(i) / 24, u = 1 - t
                let p = CGPoint(x: u * u * u * start.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * ziel.x,
                                y: u * u * u * start.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * ziel.y)
                if hindernisse.contains(where: { $0.insetBy(dx: -3, dy: -3).contains(p) }) { wert += 4 }
                if !schirm.insetBy(dx: 2, dy: 2).contains(p) { wert += 4 }
                wert += (unruhe?.wert(bei: p) ?? 0) / 24
            }
            if wert < besterWert { besterWert = wert; beste = (c1, c2) }
        }
        return beste
    }
}
