import AppKit

@MainActor
final class Begleitmarke {
    static var farbe: NSColor { StiftFarbe.ns(nil) }
    static let ringRadius: CGFloat = 17
    private static var p: Aussehen.Palette { Aussehen.palette }
    private static let textBreite: CGFloat = 300
    private static let breiten: [CGFloat] = [300, 380, 460]
    private static let hoeheGrenze: CGFloat = 130
    private static var kopfSchrift: NSFont { Aussehen.schrift(.ueberschrift, .semibold) }
    private static var knopfSchrift: NSFont { Aussehen.schrift(.hinweis, .medium) }
    static var frageHinweis: String { L("Ask: %@", Einstellungen.kuerzel(.rufen).inWorten) }
    static var kopierenWort: String { L("Copy") }
    static var kopiertWort: String { L("Copied ✓") }
    static let kopiertDauer = 2.0

    private var fenster: NSWindow?
    private var wurzel: CALayer?
    private var schirm = CGRect.zero
    private let aufBild: CGSize?
    private var zeichen: [CALayer] = []
    private var karte: CALayer?
    private var kopf = ""
    private var ziel: CGRect?
    private var kleinesFenster: CGRect?
    private var meide: [CGRect] = []
    private var ringMitte: CGPoint?
    private enum EnterZeile: Equatable { case keine, normal, hinweis(vorsichtig: Bool) }
    private var enterZeile = EnterZeile.keine
    private var kappe: CALayer?
    private var satz = "", woran = ""
    private var pausenZeile: String?

    private var tippen = false
    private var tippText: String?
    private var knopf: CALayer?
    private var knopfSchriftEbene: CATextLayer?
    private var kopiert = false
    private var kopierNummer = 0
    private var knopfSchwebt = false
    private var knopfGedrueckt = false
    private var knopfFenster: Kopierknopf?
    var ablage: NSPasteboard = .general
    var beimKopieren: (() -> Void)?

    init(aufBild: CGSize? = nil) { self.aufBild = aufBild }

    func angehalten(_ zeile: String?) {
        guard wurzel != nil else { return }
        for z in zeichen { z.isHidden = zeile != nil }
        if !kopf.isEmpty {
            pausenZeile = zeile
            karteSetzen(satz: satz, woran: woran)
        } else if let zeile {
            status(zeile, schirm: schirm, lebendig: zeile == Markenfuehrung.siehtHin)
        }
    }

    func zeige(_ schritt: Schritt, ort: CGPoint?, nach: CGPoint?, lage: Lage) {
        leeren()
        _ = vorbereiten(lage.schirm)
        kopf = Self.kopfzeile(schritt)
        enterZeile = schritt.art == .tippe && schritt.enter ? .normal : .keine
        tippen = schritt.art == .tippe
        tippText = tippen ? schritt.text.flatMap { $0.isEmpty ? nil : $0 } : nil
        if let ort {
            let r = Self.ringRadius
            ziel = CGRect(x: ort.x - r, y: ort.y - r, width: 2 * r, height: 2 * r)
            ringMitte = ort
            if let f = lage.fenster.first(where: { $0.rahmen.contains(ort) }),
               f.istMenue || f.rahmen.width * f.rahmen.height < 0.2 * lage.schirm.width * lage.schirm.height {
                kleinesFenster = f.rahmen
            }
            switch schritt.art {
            case .zieh:
                ring(bei: ort)
                if let nach { pfeil(von: ort, nach: nach, abstandVomStart: r + 3) }
            case .scroll:
                ring(bei: ort)
                if let d = Self.richtung(schritt.richtung) {
                    pfeil(von: ort, nach: CGPoint(x: ort.x + d.x * (r + 34), y: ort.y + d.y * (r + 34)), abstandVomStart: r + 5, punktAmEnde: false)
                }
            default:
                ring(bei: ort)
            }
            puls()
        }
        karteSetzen(satz: "", woran: "")
    }

    func text(satz: String, woran: String) {
        guard wurzel != nil, !kopf.isEmpty else { return }
        karteSetzen(satz: satz, woran: woran)
    }

