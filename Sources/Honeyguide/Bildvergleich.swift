import CoreGraphics
import Foundation

struct Raster: Sendable {
    static let zellenBreit = 320

    let breite: Int
    let hoehe: Int
    let werte: [UInt8]

    var zellen: Int { breite * hoehe }

    init(breite: Int, hoehe: Int, werte: [UInt8]) {
        precondition(werte.count == breite * hoehe, "Raster: Zahl der Werte passt nicht zur Größe")
        self.breite = breite
        self.hoehe = hoehe
        self.werte = werte
    }

    init?(_ bild: CGImage) {
        guard let pixel = Pixelbild(bild) else { return nil }
        self.init(pixel)
    }

    init(_ pixel: Pixelbild) {
        let b = Self.zellenBreit
        let h = max(1, Int((Double(b) * Double(pixel.hoehe) / Double(pixel.breite)).rounded(.toNearestOrEven)))
        let klein = pixel.verkleinert(breite: b, hoehe: h, filter: .bikubisch)
        var hell = [UInt8](repeating: 0, count: b * h)
        for i in 0..<(b * h) {
            let r = Int(klein.rgb[i * 3]), g = Int(klein.rgb[i * 3 + 1]), bl = Int(klein.rgb[i * 3 + 2])
            hell[i] = UInt8((r * 19595 + g * 38470 + bl * 7471 + 0x8000) >> 16)
        }
        self.init(breite: b, hoehe: h, werte: hell)
    }
}

struct Pixelbild: Sendable {
    let breite: Int
    let hoehe: Int
    let rgb: [UInt8]

    enum Filter: Sendable {
        case bikubisch
        case lanczos

        var reichweite: Double { self == .bikubisch ? 2 : 3 }

        func gewicht(_ wert: Double) -> Double {
            let x = abs(wert)
            switch self {
            case .bikubisch:
                let a = -0.5
                if x < 1 { return ((a + 2) * x - (a + 3)) * x * x + 1 }
                if x < 2 { return (((x - 5) * x + 8) * x - 4) * a }
                return 0
            case .lanczos:
                guard wert >= -3, wert < 3 else { return 0 }
                func sinc(_ t: Double) -> Double { t == 0 ? 1 : sin(t * .pi) / (t * .pi) }
                return sinc(wert) * sinc(wert / 3)
            }
        }
    }

    init(breite: Int, hoehe: Int, rgb: [UInt8]) {
        precondition(rgb.count == breite * hoehe * 3, "Pixelbild: Zahl der Bytes passt nicht zur Größe")
        self.breite = breite
        self.hoehe = hoehe
        self.rgb = rgb
    }

    init?(_ bild: CGImage) {
        let b = bild.width, h = bild.height
        guard b > 0, h > 0 else { return nil }
        var farben = [UInt8](repeating: 0, count: b * h * 4)
        func zeichnen(_ raum: CGColorSpace) -> Bool {
            farben.withUnsafeMutableBytes { roh in
                guard let c = CGContext(data: roh.baseAddress, width: b, height: h, bitsPerComponent: 8, bytesPerRow: b * 4, space: raum,
                                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
                c.interpolationQuality = .none
                c.draw(bild, in: CGRect(x: 0, y: 0, width: b, height: h))
                return true
            }
        }
        let eigener = bild.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
        guard (eigener.map(zeichnen) ?? false) || zeichnen(CGColorSpaceCreateDeviceRGB()) else { return nil }
        var rgb = [UInt8](repeating: 0, count: b * h * 3)
        for i in 0..<(b * h) {
            rgb[i * 3] = farben[i * 4]
            rgb[i * 3 + 1] = farben[i * 4 + 1]
            rgb[i * 3 + 2] = farben[i * 4 + 2]
        }
        self.init(breite: b, hoehe: h, rgb: rgb)
    }

    func aufKante(_ kante: Int) -> Pixelbild {
        let s = min(1.0, Double(kante) / Double(max(breite, hoehe)))
        guard s < 1 else { return self }
        return verkleinert(breite: Int((Double(breite) * s).rounded(.toNearestOrEven)), hoehe: Int((Double(hoehe) * s).rounded(.toNearestOrEven)), filter: .lanczos)
    }

    func verkleinert(breite neuB: Int, hoehe neuH: Int, filter: Filter) -> Pixelbild {
        var bild = self
        if neuB != breite { bild = bild.durchlauf(neu: neuB, waagerecht: true, filter: filter) }
        if neuH != hoehe { bild = bild.durchlauf(neu: neuH, waagerecht: false, filter: filter) }
        return bild
    }

    private static let genau = 22

    private func durchlauf(neu: Int, waagerecht: Bool, filter: Filter) -> Pixelbild {
        let alt = waagerecht ? breite : hoehe
        let massstab = Double(alt) / Double(neu)
        let filterMassstab = max(1, massstab)
        let reichweite = filter.reichweite * filterMassstab
        let kehrwert = 1.0 / filterMassstab
        let anzahl = Int(reichweite.rounded(.up)) * 2 + 1
        var gewichte = [Int](repeating: 0, count: neu * anzahl)
        var anfang = [Int](repeating: 0, count: neu), laenge = [Int](repeating: 0, count: neu)
        var roh = [Double](repeating: 0, count: anzahl)
        for i in 0..<neu {
            let mitte = (Double(i) + 0.5) * massstab
            let von = max(0, Int(mitte - reichweite + 0.5))
            let n = min(alt, Int(mitte + reichweite + 0.5)) - von
            var summe = 0.0
            for x in 0..<n {
                roh[x] = filter.gewicht((Double(x + von) - mitte + 0.5) * kehrwert)
                summe += roh[x]
            }
            for x in 0..<n {
                let g = (summe != 0 ? roh[x] / summe : roh[x]) * Double(1 << Self.genau)
                gewichte[i * anzahl + x] = Int(g < 0 ? g - 0.5 : g + 0.5)
            }
            anfang[i] = von
            laenge[i] = n
        }
        let b = waagerecht ? neu : breite, h = waagerecht ? hoehe : neu
        var aus = [UInt8](repeating: 0, count: b * h * 3)
        let halb = 1 << (Self.genau - 1)
        let quellBreite = breite
        rgb.withUnsafeBufferPointer { quelle in
            gewichte.withUnsafeBufferPointer { g in
                aus.withUnsafeMutableBufferPointer { ziel in
                    for y in 0..<h {
                        for x in 0..<b {
                            let i = waagerecht ? x : y
                            let von = anfang[i], n = laenge[i], g0 = i * anzahl
                            var rot = halb, gruen = halb, blau = halb
                            for k in 0..<n {
                                let q = (waagerecht ? y * quellBreite + von + k : (von + k) * quellBreite + x) * 3
                                let w = g[g0 + k]
                                rot += Int(quelle[q]) * w
                                gruen += Int(quelle[q + 1]) * w
                                blau += Int(quelle[q + 2]) * w
                            }
                            let z = (y * b + x) * 3
                            ziel[z] = UInt8(min(255, max(0, rot >> Self.genau)))
                            ziel[z + 1] = UInt8(min(255, max(0, gruen >> Self.genau)))
                            ziel[z + 2] = UInt8(min(255, max(0, blau >> Self.genau)))
                        }
                    }
                }
            }
        }
        return Pixelbild(breite: b, hoehe: h, rgb: aus)
    }
}

enum Bildvergleich {
    static let hell = 24
    static let unveraendertUnter = 0.001
    static let sichtbarAb = 0.003
    static let zuVielMaske = 0.6

