import CoreGraphics
import Foundation
import Vision

struct Bildpaar: @unchecked Sendable {
    let vorher: CGImage?
    let jetzt: CGImage
}

enum Bildzeuge {
    static let hoechstensStellen = 2
    static let kleinsteSchrift = 8.0

    static let tippzeileHoechstens: CGFloat = 0.2
    static let tippzeileAb = 1

    static func tippzeilen(_ stellen: [Bildvergleich.Stelle]) -> [ClosedRange<CGFloat>] {
        stellen.filter { $0.kasten.height <= tippzeileHoechstens }.map { $0.kasten.minY...$0.kasten.maxY }
    }

    static func zeugnis(_ bilder: Bildpaar, stellen: [Bildvergleich.Stelle], erwartet: String, tippzeilen: [ClosedRange<CGFloat>]) -> Tippwaechter.Zeugnis {
        var bestes = Tippwaechter.Zeugnis.nichts
        for k in streifen(stellen, tippzeilen: tippzeilen, breite: bilder.jetzt.width, hoehe: bilder.jetzt.height) {
            let davor = bilder.vorher.flatMap { $0.width == bilder.jetzt.width && $0.height == bilder.jetzt.height ? zeilen($0, k) : nil } ?? []
            switch vergleich(vorher: davor, jetzt: zeilen(bilder.jetzt, k), erwartet: erwartet) {
            case .fertig: return .fertig
            case .unfertig: bestes = .unfertig
            case .nichts: break
            }
        }
        return bestes
    }

    static func streifen(_ stellen: [Bildvergleich.Stelle], tippzeilen: [ClosedRange<CGFloat>], breite: Int, hoehe: Int) -> [CGRect] {
        var ergebnis: [CGRect] = []
        for s in stellen {
            let k = ausschnitt(s, breite: breite, hoehe: hoehe)
            for z in tippzeilen {
                let band = CGRect(x: 0, y: z.lowerBound * CGFloat(hoehe), width: CGFloat(breite), height: (z.upperBound - z.lowerBound) * CGFloat(hoehe))
                var r = k.intersection(band).integral
                guard !r.isNull, r.width >= 8, r.height >= 8 else { continue }
                while let i = ergebnis.firstIndex(where: { $0.intersects(r) }) { r = r.union(ergebnis.remove(at: i)) }
                ergebnis.append(r)
            }
            if ergebnis.count >= hoechstensStellen { break }
        }
        return Array(ergebnis.prefix(hoechstensStellen))
    }

    static func ausschnitt(_ stelle: Bildvergleich.Stelle, breite: Int, hoehe: Int) -> CGRect {
        let k = CGRect(x: stelle.kasten.minX * CGFloat(breite), y: stelle.kasten.minY * CGFloat(hoehe),
                       width: stelle.kasten.width * CGFloat(breite), height: stelle.kasten.height * CGFloat(hoehe))
        let rand = max(12, k.height / 2)
        return k.insetBy(dx: -rand, dy: -rand).intersection(CGRect(x: 0, y: 0, width: breite, height: hoehe)).integral
    }

    static func zeilen(_ bild: CGImage, _ kasten: CGRect) -> [String] {
        guard !kasten.isEmpty, let stueck = bild.cropping(to: kasten) else { return [] }
        let anfrage = VNRecognizeTextRequest()
        anfrage.recognitionLevel = .accurate
        anfrage.usesLanguageCorrection = false
        anfrage.recognitionLanguages = ["de-DE", "en-US"]
        anfrage.minimumTextHeight = Float(min(1.0 / 32, kleinsteSchrift / Double(max(1, stueck.height))))
        try? VNImageRequestHandler(cgImage: stueck, options: [:]).perform([anfrage])
        return (anfrage.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    }

    static func vergleich(vorher: [String], jetzt: [String], erwartet: String) -> Tippwaechter.Zeugnis {
        let s = Tippvergleich.genau(erwartet)
        guard !s.isEmpty else { return .nichts }
        let v = Tippvergleich.genau(vorher.joined(separator: " ")), j = Tippvergleich.genau(jetzt.joined(separator: " "))
        let neu = { (teil: String, v: String, j: String) in zahl(teil, in: j) > zahl(teil, in: v) }
        if neu(s, v, j) { return .fertig }
        if zahl(s, in: j) > 0 { return .nichts }
        let anfangNeu = { (soll: String, v: String, j: String) -> Bool in
            let zeichen = Array(soll)
            return zeichen.count > 3 && stride(from: zeichen.count - 1, through: 3, by: -1).contains { neu(String(zeichen[..<$0]), v, j) }
        }
        if anfangNeu(s, v, j) { return .unfertig }
        let kv = Tippvergleich.kern(vorher.joined()), kj = Tippvergleich.kern(jetzt.joined()), ks = Tippvergleich.kern(erwartet)
        if zahl(ks, in: kj) == 0, anfangNeu(ks, kv, kj) { return .unfertig }
        return .nichts
    }

    static func aufwaermen() {
        Task.detached(priority: .utility) {
            guard let c = CGContext(data: nil, width: 240, height: 48, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                    bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            c.setFillColor(gray: 1, alpha: 1)
            c.fill(CGRect(x: 0, y: 0, width: 240, height: 48))
            c.setFillColor(gray: 0, alpha: 1)
            for i in 0..<6 { c.fill(CGRect(x: 12 + 36 * i, y: 12, width: 24, height: 24)) }
            if let bild = c.makeImage() { _ = zeilen(bild, CGRect(x: 0, y: 0, width: 240, height: 48)) }
        }
    }

    static func zahl(_ teil: String, in text: String) -> Int {
        guard !teil.isEmpty else { return 0 }
        var n = 0
        var rest = text[...]
        while let r = rest.range(of: teil) {
            n += 1
            rest = rest[r.upperBound...]
        }
        return n
    }
}