    func status(_ zeile: String, schirm: CGRect, lebendig: Bool = false) {
        leeren()
        let w = vorbereiten(schirm)
        let inhalt = NSAttributedString(string: zeile, attributes: [
            .font: Aussehen.schrift(.text, .medium), .foregroundColor: Self.p.text,
        ])
        let k = kasten(inhalt)
        let g = k.bounds.size
        k.frame = CGRect(origin: platz(g), size: g)
        w.addSublayer(k)
        karte = k
        einblenden(k)
        if lebendig, aufBild == nil {
            let atmen = CABasicAnimation(keyPath: "opacity")
            atmen.fromValue = 1
            atmen.toValue = 0.5
            atmen.duration = 0.8
            atmen.autoreverses = true
            atmen.repeatCount = .infinity
            atmen.beginTime = CACurrentMediaTime() + 0.15
            k.add(atmen, forKey: "atmen")
        }
    }

    func nochmal() { puls() }

    func enterHinweis(vorsichtig: Bool) {
        guard wurzel != nil, enterZeile != .keine else { return }
        enterZeile = .hinweis(vorsichtig: vorsichtig)
        karteSetzen(satz: satz, woran: woran)
        guard aufBild == nil, let k = kappe else { return }
        let gross = CABasicAnimation(keyPath: "transform.scale")
        gross.fromValue = 1
        gross.toValue = 1.18
        gross.duration = 0.16
        gross.autoreverses = true
        gross.repeatCount = 2
        gross.timingFunction = CAMediaTimingFunction(name: .easeOut)
        k.add(gross, forKey: "aufleuchten")
    }

    func leeren() {
        for z in zeichen { z.removeFromSuperlayer() }
        zeichen = []
        karte?.removeFromSuperlayer()
        karte = nil
        kopf = ""
        enterZeile = .keine
        kappe = nil
        satz = ""
        woran = ""
        pausenZeile = nil
        ziel = nil
        kleinesFenster = nil
        meide = []
        ringMitte = nil
        tippen = false
        tippText = nil
        knopf = nil
        knopfSchriftEbene = nil
        kopiert = false
        kopierNummer += 1
        knopfSchwebt = false
        knopfGedrueckt = false
        knopfFenster?.orderOut(nil)
    }

    func wegraeumen() {
        leeren()
        knopfFenster?.close()
        knopfFenster = nil
        fenster?.orderOut(nil)
        fenster = nil
        wurzel?.removeFromSuperlayer()
        wurzel = nil
        schirm = .zero
    }

    private static let inMarkenfarbe = "markenfarbe"

    func auffrischen() {
        guard wurzel != nil else { return }
        let c = Self.farbe.cgColor
        for z in zeichen where z.name == Self.inMarkenfarbe {
            guard let form = z as? CAShapeLayer else { continue }
            form.strokeColor = c
            if form.fillColor != nil { form.fillColor = c }
        }
        if !kopf.isEmpty, karte != nil { karteSetzen(satz: satz, woran: woran) }
    }

    var kartenRahmen: CGRect? { wurzel == nil ? nil : karte?.frame }

    var knopfRahmen: CGRect? {
        guard let k = knopf, let karte, k.superlayer === karte else { return nil }
        return CGRect(x: karte.frame.minX + k.frame.minX, y: karte.frame.minY + k.frame.minY, width: k.frame.width, height: k.frame.height)
    }

    var kopierText: String? { knopfRahmen != nil ? tippText : nil }