    enum Stand: String, Sendable {
        case veraendert, kaum, unveraendert
        case unklar
    }

    struct Ergebnis: Sendable {
        var anteil: Double
        var stand: Stand
        var kasten: CGRect?
        var maskiert: Double
    }

    static func stand(_ anteil: Double) -> Stand {
        anteil < unveraendertUnter ? .unveraendert : anteil < sichtbarAb ? .kaum : .veraendert
    }

    static let stelleRand = 3
    static let stelleAb = 4
    static let stellenHoechstens = 5

    struct Stelle: Sendable {
        var zellen: Int
        var kasten: CGRect
    }

    static func stellen(_ a: Raster, _ b: Raster, maske: [Bool]? = nil, ab: Int = stelleAb) -> [Stelle] {
        guard a.breite == b.breite, a.hoehe == b.hoehe else { return [Stelle(zellen: b.zellen, kasten: CGRect(x: 0, y: 0, width: 1, height: 1))] }
        let w = a.breite, h = a.hoehe, n = a.zellen
        let maske = maske.flatMap { $0.count == n ? $0 : nil }
        var anders = [Bool](repeating: false, count: n)
        var irgendwo = false
        for i in 0..<n where abs(Int(a.werte[i]) - Int(b.werte[i])) > hell && !(maske?[i] ?? false) {
            anders[i] = true
            irgendwo = true
        }
        guard irgendwo else { return [] }
        var weit = anders
        for _ in 0..<stelleRand {
            var neu = weit
            for y in 0..<h {
                let zeile = y * w
                for x in 0..<w where !weit[zeile + x] {
                    let i = zeile + x
                    if (x > 0 && weit[i - 1]) || (x < w - 1 && weit[i + 1]) || (y > 0 && weit[i - w]) || (y < h - 1 && weit[i + w]) { neu[i] = true }
                }
            }
            weit = neu
        }
        var gesehen = [Bool](repeating: false, count: n)
        var stapel: [Int] = []
        var aus: [Stelle] = []
        for start in 0..<n where weit[start] && !gesehen[start] {
            gesehen[start] = true
            stapel.append(start)
            var zahl = 0, links = w, rechts = -1, oben = h, unten = -1
            while let i = stapel.popLast() {
                let x = i % w, y = i / w
                if anders[i] { zahl += 1 }
                links = min(links, x); rechts = max(rechts, x); oben = min(oben, y); unten = max(unten, y)
                if x > 0, weit[i - 1], !gesehen[i - 1] { gesehen[i - 1] = true; stapel.append(i - 1) }
                if x < w - 1, weit[i + 1], !gesehen[i + 1] { gesehen[i + 1] = true; stapel.append(i + 1) }
                if y > 0, weit[i - w], !gesehen[i - w] { gesehen[i - w] = true; stapel.append(i - w) }
                if y < h - 1, weit[i + w], !gesehen[i + w] { gesehen[i + w] = true; stapel.append(i + w) }
            }
            guard zahl >= ab else { continue }
            aus.append(Stelle(zellen: zahl, kasten: CGRect(x: Double(links) / Double(w), y: Double(oben) / Double(h),
                                                           width: Double(rechts - links + 1) / Double(w), height: Double(unten - oben + 1) / Double(h))))
        }
        return Array(aus.sorted { $0.zellen > $1.zellen }.prefix(stellenHoechstens))
    }