    func kopieren() {
        guard let text = kopierText else { return }
        ablage.clearContents()
        ablage.setString(text, forType: .string)
        kopiert = true
        kopierNummer += 1
        let nummer = kopierNummer
        knopfZeichnen()
        beimKopieren?()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.kopiertDauer))
            guard let self, self.kopierNummer == nummer else { return }
            self.kopiert = false
            self.knopfZeichnen()
        }
    }

    private func knopfBauen() -> CALayer {
        let breit = [Self.kopierenWort, Self.kopiertWort].map { ceil(($0 as NSString).size(withAttributes: [.font: Self.knopfSchrift]).width) }.max() ?? 52
        let k = CALayer()
        k.bounds = CGRect(x: 0, y: 0, width: breit + 18, height: 20)
        k.cornerRadius = 6
        k.borderWidth = 0.5
        let t = CATextLayer()
        t.contentsScale = 2
        t.alignmentMode = .center
        let zeile = ceil(Self.knopfSchrift.ascender - Self.knopfSchrift.descender + Self.knopfSchrift.leading)
        t.frame = CGRect(x: 0, y: ((k.bounds.height - zeile) / 2).rounded(), width: k.bounds.width, height: zeile + 1)
        k.addSublayer(t)
        knopf = k
        knopfSchriftEbene = t
        knopfZeichnen()
        return k
    }

    private func knopfZeichnen() {
        guard let k = knopf, let t = knopfSchriftEbene else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let p = Self.p
        k.backgroundColor = (knopfGedrueckt ? p.text.withAlphaComponent(0.24) : knopfSchwebt ? p.flaecheStark : p.flaeche).cgColor
        k.borderColor = p.rand.cgColor
        k.borderWidth = p.randBreite
        let mitte = NSMutableParagraphStyle()
        mitte.alignment = .center
        t.string = NSAttributedString(string: kopiert ? Self.kopiertWort : Self.kopierenWort, attributes: [
            .font: Self.knopfSchrift, .foregroundColor: kopiert ? p.stift(nil) : p.text, .paragraphStyle: mitte,
        ])
        CATransaction.commit()
    }

    private func knopfAnpassen() {
        guard aufBild == nil else { return }
        guard let r = knopfRahmen else {
            knopfFenster?.orderOut(nil)
            return
        }
        let f: Kopierknopf
        if let da = knopfFenster {
            f = da
        } else {
            f = Kopierknopf()
            f.beimKlick = { [weak self] in self?.kopieren() }
            f.beimZustand = { [weak self] schwebt, gedrueckt in
                guard let self else { return }
                self.knopfSchwebt = schwebt
                self.knopfGedrueckt = gedrueckt
                self.knopfZeichnen()
            }
            knopfFenster = f
        }
        f.stellen(r, ueber: fenster)
    }

    var platzBedarf: (ring: [CGRect], karte: CGRect?) {
        guard wurzel != nil, aufBild == nil else { return ([], nil) }
        return ((ziel.map { [$0] } ?? []) + meide, karte?.frame)
    }

    private func vorbereiten(_ neu: CGRect) -> CALayer {
        if let wurzel, neu == schirm { return wurzel }
        wegraeumen()
        schirm = neu
        let w = CALayer()
        w.isGeometryFlipped = true
        if let aufBild {
            w.frame = CGRect(origin: .zero, size: aufBild)
        } else {
            let hauptHoehe = NSScreen.screens.first?.frame.height ?? 0
            let rahmen = NSRect(x: neu.minX, y: hauptHoehe - neu.maxY, width: neu.width, height: neu.height)
            let f = Ebenenfenster(contentRect: rahmen, styleMask: .borderless, backing: .buffered, defer: false)
            f.isOpaque = false
            f.backgroundColor = .clear
            f.hasShadow = false
            f.ignoresMouseEvents = true
            f.isReleasedWhenClosed = false
            f.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)))
            f.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let ansicht = NSView(frame: NSRect(origin: .zero, size: rahmen.size))
            ansicht.wantsLayer = true
            f.contentView = ansicht
            f.setFrame(rahmen, display: false)
            w.frame = ansicht.bounds
            w.bounds = CGRect(origin: neu.origin, size: neu.size)
            ansicht.layer?.addSublayer(w)
            f.orderFrontRegardless()
            fenster = f
        }
        wurzel = w
        return w
    }

    private var frei: CGRect {
        if aufBild == nil {
            let hauptHoehe = NSScreen.screens.first?.frame.height ?? 0
            if let s = NSScreen.screens.first(where: { abs($0.frame.minX - schirm.minX) < 1 && abs(hauptHoehe - $0.frame.maxY - schirm.minY) < 1 }) {
                let v = s.visibleFrame
                return CGRect(x: v.minX, y: hauptHoehe - v.maxY, width: v.width, height: v.height).insetBy(dx: 8, dy: 8)
            }
        }
        return CGRect(x: schirm.minX + 8, y: schirm.minY + 34, width: schirm.width - 16, height: schirm.height - 34 - 70)
    }

    private func einblenden(_ s: CALayer) {
        guard aufBild == nil else { return }
        let rein = CABasicAnimation(keyPath: "opacity")
        rein.fromValue = 0
        rein.toValue = 1
        rein.duration = 0.14
        s.add(rein, forKey: "rein")
    }

    private func strich(_ pfad: CGPath, breite: CGFloat, gefuellt: Bool = false) {
        guard let wurzel else { return }
        for (farbe, plus) in [(NSColor(white: 0, alpha: 0.5), CGFloat(2.2)), (Self.farbe, CGFloat(0))] {
            let form = CAShapeLayer()
            if plus == 0 { form.name = Self.inMarkenfarbe }
            form.path = pfad
            form.fillColor = gefuellt ? farbe.cgColor : nil
            form.strokeColor = farbe.cgColor
            form.lineWidth = gefuellt ? plus : breite + plus
            form.lineCap = .round
            form.lineJoin = .round
            wurzel.addSublayer(form)
            zeichen.append(form)
            einblenden(form)
        }
    }

    private func ring(bei p: CGPoint) {
        let r = Self.ringRadius
        strich(CGPath(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r), transform: nil), breite: 2.5)
    }

    private func pfeil(von a: CGPoint, nach b: CGPoint, abstandVomStart: CGFloat, punktAmEnde: Bool = true) {
        let laenge = hypot(b.x - a.x, b.y - a.y)
        guard laenge > abstandVomStart + 8 else { return }
        let e = CGPoint(x: (b.x - a.x) / laenge, y: (b.y - a.y) / laenge)
        let start = CGPoint(x: a.x + e.x * abstandVomStart, y: a.y + e.y * abstandVomStart)
        let ende = punktAmEnde ? CGPoint(x: b.x - e.x * 7, y: b.y - e.y * 7) : b
        let linie = CGMutablePath()
        linie.move(to: start)
        linie.addLine(to: ende)
        let quer = CGPoint(x: -e.y, y: e.x), spitze: CGFloat = 9
        linie.move(to: CGPoint(x: ende.x - e.x * spitze + quer.x * spitze * 0.6, y: ende.y - e.y * spitze + quer.y * spitze * 0.6))
        linie.addLine(to: ende)
        linie.addLine(to: CGPoint(x: ende.x - e.x * spitze - quer.x * spitze * 0.6, y: ende.y - e.y * spitze - quer.y * spitze * 0.6))
        strich(linie, breite: 2.5)
        for schritt in stride(from: abstandVomStart, through: laenge, by: 16) {
            meide.append(CGRect(x: a.x + e.x * schritt - 11, y: a.y + e.y * schritt - 11, width: 22, height: 22))
        }
        if punktAmEnde { strich(CGPath(ellipseIn: CGRect(x: b.x - 4, y: b.y - 4, width: 8, height: 8), transform: nil), breite: 0, gefuellt: true) }
    }

    private func puls() {
        guard aufBild == nil, let wurzel, let p = ringMitte else { return }
        let r = Self.ringRadius
        let form = CAShapeLayer()
        let box = CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)
        form.path = CGPath(ellipseIn: box, transform: nil)
        form.bounds = box
        form.position = p
        form.fillColor = nil
        form.strokeColor = Self.farbe.cgColor
        form.name = Self.inMarkenfarbe
        form.lineWidth = 2
        form.opacity = 0
        wurzel.addSublayer(form)
        zeichen.append(form)
        let wachsen = CABasicAnimation(keyPath: "transform.scale")
        wachsen.fromValue = 1
        wachsen.toValue = 2.3
        let weg = CABasicAnimation(keyPath: "opacity")
        weg.fromValue = 0.85
        weg.toValue = 0
        let beides = CAAnimationGroup()
        beides.animations = [wachsen, weg]
        beides.duration = 0.6
        beides.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
        form.add(beides, forKey: "puls")
    }

    private func karteSetzen(satz: String, woran: String) {
        guard let wurzel else { return }
        self.satz = satz
        self.woran = woran
        let absatz = NSMutableParagraphStyle()
        absatz.paragraphSpacing = 3
        absatz.lineBreakMode = .byWordWrapping
        let p = Self.p
        let kopfArt: [NSAttributedString.Key: Any] = [.font: Self.kopfSchrift, .foregroundColor: p.stift(nil), .paragraphStyle: absatz]
        let satzArt: [NSAttributedString.Key: Any] = [.font: Aussehen.schrift(.text), .foregroundColor: p.text, .paragraphStyle: absatz]
        let woranArt: [NSAttributedString.Key: Any] = [.font: Aussehen.schrift(.hinweis), .foregroundColor: p.text2, .paragraphStyle: absatz]
        let hinweisAbsatz = NSMutableParagraphStyle()
        hinweisAbsatz.paragraphSpacingBefore = 3
        let hinweis = NSAttributedString(string: Self.frageHinweis, attributes: [
            .font: Aussehen.schrift(.klein), .foregroundColor: p.text2, .paragraphStyle: hinweisAbsatz,
        ])
        let neu: CALayer
        let pause = pausenZeile.map { NSAttributedString(string: ($0 == Markenfuehrung.pausiert ? "⏸ " : "") + $0, attributes: woranArt) }
        if !tippen {
            let inhalt = NSMutableAttributedString()
            if let pause {
                inhalt.append(pause)
                inhalt.append(NSAttributedString(string: "\n", attributes: woranArt))
            }
            inhalt.append(NSAttributedString(string: kopf, attributes: kopfArt))
            if !satz.isEmpty { inhalt.append(NSAttributedString(string: "\n" + satz, attributes: satzArt)) }
            if !woran.isEmpty { inhalt.append(NSAttributedString(string: "\n→ " + woran, attributes: woranArt)) }
            inhalt.append(NSAttributedString(string: "\n", attributes: woranArt))
            inhalt.append(hinweis)
            neu = kasten(inhalt)
        } else {
            let rumpf = NSMutableAttributedString()
            if !satz.isEmpty { rumpf.append(NSAttributedString(string: satz, attributes: satzArt)) }
            if !woran.isEmpty { rumpf.append(NSAttributedString(string: (satz.isEmpty ? "" : "\n") + "→ " + woran, attributes: woranArt)) }
            neu = kastenZumTippen(pause: pause, kopf: NSAttributedString(string: kopf, attributes: kopfArt), rumpf: rumpf, hinweis: hinweis)
        }
        let g = neu.bounds.size
        neu.frame = CGRect(origin: platz(g), size: g)
        let alt = karte
        wurzel.addSublayer(neu)
        karte = neu
        if alt == nil { einblenden(neu) }
        alt?.removeFromSuperlayer()
        knopfAnpassen()
    }

    private func kasten(_ inhalt: NSAttributedString) -> CALayer {
        let mass = inhalt.boundingRect(with: CGSize(width: Self.breite(fuer: inhalt), height: 10_000), options: [.usesLineFragmentOrigin, .usesFontLeading])
        let tb = ceil(mass.width) + 1, th = ceil(mass.height) + 2
        let aussen = CALayer()
        aussen.bounds = CGRect(x: 0, y: 0, width: tb + 22, height: th + 14)
        Self.karteFaerben(aussen)
        let t = CATextLayer()
        t.string = inhalt
        t.isWrapped = true
        t.contentsScale = 2
        t.frame = CGRect(x: 11, y: 7, width: tb, height: th)
        aussen.addSublayer(t)
        return aussen
    }

    private func kastenZumTippen(pause: NSAttributedString?, kopf: NSAttributedString, rumpf: NSAttributedString, hinweis: NSAttributedString) -> CALayer {
        let rand: CGFloat = 11, oben: CGFloat = 7, luft: CGFloat = 6, neben: CGFloat = 10
        let pal = Self.p
        let breite = Self.breite(fuer: rumpf)
        var teile: [CALayer] = []
        let p = pause.map { Self.textEbene($0, breite: breite) }
        let kn = tippText != nil ? knopfBauen() : nil
        let k = Self.textEbene(kopf, breite: breite)
        var enter: (vor: CATextLayer, taste: CALayer, nach: CATextLayer?)?
        if enterZeile != .keine {
            var an = false, vorsichtig = false
            if case .hinweis(let v) = enterZeile { an = true; vorsichtig = v }
            let wortArt: [NSAttributedString.Key: Any] = [.font: Aussehen.schrift(.text, an ? .semibold : .regular),
                                                         .foregroundColor: an ? pal.text : pal.text2]
            let satz = (an ? (vorsichtig ? L("Done typing? Then %@") : L("Now press %@")) : L("then %@")).components(separatedBy: "%@")
            let vorWort = satz[0].trimmingCharacters(in: .whitespaces), nachWort = satz.count > 1 ? satz[1].trimmingCharacters(in: .whitespaces) : ""
            let vor = Self.textEbene(NSAttributedString(string: vorWort, attributes: wortArt))
            let nach = nachWort.isEmpty ? nil : Self.textEbene(NSAttributedString(string: nachWort, attributes: wortArt))
            let schrift = Self.textEbene(NSAttributedString(string: "↩ Enter", attributes: [
                .font: Aussehen.schrift(.text, .semibold),
                .foregroundColor: an ? pal.aufStift(nil) : pal.text,
            ]))
            let taste = CALayer()
            taste.bounds = CGRect(x: 0, y: 0, width: schrift.bounds.width + 14, height: schrift.bounds.height + 6)
            taste.cornerRadius = 5
            taste.borderWidth = 1
            taste.borderColor = an ? pal.stift(nil).cgColor : pal.text2.cgColor
            taste.backgroundColor = an ? pal.stift(nil).cgColor : pal.flaeche.cgColor
            schrift.frame = CGRect(origin: CGPoint(x: 7, y: 3), size: schrift.bounds.size)
            taste.addSublayer(schrift)
            enter = (vor, taste, nach)
        }
        let r = rumpf.length > 0 ? Self.textEbene(rumpf, breite: breite) : nil
        let h = Self.textEbene(hinweis, breite: breite)
        let enterBreit = enter.map { $0.vor.bounds.width + 6 + $0.taste.bounds.width + ($0.nach.map { 6 + $0.bounds.width } ?? 0) } ?? 0
        let kopfBreit = k.bounds.width + (kn.map { neben + $0.bounds.width } ?? 0)
        let innenBreit = max(p?.bounds.width ?? 0, kopfBreit, enterBreit, r?.bounds.width ?? 0, h.bounds.width)
        var y = oben
        if let p {
            p.frame = CGRect(origin: CGPoint(x: rand, y: y), size: p.bounds.size)
            y += p.bounds.height + 1
            teile.append(p)
        }
        if let kn {
            let ersteZeile = ceil(Self.kopfSchrift.ascender - Self.kopfSchrift.descender + Self.kopfSchrift.leading)
            let zeileHoch = max(ersteZeile, kn.bounds.height)
            k.frame = CGRect(origin: CGPoint(x: rand, y: y + ((zeileHoch - ersteZeile) / 2).rounded()), size: k.bounds.size)
            kn.frame = CGRect(origin: CGPoint(x: rand + innenBreit - kn.bounds.width, y: y + ((zeileHoch - kn.bounds.height) / 2).rounded()), size: kn.bounds.size)
            y = max(k.frame.maxY, kn.frame.maxY)
            teile += [k, kn]
        } else {
            k.frame = CGRect(origin: CGPoint(x: rand, y: y), size: k.bounds.size)
            y += k.bounds.height
            teile.append(k)
        }
        if let e = enter {
            y += luft
            let zeileHoch = max(e.taste.bounds.height, e.vor.bounds.height)
            e.vor.frame = CGRect(origin: CGPoint(x: rand, y: y + (zeileHoch - e.vor.bounds.height) / 2), size: e.vor.bounds.size)
            e.taste.frame = CGRect(origin: CGPoint(x: e.vor.frame.maxX + 6, y: y + (zeileHoch - e.taste.bounds.height) / 2), size: e.taste.bounds.size)
            e.nach?.frame = CGRect(origin: CGPoint(x: e.taste.frame.maxX + 6, y: y + (zeileHoch - (e.nach?.bounds.height ?? 0)) / 2), size: e.nach?.bounds.size ?? .zero)
            y += zeileHoch
            teile += [e.vor, e.taste] + (e.nach.map { [$0] } ?? [])
            kappe = e.taste
        }
        if let r {
            y += luft
            r.frame = CGRect(origin: CGPoint(x: rand, y: y), size: r.bounds.size)
            y += r.bounds.height
            teile.append(r)
        }
        y += 3
        h.frame = CGRect(origin: CGPoint(x: rand, y: y), size: h.bounds.size)
        y += h.bounds.height
        teile.append(h)
        let aussen = CALayer()
        aussen.bounds = CGRect(x: 0, y: 0, width: innenBreit + 2 * rand, height: y + oben)
        Self.karteFaerben(aussen)
        for t in teile { aussen.addSublayer(t) }
        return aussen
    }

    private static func karteFaerben(_ k: CALayer) {
        k.backgroundColor = p.grund.cgColor
        k.cornerRadius = 9
        k.borderColor = p.rand.cgColor
        k.borderWidth = p.randBreite
    }

    private static func breite(fuer s: NSAttributedString) -> CGFloat {
        for b in breiten.dropLast() where s.boundingRect(with: CGSize(width: b, height: 10_000), options: [.usesLineFragmentOrigin, .usesFontLeading]).height <= hoeheGrenze {
            return b
        }
        return breiten.last ?? textBreite
    }

    private static func textEbene(_ s: NSAttributedString, breite: CGFloat = textBreite) -> CATextLayer {
        let m = s.boundingRect(with: CGSize(width: breite, height: 10_000), options: [.usesLineFragmentOrigin, .usesFontLeading])
        let t = CATextLayer()
        t.string = s
        t.isWrapped = true
        t.contentsScale = 2
        t.bounds = CGRect(x: 0, y: 0, width: ceil(m.width) + 1, height: ceil(m.height) + 2)
        return t
    }

    private func platz(_ g: CGSize) -> CGPoint {
        let frei = self.frei
        let unten = CGPoint(x: frei.midX - g.width / 2, y: frei.maxY - 20 - g.height)
        guard let ziel else { return unten }
        let gesperrt = ziel.insetBy(dx: -6, dy: -6)
        func klemme(_ wert: CGFloat, _ von: CGFloat, _ bis: CGFloat) -> CGFloat { min(max(wert, von), max(von, bis)) }
        let x = klemme(ziel.midX - 28, frei.minX, frei.maxX - g.width), y = klemme(ziel.midY - g.height / 2, frei.minY, frei.maxY - g.height)
        var kandidaten: [CGPoint] = []
        if let f = kleinesFenster {
            kandidaten += [CGPoint(x: f.minX - 10 - g.width, y: y), CGPoint(x: f.maxX + 10, y: y)]
        }
        kandidaten += [CGPoint(x: x, y: ziel.maxY + 10), CGPoint(x: x, y: ziel.minY - 10 - g.height),
                       CGPoint(x: ziel.maxX + 12, y: y), CGPoint(x: ziel.minX - 12 - g.width, y: y)]
        let rahmen = kandidaten.map { CGRect(origin: $0, size: g) }.filter { frei.insetBy(dx: -1, dy: -1).contains($0) && !$0.intersects(gesperrt) }
        let sperren = meide + (kleinesFenster.map { [$0] } ?? [])
        return (rahmen.first { r in !sperren.contains { $0.intersects(r) } } ?? rahmen.first)?.origin ?? unten
    }

    static func kopfzeile(_ s: Schritt) -> String {
        func mit(_ wort: String) -> String { s.name.map { "\(wort) · \($0)" } ?? wort }
        switch s.art {
        case .klick: return s.name ?? L("Click here")
        case .doppelklick: return mit(L("Double-click"))
        case .rechtsklick: return mit(L("Right-click"))
        case .dreifachklick: return mit(L("Triple-click"))
        case .zieh: return mit(L("Drag"))
        case .scroll:
            let wohin = ["runter": L("Scroll down"), "hoch": L("Scroll up"), "links": L("Scroll left"), "rechts": L("Scroll right")]
            return mit(s.richtung.flatMap { wohin[$0] } ?? L("Scroll"))
        case .tippe: return L("Type: %@", s.text ?? "")
        case .taste: return L("Press %@", s.tasten.map(tastenzeichen).joined(separator: " "))
        case .fertig: return L("Done ✓")
        case .unlesbar: return s.roh
        }
    }

    private static func tastenzeichen(_ taste: String) -> String {
        let zeichen = ["cmd": "⌘", "shift": "⇧", "alt": "⌥", "ctrl": "⌃", "enter": "⏎", "tab": "⇥", "space": L("Space"), "backspace": "⌫",
                       "up": "↑", "down": "↓", "left": "←", "right": "→", "esc": "esc"]
        return zeichen[taste] ?? (taste.count == 1 ? taste.uppercased() : taste)
    }

    private static func richtung(_ name: String?) -> CGPoint? {
        switch name {
        case "runter": return CGPoint(x: 0, y: 1)
        case "hoch": return CGPoint(x: 0, y: -1)
        case "links": return CGPoint(x: -1, y: 0)
        case "rechts": return CGPoint(x: 1, y: 0)
        default: return nil
        }
    }

    static func schirmUnterMaus() -> CGRect {
        let maus = CGEvent(source: nil)?.location ?? .zero
        var nummer: CGDirectDisplayID = 0
        var anzahl: UInt32 = 0
        if CGGetDisplaysWithPoint(maus, 1, &nummer, &anzahl) == .success, anzahl > 0 { return CGDisplayBounds(nummer) }
        return CGDisplayBounds(CGMainDisplayID())
    }
}

@MainActor
protocol Markenflaeche: AnyObject {
    func zeige(_ schritt: Schritt, ort: CGPoint?, nach: CGPoint?, lage: Lage)
    func text(satz: String, woran: String)
    func status(_ zeile: String, schirm: CGRect, lebendig: Bool)
    func nochmal()
    func enterHinweis(vorsichtig: Bool)
    func angehalten(_ zeile: String?)
    var kartenRahmen: CGRect? { get }
}

extension Begleitmarke: Markenflaeche {}

@MainActor
final class Markenfuehrung {
    static var siehtHin: String { L("Honeyguide is looking …") }
    static var pausiert: String { L("Paused") }

    private let flaeche: Markenflaeche
    private(set) var schritt: Schritt?
    private var ort: CGPoint?
    private var nach: CGPoint?
    private(set) var lage: Lage?
    private(set) var pausiert = false
    private var vorPause: (schritt: Schritt, ort: CGPoint?)?
    private(set) var pausenZeile = Markenfuehrung.pausiert

    init(_ flaeche: Markenflaeche) { self.flaeche = flaeche }

    func pausenZeileSetzen(_ zeile: String) {
        guard zeile != pausenZeile else { return }
        pausenZeile = zeile
        if pausiert { flaeche.angehalten(zeile) }
    }