    static func vergleichen(_ a: Raster, _ b: Raster, maske: [Bool]? = nil) -> Ergebnis {
        guard a.breite == b.breite, a.hoehe == b.hoehe else {
            return Ergebnis(anteil: 1, stand: .veraendert, kasten: CGRect(x: 0, y: 0, width: 1, height: 1), maskiert: 0)
        }
        let maske = maske.flatMap { $0.count == a.zellen ? $0 : nil }
        var anders = 0, ausgeblendet = 0
        var links = a.breite, rechts = -1, oben = a.hoehe, unten = -1
        for y in 0..<a.hoehe {
            let zeile = y * a.breite
            for x in 0..<a.breite {
                let i = zeile + x
                if let maske, maske[i] { ausgeblendet += 1; continue }
                if abs(Int(a.werte[i]) - Int(b.werte[i])) > hell {
                    anders += 1
                    links = min(links, x); rechts = max(rechts, x); oben = min(oben, y); unten = max(unten, y)
                }
            }
        }
        let anteil = Double(anders) / Double(a.zellen)
        let maskiert = Double(ausgeblendet) / Double(a.zellen)
        let kasten = anders == 0 ? nil : CGRect(x: Double(links) / Double(a.breite), y: Double(oben) / Double(a.hoehe),
                                                width: Double(rechts - links + 1) / Double(a.breite), height: Double(unten - oben + 1) / Double(a.hoehe))
        return Ergebnis(anteil: anteil, stand: maskiert > zuVielMaske ? .unklar : stand(anteil), kasten: kasten, maskiert: maskiert)
    }
}

struct Ruhe: Sendable {
    static let hellFuerMaske = 12

    private(set) var vorher: Raster
    private(set) var bilder = 1
    private var zaehler: [UInt8]
    private var zuletzt: [Int] = []
    private let leisteZeilen: Int

    init(_ erstes: Raster, leisteZeilen: Int = 0) {
        vorher = erstes
        zaehler = [UInt8](repeating: 0, count: erstes.zellen)
        self.leisteZeilen = max(0, min(leisteZeilen, erstes.hoehe))
    }

    var maske: [Bool] {
        let b = vorher.breite, h = vorher.hoehe
        var m = [Bool](repeating: false, count: b * h)
        for i in 0..<(leisteZeilen * b) { m[i] = true }
        for y in 0..<h {
            for x in 0..<b where zaehler[y * b + x] >= 2 {
                for ny in max(0, y - 1)...min(h - 1, y + 1) {
                    for nx in max(0, x - 1)...min(b - 1, x + 1) { m[ny * b + nx] = true }
                }
            }
        }
        return m
    }

    mutating func ruhebild(_ r: Raster) -> (anteil: Double, stehtNeu: Bool) {
        guard r.breite == vorher.breite, r.hoehe == vorher.hoehe else {
            vorher = r
            zaehler = [UInt8](repeating: 0, count: r.zellen)
            zuletzt = []
            bilder = 1
            return (1, false)
        }
        let maskeDavor = maske
        var jetzt: [Int] = []
        for i in 0..<r.zellen {
            let d = abs(Int(r.werte[i]) - Int(vorher.werte[i]))
            if d > Bildvergleich.hell, !maskeDavor[i] { jetzt.append(i) }
            if d > Self.hellFuerMaske, zaehler[i] < 255 { zaehler[i] += 1 }
        }
        let anteil = Double(jetzt.count) / Double(r.zellen)
        let nochOffen = zuletzt.filter { zaehler[$0] < 2 }.count
        let stehtNeu = Double(nochOffen) / Double(r.zellen) >= Bildvergleich.sichtbarAb && anteil < Bildvergleich.unveraendertUnter
        zuletzt = jetzt
        vorher = r
        bilder += 1
        return (anteil, stehtNeu)
    }

    mutating func neuerStand(_ r: Raster) {
        guard r.breite == vorher.breite, r.hoehe == vorher.hoehe else { _ = ruhebild(r); return }
        vorher = r
        zuletzt = []
    }

    func vergleich(mit danach: Raster) -> Bildvergleich.Ergebnis {
        Bildvergleich.vergleichen(vorher, danach, maske: maske)
    }

    func stellen(mit danach: Raster, ab: Int = Bildvergleich.stelleAb) -> [Bildvergleich.Stelle] {
        Bildvergleich.stellen(vorher, danach, maske: maske, ab: ab)
    }
}