    func aufKarte(_ e: Eingabe) -> Bool {
        guard e.art != .taste, let k = flaeche.kartenRahmen else { return false }
        return k.contains(e.ort)
    }

    func eingabe(_ e: Eingabe) {
        guard !pausiert, let s = schritt, let lage, s.art != .tippe,
              Beleg.treffer(s, ziel: ort, zielNach: nach, flaeche: nil, eingaben: [e], radius: Beleg.radius(breite: lage.schirm.width)).treffer == .getroffen
        else { return }
        schritt = nil
        flaeche.status(Self.siehtHin, schirm: lage.schirm, lebendig: true)
    }

    func meldung(_ m: Begleiter.Meldung) {
        switch m {
        case .marke(_, let s, let o, let n, let l, _):
            let alt = vorPause
            let warPausiert = pausiert
            pausiert = false
            vorPause = nil
            schritt = s
            ort = o
            nach = n
            lage = l
            if warPausiert, let alt, Self.gleicheKarte(alt.schritt, alt.ort, s, o, breite: l.schirm.width) {
                flaeche.angehalten(nil)
            } else {
                flaeche.zeige(s, ort: o, nach: n, lage: l)
            }
        case .angehalten:
            pausiert = true
            if let s = schritt { vorPause = (s, ort) }
            flaeche.angehalten(pausenZeile)
        case .fortgesetzt:
            if pausiert { flaeche.angehalten(Self.siehtHin) }
        case .antwort(_, let a):
            if schritt != nil { flaeche.text(satz: a.satz, woran: a.woran) }
        case .befund(_, let b, _):
            guard let s = schritt else { return }
            if b.folge == .bleibt {
                flaeche.nochmal()
            } else if s.art != .tippe, let lage {
                schritt = nil
                flaeche.status(Self.siehtHin, schirm: lage.schirm, lebendig: true)
            }
        case .hinweis(_, let vorsichtig):
            if schritt?.art == .tippe { flaeche.enterHinweis(vorsichtig: vorsichtig) }
        }
    }

    static func gleicheKarte(_ a: Schritt, _ ortA: CGPoint?, _ b: Schritt, _ ortB: CGPoint?, breite: CGFloat) -> Bool {
        var x = a, y = b
        x.punkt = ortA
        y.punkt = ortB
        if a.art == .zieh || b.art == .zieh { return false }
        return Schritt.gleich(x, y, radius: Beleg.radius(breite: breite))
    }
}
