import AppKit

struct Blick: @unchecked Sendable {
    let bild: CGImage
    let raster: Raster
    let lage: Lage
    var deckung: Deckung? = nil

    func gezeichnet(pixel p: CGPoint) -> Bool {
        guard let deckung, bild.width > 0, bild.height > 0 else { return true }
        return deckung.gezeichnet(x: p.x / CGFloat(bild.width), y: p.y / CGFloat(bild.height))
    }

    var faktor: CGFloat { lage.schirm.width / CGFloat(bild.width) }
    func punkt(_ pixel: CGPoint) -> CGPoint { CGPoint(x: lage.schirm.minX + pixel.x * faktor, y: lage.schirm.minY + pixel.y * faktor) }
    func pixel(_ punkt: CGPoint) -> CGPoint { CGPoint(x: (punkt.x - lage.schirm.minX) / faktor, y: (punkt.y - lage.schirm.minY) / faktor) }
    var leisteZeilen: Int { lage.schirm.height > 0 ? Int((lage.leistenHoehe / lage.schirm.height * CGFloat(raster.hoehe)).rounded(.up)) : 0 }
}

@MainActor
protocol Begleitquelle: AnyObject {
    func blick() async -> Blick?
    func blickVoll() async -> CGImage?
    func trefferflaeche(bei punkt: CGPoint) -> CGRect?
    func feld() async -> Feldstand?
}

@MainActor
final class Bildschirmquelle: Begleitquelle {
    private let fuehler = Fuehler()
    private var programm: NSRunningApplication?
    private let darfSehen: (NSRunningApplication) -> Bool

    init(darfSehen: ((NSRunningApplication) -> Bool)? = nil) {
        self.darfSehen = darfSehen ?? { _ in true }
        if darfSehen != nil {
            let pruefe = self.darfSehen
            fuehler.rueckfallNur = {
                NSWorkspace.shared.runningApplications.filter { !$0.isTerminated && pruefe($0) }.map(\.processIdentifier)
            }
        }
    }

    private func erlaubtesProgramm() -> NSRunningApplication? {
        if let vorne = NSWorkspace.shared.frontmostApplication, vorne.processIdentifier != ProcessInfo.processInfo.processIdentifier { programm = vorne }
        guard let p = programm, !p.isTerminated, darfSehen(p) else { return nil }
        return p
    }

    private func lage() -> Lage? {
        guard let p = erlaubtesProgramm() else { return nil }
        return Fuehler.lage(pid: p.processIdentifier, appName: p.localizedName ?? "?", bundleID: p.bundleIdentifier)
    }

    func blick() async -> Blick? {
        guard let lage = lage(), let s = await fuehler.bild(lage), let raster = Raster(s.bild) else { return nil }
        return Blick(bild: s.bild, raster: raster, lage: lage, deckung: s.deckung)
    }

    func blickVoll() async -> CGImage? {
        guard let lage = lage() else { return nil }
        return await fuehler.bild(lage, kante: nil)?.bild
    }

    func trefferflaeche(bei punkt: CGPoint) -> CGRect? {
        guard let p = erlaubtesProgramm() else { return nil }
        return Fuehler.elementRahmen(bei: punkt, pid: p.processIdentifier)
    }

    func feld() async -> Feldstand? {
        guard let p = erlaubtesProgramm() else { return nil }
        return await Feldzeuge.lesenImHintergrund(pid: p.processIdentifier)
    }
}

@MainActor
protocol Begleitfrager: AnyObject {
    func fragen(text: String, jpeg: Data, beiMarke: @escaping (String) -> Void) async -> Begleitmodell.Ergebnis
    func verwerfen()
    func vorbildSetzen(_ jpeg: Data?)
}

@MainActor
extension Begleitfrager {
    func vorbildSetzen(_ jpeg: Data?) {}
}

final class Begleitmodell: Begleitfrager {
    struct Ergebnis: Sendable {
        var text = ""
        var fehler: String?
        var sErstesWort: Double?
        var sMarke: Double?
        var sFertig: Double?
        var usd = 0.0
        var eingabe = 0
        var ausgabe = 0
        var fuenfStunden: Double?
        var verworfen = false
    }

    private let anleitung: String
    private var vorrat: [ClaudeVerbindung] = []
    private var laufend: Sammler?
    private var frist: Duration { ClaudeVerbindung.nutztLokal ? .seconds(180) : .seconds(40) }

    nonisolated static let denkstufe = "high"

    init(anleitung: String) { self.anleitung = anleitung }

    private var vorbild: Data?
    func vorbildSetzen(_ jpeg: Data?) { vorbild = jpeg }

    static func inhalt(text: String, jpeg: Data, vorbild: Data?) -> [[String: Any]] {
        func bild(_ d: Data) -> [String: Any] { ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": d.base64EncodedString()]] }
        return [["type": "text", "text": text]] + (vorbild.map { [bild($0)] } ?? []) + [bild(jpeg)]
    }

    func starten() {
        while vorrat.count < 2 {
            let v = ClaudeVerbindung(systemprompt: anleitung, ohneZwischenspeicher: true, denkstufe: Self.denkstufe)
            v.starten()
            vorrat.append(v)
        }
    }

    func beenden() {
        for v in vorrat { v.beenden() }
        vorrat.removeAll()
    }

    @MainActor private final class Sammler {
        var e = Ergebnis()
        var fortsetzung: CheckedContinuation<Ergebnis, Never>?
        func ende() {
            guard let f = fortsetzung else { return }
            fortsetzung = nil
            f.resume(returning: e)
        }
    }

    func verwerfen() {
        guard let s = laufend, s.fortsetzung != nil else { return }
        s.e.verworfen = true
        s.ende()
    }

    func fragen(text: String, jpeg: Data, beiMarke: @escaping (String) -> Void) async -> Ergebnis {
        starten()
        let v = vorrat.removeFirst()
        let inhalt = Self.inhalt(text: text, jpeg: jpeg, vorbild: vorbild)
        let s = Sammler()
        laufend = s
        let start = Date()
        let ergebnis = await withCheckedContinuation { (fortsetzung: CheckedContinuation<Ergebnis, Never>) in
            s.fortsetzung = fortsetzung
            let markePruefen: (Bool) -> Void = { amEnde in
                guard s.fortsetzung != nil, s.e.sMarke == nil, let zeile = Antwort.stiftZeile(s.e.text, amEnde: amEnde) else { return }
                s.e.sMarke = Date().timeIntervalSince(start)
                beiMarke(zeile)
            }
            v.fragen(inhalt) { ereignis in
                guard s.fortsetzung != nil else { return }
                switch ereignis {
                case .text(let stueck):
                    if s.e.text.isEmpty { s.e.sErstesWort = Date().timeIntervalSince(start) }
                    s.e.text += stueck
                    markePruefen(false)
                case .fertig(let e):
                    if s.e.text.isEmpty { s.e.text = e.text }
                    markePruefen(true)
                    s.e.sFertig = Date().timeIntervalSince(start)
                    s.e.usd = e.kostenUSD ?? 0
                    s.e.eingabe = e.eingabeToken ?? 0
                    s.e.ausgabe = e.ausgabeToken ?? 0
                    s.e.fuenfStunden = e.fuenfStunden
                    s.ende()
                case .fehler(let meldung):
                    s.e.fehler = meldung
                    s.ende()
                default:
                    break
                }
            }
            Task { @MainActor [frist] in
                try? await Task.sleep(for: frist)
                if s.fortsetzung != nil {
                    s.e.fehler = L("The model didn't answer in time.")
                    s.ende()
                }
            }
        }
        laufend = nil
        v.neueRunde()
        vorrat.append(v)
        return ergebnis
    }
}

@MainActor
final class Begleiter {
    enum Ende: Sendable, Equatable {
        case fertig
        case abgebrochen
        case fehler(String)
    }

    enum Meldung {
        case marke(nr: Int, schritt: Schritt, ort: CGPoint?, nach: CGPoint?, lage: Lage, seitEingabe: Double?)
        case antwort(nr: Int, Antwort)
        case befund(nr: Int, Beleg.Befund, anteil: Double?)
        case hinweis(nr: Int, vorsichtig: Bool)
        case angehalten(nr: Int)
        case fortgesetzt(nr: Int)
    }

    enum Halt: Hashable, Sendable { case frage, pause, programm, ausgeblendet }

    enum Takt {
        static let ruheAbstand = 0.3
        static let wachAbstand = 0.5
        static let ersterBlick = 0.10
        static let blickAbstand = 0.15
        static let hoechstensBewegt = 1.0
        static let unveraendertNach = 1.5
        static let tippPause = 1.0
        static let scrollPause = 0.4
        static let doppelklickPause = 0.35
    }

    var beiMeldung: ((Meldung) -> Void)?

    var enterErkennen = true
    var enterGefragt: Bool { enterErkennen && tipp?.waechter.enter == true }

    private let ziel: String
    private let quelle: Begleitquelle
    private let modell: Begleitfrager
    private let journal: Journal?

    private(set) var stand: Aufgabenstand

    private(set) var halt: Set<Halt> = []
    private struct Pausenstand {
        let von: Date
        var eingaben = 0
        var aufrufVerworfen = false
    }
    private var pause: Pausenstand?
    var angehalten: Bool { pause != nil }
    private var haltNummer = 0
    private var aufrufNr = 0
    private var aufrufLaeuft = false
    private var offeneKarte: (nr: Int, schritt: Schritt, text: String)?
    private var karteDurchWort = false
    private var karteNr = 0
    private var nachtrag: (nr: Int, nachweis: Aufgabenstand.Nachweis)?

    private var eingang: [Eingabe] = []
    private var abbruch = false
    private var wecker: CheckedContinuation<Void, Never>?
    private var weckNummer = 0
    private var marke: (datum: Date, schritt: Schritt)?

    private var aufrufRuhe: Ruhe?
    private var aufrufLetzter: Raster?
    private var veraltet = false
    private var veraltetInFolge = 0
    private var ohneRing = false
    static let veraltetHoechstens = 2
    static let aufrufBlickAbstand = 0.2
    static let ohneBildNochmal = 0.5
    static let ohneBildHoechstens = 1.0

    private struct Tippstand {
        var waechter: Tippwaechter
        var text: String
        var marke: Int
        var zeile: [String: Any]
        var grund: Tippwaechter.Grund?
        var urteilUm: Date?
        var aufrufUm: Date?
        var verworfen = 0
        var offenBeimUrteil = false
        var feldVorher: Feldstand?
        var lesungen: [Tippwaechter.Zeugnis] = []
        var lesbar = 0
        var passwort = false
        var rolle: String?
        var fragezeiten: [Double] = []
        var ruhe: Ruhe?
        var bildVorher: CGImage?
        var bildLesungen: [Tippwaechter.Zeugnis] = []
        var lesezeiten: [Double] = []
        var bildUm: Double?
        var tippzeilen: [ClosedRange<CGFloat>]?
        var ohneTippzeile = 0
        var hinweisNachTaste: Double?
        var hinweisVorsichtig = false
        var pause = false
        var pauseDanach = false

        var bildNachLetzterTaste: Bool { bildUm.map { $0 >= (waechter.tasten.last ?? .infinity) } ?? false }

        var programmSchweigt: Bool { lesbar == 0 && !passwort }
    }
    private var tipp: Tippstand?
    private var aufProbe = false
    private var verworfen = false
    private var letzteTasteUm: Date?
    private var feldBeiMarke: (marke: Int, stand: Feldstand?)?

    static let feldNachTaste = 0.05
    static let bildNachTaste = 0.15
    static let zeileNachTaste = 0.10
    static let bildHoechstens = 0.6
    private var bildLiest = false

    @MainActor private final class Einmal { var vorbei = false }

    private func bildLesen(hoechstens frist: Double) async -> Bool {
        let einmal = Einmal()
        return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            Task { @MainActor [weak self] in
                let gelesen = await self?.bildLesen() ?? false
                if !einmal.vorbei { einmal.vorbei = true; c.resume(returning: gelesen) }
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(frist))
                if !einmal.vorbei { einmal.vorbei = true; c.resume(returning: false) }
            }
        }
    }

    init(ziel: String, quelle: Begleitquelle, modell: Begleitfrager, journal: Journal?) {
        self.ziel = ziel
        self.quelle = quelle
        self.modell = modell
        self.journal = journal
        self.stand = Aufgabenstand(ziel: ziel)
    }

    func vorbildSetzen(_ jpeg: Data?) {
        stand.vorbild = jpeg != nil
        modell.vorbildSetzen(jpeg)
    }

    func anhalten(_ grund: Halt) {
        guard !abbruch else { return }
        halt.insert(grund)
        guard pause == nil else { return }
        pause = Pausenstand(von: Date())
        haltNummer += 1
        if aufrufLaeuft, marke == nil {
            pause?.aufrufVerworfen = true
            modell.verwerfen()
        }
        beiMeldung?(.angehalten(nr: karteNr))
        wecken()
    }

    func loesen(_ grund: Halt) {
        halt.remove(grund)
        if halt.isEmpty { wecken() }
    }

    func weiter() {
        halt.subtract([.frage, .pause])
        if halt.isEmpty { wecken() }
    }

    func gesagt(_ text: String) {
        stand.gesagt(text)
        journal?.schreiben(["art": "gesagt", "text": text, "karte": stand.karte?.nr ?? NSNull()])
    }

    func sagen(_ satz: Begleitsatz) {
        switch satz {
        case .weiter:
            journal?.schreiben(["art": "satz", "satz": satz.rawValue])
            weiter()
        case .pause:
            journal?.schreiben(["art": "satz", "satz": satz.rawValue])
            anhalten(.pause)
        case .beenden:
            journal?.schreiben(["art": "satz", "satz": satz.rawValue])
            abbrechen()
        case .selbstGemacht, .ueberspringen, .findeNicht:
            guard !abbruch else { return }
            anhalten(.frage)
            gesagt(satz.rawValue)
            if satz != .findeNicht, let k = offeneKarte {
                let n: Aufgabenstand.Nachweis = satz == .selbstGemacht ? .duSagst : .uebersprungen
                if aufrufLaeuft, marke != nil, k.nr == karteNr {
                    nachtrag = (k.nr, n)
                } else {
                    stand.erledigt(k.text, karte: k.nr, nachweis: n)
                    journal?.schreiben(["art": "erledigt", "karte": k.nr, "nachweis": n.rawValue])
                }
                offeneKarte = nil
                if stand.karte?.nr == k.nr { stand.karte?.ausgefuehrt = true }
                karteDurchWort = true
            }
            weiter()
        }
    }

    func eingabe(_ e: Eingabe) {
        if pause != nil {
            pause?.eingaben += 1
            return
        }
        if e.art == .taste, aufProbe, marke == nil, !verworfen {
            verworfen = true
            modell.verwerfen()
        }
        if e.art == .taste { letzteTasteUm = max(letzteTasteUm ?? e.datum, e.datum) }
        eingang.append(e)
        wecken()
    }

    private func feldVorherLesen() async -> Feldstand? {
        let start = Date()
        guard let stand = await quelle.feld(), letzteTasteUm.map({ $0 < start }) ?? true else { return nil }
        return stand
    }

    @discardableResult
    private func feldLesen() async -> Bool {
        guard let marke = tipp?.marke else { return false }
        let start = Date()
        guard let stand = await quelle.feld(), var t = tipp, t.marke == marke else { return false }
        let z = Feldzeuge.zeugnis(stand, grund: t.feldVorher, erwartet: t.text)
        t.waechter.zeuge(z, standVon: start.timeIntervalSinceReferenceDate)
        t.lesungen.append(z)
        if stand.lesbar { t.lesbar += 1 }
        if stand.passwort { t.passwort = true }
        if t.rolle == nil { t.rolle = stand.rolle }
        t.fragezeiten.append(stand.dauer)
        tipp = t
        wecken()
        return true
    }

    private func feldNachTaste(_ taste: Date) {
        guard let marke = tipp?.marke else { return }
        Task { @MainActor [weak self] in
            let warte = taste.addingTimeInterval(Self.feldNachTaste).timeIntervalSinceNow
            if warte > 0 { try? await Task.sleep(for: .seconds(warte)) }
            guard let self, self.tipp?.marke == marke else { return }
            await self.feldLesen()
            if let t = self.tipp, t.marke == marke, t.programmSchweigt, t.tippzeilen == nil, t.waechter.tasten.count <= 2 {
                let zeit = taste.addingTimeInterval(Self.zeileNachTaste).timeIntervalSinceNow
                if zeit > 0 { try? await Task.sleep(for: .seconds(zeit)) }
                await self.tippzeileSuchen(marke: marke)
            }
            let nochWarten = taste.addingTimeInterval(Self.bildNachTaste).timeIntervalSinceNow
            if nochWarten > 0 { try? await Task.sleep(for: .seconds(nochWarten)) }
            guard let t = self.tipp, t.marke == marke, t.programmSchweigt, t.waechter.tasten.last == taste.timeIntervalSinceReferenceDate else { return }
            await self.bildLesen()
        }
    }

    private func tippzeileSuchen(marke: Int) async {
        guard let t = tipp, t.marke == marke, t.tippzeilen == nil, let ruhe = t.ruhe, let b = await quelle.blick() else { return }
        let zeilen = Bildzeuge.tippzeilen(ruhe.stellen(mit: b.raster, ab: Bildzeuge.tippzeileAb))
        guard !zeilen.isEmpty, tipp?.marke == marke, tipp?.tippzeilen == nil else { return }
        tipp?.tippzeilen = zeilen
    }

    @discardableResult
    private func bildLesen() async -> Bool {
        guard !bildLiest, let t = tipp, t.programmSchweigt, let ruhe = t.ruhe else { return false }
        guard let tippzeilen = t.tippzeilen else {
            tipp?.ohneTippzeile += 1
            return false
        }
        bildLiest = true
        defer { bildLiest = false }
        let marke = t.marke, erwartet = t.text, vorher = t.bildVorher
        let start = Date()
        guard let jetzt = await quelle.blick(), let voll = await quelle.blickVoll() else { return false }
        let stellen = ruhe.stellen(mit: jetzt.raster)
        let paar = Bildpaar(vorher: vorher, jetzt: voll)
        let z = stellen.isEmpty ? Tippwaechter.Zeugnis.nichts
            : await Task.detached(priority: .userInitiated) { Bildzeuge.zeugnis(paar, stellen: stellen, erwartet: erwartet, tippzeilen: tippzeilen) }.value
        guard var t2 = tipp, t2.marke == marke else { return false }
        t2.waechter.zeuge(z, standVon: start.timeIntervalSinceReferenceDate)
        t2.bildUm = start.timeIntervalSinceReferenceDate
        t2.bildLesungen.append(z)
        t2.lesezeiten.append(Date().timeIntervalSince(start))
        tipp = t2
        wecken()
        return true
    }

    private func wacheWaehrendAufruf() async {
        while !Task.isCancelled, !abbruch {
            try? await Task.sleep(for: .seconds(Self.aufrufBlickAbstand))
            guard !Task.isCancelled, let b = await quelle.blick(), !Task.isCancelled else { continue }
            _ = aufrufRuhe?.ruhebild(b.raster)
            aufrufLetzter = b.raster
        }
    }

    private func antwortVeraltet(gegen start: Blick) -> Bool {
        guard let r = aufrufRuhe, let l = aufrufLetzter else { return false }
        let v = Bildvergleich.vergleichen(start.raster, l, maske: r.maske)
        return v.stand == .veraendert || (!eingang.isEmpty && v.stand != .unveraendert)
    }

    private func bildSteht() async -> Blick? {
        var letzter = await quelle.blick()
        let ende = Date().addingTimeInterval(Takt.hoechstensBewegt)
        while let a = letzter, Date() < ende, !abbruch {
            try? await Task.sleep(for: .seconds(Takt.blickAbstand))
            guard let b = await quelle.blick() else { break }
            letzter = b
            if Bildvergleich.vergleichen(a.raster, b.raster, maske: aufrufRuhe?.maske).stand == .unveraendert { return b }
        }
        return letzter
    }

    func abbrechen() {
        abbruch = true
        if aufrufLaeuft { modell.verwerfen() }
        wecken()
    }

    private func pausieren(nr: Int) async -> (blick: Blick, eingaben: Int, veraendert: Bool)? {
        guard pause != nil else { return nil }
        eingang.removeAll()
        let vorher = await quelle.blick()
        while !abbruch {
            while !halt.isEmpty, !abbruch { await schlafen(bis: Date().addingTimeInterval(60)) }
            if abbruch { break }
            let jetzt = await bildSteht()
            if abbruch { break }
            if !halt.isEmpty { continue }
            guard let p = pause else { break }
            guard let jetzt else {
                await schlafen(bis: Date().addingTimeInterval(Self.ohneBildNochmal))
                continue
            }
            pause = nil
            let veraendert = vorher.map { Bildvergleich.vergleichen($0.raster, jetzt.raster).stand != .unveraendert } ?? true
            journal?.schreiben(["art": "pause", "von": ISO8601DateFormatter().string(from: p.von), "dauer_s": rund(Date().timeIntervalSince(p.von)),
                                "eingaben": p.eingaben, "bild_veraendert": veraendert, "aufruf_verworfen": p.aufrufVerworfen,
                                "karte": stand.karte?.nr ?? NSNull()])
            beiMeldung?(.fortgesetzt(nr: nr))
            return (jetzt, p.eingaben, veraendert)
        }
        return nil
    }

    func laufen() async -> Ende {
        Bildzeuge.aufwaermen()
        guard var blick = await quelle.blick() else {
            return schluss(.fehler(L("I can't see the screen. Is the “Screen Recording” permission missing?")))
        }
        var bildFuerModell = blick.bild
        var letzter: (schritt: Schritt, text: String, ausgefuehrt: Bool, nr: Int)?
        var beleg: String?
        var hinweis: String?
        var kreuz: CGPoint?
        var uebergang: (eingabe: Date, bildSteht: Double)?
        var ohneWirkung: Schritt?
        var gezeigt: [Raster] = []
        var nr = 0
        var schritt = Schritt(art: .unlesbar, roh: "")
        var schrittBlick = blick
        var markeUm = Date()
        var zeile: [String: Any] = [:]
        var karteStand = false
        var kurzVorPause = false
        var weiterUm: Date?

        while !abbruch {
            if pause != nil {
                if tipp != nil {
                    if karteStand { tipp?.pause = true } else { tipp?.pauseDanach = true }
                    tippZeileSchreiben()
                }
                guard let p = await pausieren(nr: nr) else { break }
                let seit = Begleittext.seitPause(eingaben: p.eingaben > 0, veraendert: p.veraendert)
                if karteDurchWort {
                    letzter = nil
                    beleg = "Beleg der App: \(seit)"
                    kreuz = nil
                } else if karteStand, let k = offeneKarte {
                    letzter = (k.schritt, k.text, false, k.nr)
                    var satz = "Beleg der App: \(kurzVorPause ? Begleittext.kurzVorPause : Begleittext.nochNichtAusgefuehrt) \(seit)"
                    if p.veraendert, !kurzVorPause { satz += " \(Begleittext.obDieserSchritt)" }
                    beleg = satz
                    hinweis = nil
                    kreuz = nil
                } else if letzter != nil {
                    beleg = [beleg, Begleittext.danachAngehalten, seit].compactMap { $0 }.joined(separator: " ")
                } else {
                    beleg = "Beleg der App: \(seit)"
                }
                karteDurchWort = false
                karteStand = false
                kurzVorPause = false
                blick = p.blick
                bildFuerModell = kreuz.flatMap { Bildhelfer.mitKreuz(p.blick.bild, bei: p.blick.pixel($0)) } ?? p.blick.bild
                uebergang = nil
                weiterUm = Date()
            }

            guard let jpeg = Lupe.jpeg(bildFuerModell, qualitaet: 0.8) else { return schluss(.fehler(L("The picture couldn't be prepared."))) }
            if hinweis == nil, weiterUm == nil, gezeigt.filter({ Bildvergleich.vergleichen($0, blick.raster).stand == .unveraendert }).count >= 2 {
                hinweis = Begleittext.hinweisStand
            }
            let text = Begleittext.nachricht(stand: stand, letzter: letzter?.text, beleg: beleg, hinweis: hinweis,
                                             breite: bildFuerModell.width, hoehe: bildFuerModell.height)
            marke = nil
            verworfen = false
            veraltet = false
            aufProbe = tipp != nil
            tipp?.aufrufUm = Date()
            let nummer = nr + 1
            let blickDesAufrufs = blick
            let seit = uebergang?.eingabe
            aufrufRuhe = Ruhe(blick.raster, leisteZeilen: blick.leisteZeilen)
            aufrufLetzter = nil
            aufrufNr += 1
            let meinAufruf = aufrufNr, meinHalt = haltNummer
            aufrufLaeuft = true
            let wache = Task { @MainActor [weak self] in await self?.wacheWaehrendAufruf() }
            let ergebnis = await modell.fragen(text: text, jpeg: jpeg) { [weak self] zeile in
                guard let self, self.aufrufNr == meinAufruf, self.haltNummer == meinHalt, self.pause == nil, !self.abbruch,
                      self.marke == nil, !self.verworfen, !self.veraltet else { return }
                if self.veraltetInFolge < Self.veraltetHoechstens, self.antwortVeraltet(gegen: blickDesAufrufs) {
                    self.veraltet = true
                    self.modell.verwerfen()
                    return
                }
                let schritt = Schritt.lesen(zeile)
                let jetzt = Date()
                self.marke = (jetzt, schritt)
                self.eingang.removeAll()
                self.karteNr = nummer
                self.offeneKarte = (nummer, schritt, schritt.roh)
                self.stand.karte = (nummer, schritt.roh, false)
                let sichtbar = schritt.punkt.map { blickDesAufrufs.gezeichnet(pixel: $0) } ?? true
                self.ohneRing = !sichtbar
                self.beiMeldung?(.marke(nr: nummer, schritt: schritt, ort: sichtbar ? schritt.punkt.map(blickDesAufrufs.punkt) : nil,
                                        nach: sichtbar ? schritt.nach.map(blickDesAufrufs.punkt) : nil, lage: blickDesAufrufs.lage,
                                        seitEingabe: seit.map { jetzt.timeIntervalSince($0) }))
                if schritt.art == .tippe {
                    Task { @MainActor [weak self] in
                        guard let self, let stand = await self.feldVorherLesen() else { return }
                        if self.tipp?.marke == nummer {
                            if self.tipp?.waechter.tasten.isEmpty == true { self.tipp?.feldVorher = stand }
                        } else {
                            self.feldBeiMarke = (nummer, stand)
                        }
                    }
                }
            }
            wache.cancel()
            aufProbe = false
            aufrufLaeuft = false
            if abbruch { break }

            if haltNummer != meinHalt, marke == nil {
                karteStand = false
                continue
            }

            if veraltet {
                veraltet = false
                veraltetInFolge += 1
                let satz = eingang.isEmpty ? Beleg.waehrendAufrufVonSelbst : Beleg.waehrendAufrufGetan
                eingang.removeAll()
                var ruhig = await bildSteht()
                let ohne = Date()
                while ruhig == nil, !abbruch, pause == nil, Date().timeIntervalSince(ohne) < Self.ohneBildHoechstens {
                    await schlafen(bis: Date().addingTimeInterval(Takt.blickAbstand))
                    if pause == nil, !abbruch { ruhig = await bildSteht() }
                }
                if let ruhig {
                    blick = ruhig
                    bildFuerModell = ruhig.bild
                }
                if abbruch { break }
                if letzter != nil {
                    if !(beleg ?? "").contains(satz) { beleg = [beleg, satz].compactMap { $0 }.joined(separator: " ") }
                } else if !(hinweis ?? "").contains(satz) {
                    hinweis = [hinweis, satz].compactMap { $0 }.joined(separator: " ")
                }
                continue
            }

            if verworfen || ergebnis.verworfen, var t = tipp {
                t.verworfen += 1
                if t.grund != nil { t.waechter.aufrufVerworfen(sperreWarOffen: t.offenBeimUrteil) }
                tipp = t
            } else {
                if let fehler = ergebnis.fehler { return schluss(.fehler(fehler)) }
                let antwort = Antwort.lesen(ergebnis.text)
                guard let neu = antwort.schritt, neu.art != .unlesbar, let marke else {
                    return schluss(.fehler(L("The answer had no readable step: %@", String(ergebnis.text.prefix(120)))))
                }
                tippZeileSchreiben()
                if weiterUm == nil { gezeigt.append(blickDesAufrufs.raster) }
                nr = nummer
                beiMeldung?(.antwort(nr: nr, antwort))

                let radius = Beleg.radius(breite: CGFloat(blick.bild.width))
                let wiederholt = letzter.map { Schritt.gleich($0.schritt, neu, radius: radius) } ?? false
                if let l = letzter, l.ausgefuehrt, !antwort.anders, !wiederholt {
                    stand.erledigt(l.text, karte: l.nr, nachweis: .gesehen)
                    journal?.schreiben(["art": "erledigt", "karte": l.nr, "nachweis": Aufgabenstand.Nachweis.gesehen.rawValue])
                }
                let kartentext = antwort.satz.isEmpty ? neu.roh : antwort.satz
                stand.karteBenennen(nr, kartentext)
                if let n = nachtrag, n.nr == nr {
                    stand.erledigt(kartentext, karte: nr, nachweis: n.nachweis)
                    journal?.schreiben(["art": "erledigt", "karte": nr, "nachweis": n.nachweis.rawValue])
                } else if offeneKarte?.nr == nr {
                    offeneKarte?.text = kartentext
                }
                nachtrag = nil
                schritt = neu
                schrittBlick = blick
                markeUm = marke.datum

                let ort = schritt.punkt.map(blick.punkt)
                zeile = [
                    "art": "schritt", "nr": nr, "programm": blick.lage.appName, "fenstertitel": blick.lage.fensterTitel,
                    "schritt": schritt.roh, "schritt_art": schritt.art.rawValue, "satz": antwort.satz, "woran": antwort.woran,
                    "anders": antwort.anders, "wiederholt": wiederholt, "marke": "sofort",
                    "aufrufe": 1, "usd": ergebnis.usd, "eingabe_token": ergebnis.eingabe, "ausgabe_token": ergebnis.ausgabe,
                    "modell_erstes_wort_s": rund(ergebnis.sErstesWort), "modell_marke_s": rund(ergebnis.sMarke), "modell_fertig_s": rund(ergebnis.sFertig),
                    "etappe": NSNull(),
                ]
                if let bundle = blick.lage.bundleID { zeile["bundle"] = bundle }
                if let name = schritt.name { zeile["name"] = name }
                if let hinweis { zeile["hinweis"] = hinweis }
                if veraltetInFolge > 0 { zeile["veraltet_verworfen"] = veraltetInFolge }
                veraltetInFolge = 0
                if ohneRing { zeile["ohne_ring"] = true }
                if let ort {
                    zeile["stelle_schirm"] = [rund(Double(ort.x), 1), rund(Double(ort.y), 1)]
                    if let f = blick.lage.fenster.first(where: { $0.rahmen.contains(ort) }) ?? blick.lage.hauptfenster, f.rahmen.width > 0, f.rahmen.height > 0 {
                        zeile["stelle_fenster"] = [rund(Double((ort.x - f.rahmen.minX) / f.rahmen.width), 4), rund(Double((ort.y - f.rahmen.minY) / f.rahmen.height), 4)]
                        zeile["fenster_groesse"] = [rund(Double(f.rahmen.width), 0), rund(Double(f.rahmen.height), 0)]
                    }
                }
                if let u = uebergang {
                    zeile["eingabe_bis_marke_s"] = rund(marke.datum.timeIntervalSince(u.eingabe))
                    zeile["bild_steht_s"] = rund(u.bildSteht)
                }
                if let w = weiterUm { zeile["weiter_bis_marke_s"] = rund(marke.datum.timeIntervalSince(w)) }
                weiterUm = nil
                if schritt.art == .fertig {
                    journal?.schreiben(zeile)
                    return schluss(.fertig)
                }
                if schritt.art == .tippe {
                    tipp = Tippstand(waechter: Tippwaechter(text: schritt.text ?? "", enter: schritt.enter, enterErkannt: enterErkennen),
                                     text: schritt.text ?? "", marke: nr, zeile: zeile)
                    if let f = feldBeiMarke, f.marke == nr { tipp?.feldVorher = f.stand }
                }
                feldBeiMarke = nil
                if pause != nil {
                    zeile["beleg"] = ["folge": "angehalten", "eingaben_vor_pause": false]
                    if tipp != nil { tipp?.zeile = zeile } else { journal?.schreiben(zeile) }
                    karteStand = true
                    kurzVorPause = false
                    continue
                }
            }

            let radius = Beleg.radius(breite: CGFloat(schrittBlick.bild.width))
            let ort = schritt.punkt.map(schrittBlick.punkt), ortNach = schritt.nach.map(schrittBlick.punkt)
            let w = await warten(schritt, ort: ort, ortNach: ortNach, blick: schrittBlick, markeUm: markeUm, nr: nr)
            var z = tipp?.zeile ?? zeile
            if z["sekunden_bis_eingabe"] == nil, let erste = w.ersteEingabe { z["sekunden_bis_eingabe"] = rund(erste.timeIntervalSince(markeUm)) }
            z["daneben_ohne_wirkung"] = ((z["daneben_ohne_wirkung"] as? Int) ?? 0) + w.daneben
            if let fleck = w.fleck { z["fleck"] = fleck }
            if w.angehalten, !abbruch {
                z["beleg"] = ["folge": "angehalten", "eingaben_vor_pause": w.eingabenVorPause]
                if tipp != nil { tipp?.zeile = z } else { journal?.schreiben(z) }
                karteStand = true
                kurzVorPause = w.eingabenVorPause
                continue
            }
            guard let befund = w.befund, let danach = w.blick else {
                z["beleg"] = ["folge": "abgebrochen"]
                if tipp != nil { tipp?.zeile = z } else { journal?.schreiben(z) }
                break
            }
            var belegZeile: [String: Any] = ["eingabe": befund.treffer.rawValue, "bild": befund.bild.rawValue, "folge": befund.folge.rawValue,
                                             "neue_fenster": w.neueFenster, "menue_offen": danach.lage.menueOffen]
            if let art = befund.eingabe { belegZeile["art"] = art.rawValue }
            if let d = befund.abstand { belegZeile["abstand_punkte"] = rund(d) }
            if let v = w.vergleich {
                belegZeile["anteil"] = rund(v.anteil, 5)
                belegZeile["ausgeblendet"] = rund(v.maskiert, 3)
                if let k = v.kasten { belegZeile["wo"] = [k.minX, k.minY, k.width, k.height].map { rund(Double($0), 3) } }
            }
            if let s = w.stellen {
                belegZeile["stelle"] = !s.isEmpty
                if let g = s.first {
                    belegZeile["stelle_zellen"] = g.zellen
                    belegZeile["stelle_wo"] = [g.kasten.minX, g.kasten.minY, g.kasten.width, g.kasten.height].map { rund(Double($0), 3) }
                }
            }
            if let p = w.eingabeOrt { belegZeile["klick_schirm"] = [rund(Double(p.x), 1), rund(Double(p.y), 1)] }
            if !danach.lage.fremdDarueber.isEmpty { belegZeile["fremd_darueber"] = danach.lage.fremdDarueber.map(\.besitzer) }
            z["beleg"] = belegZeile
            if tipp != nil { tipp?.zeile = z } else { journal?.schreiben(z) }
            beiMeldung?(.befund(nr: nr, befund, anteil: w.vergleich?.anteil))

            letzter = (schritt, (z["satz"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? schritt.roh, befund.folge == .vor, nr)
            beleg = befund.satz
            hinweis = nil
            kreuz = befund.kreuz
            if befund.folge == .vor {
                offeneKarte = nil
                if stand.karte?.nr == nr { stand.karte?.ausgefuehrt = true }
            }
            if befund.treffer == .getroffen, befund.ohneWirkung {
                if let davor = ohneWirkung, Schritt.gleich(davor, schritt, radius: radius) { hinweis = Begleittext.hinweisSchritt }
                ohneWirkung = schritt
            } else {
                ohneWirkung = nil
            }
            blick = danach
            bildFuerModell = befund.kreuz.flatMap { Bildhelfer.mitKreuz(danach.bild, bei: danach.pixel($0)) } ?? danach.bild
            uebergang = w.eingabeUm.map { ($0, w.bildSteht ?? 0) }
        }
        return schluss(.abgebrochen)
    }

    private func tippZeileSchreiben() {
        guard let t = tipp else { return }
        tipp = nil
        var zeile = t.zeile
        let w = t.waechter
        var tippen: [String: Any] = [
            "tasten": w.tasten.count, "zeichen": w.zeichen, "enter": w.enter, "sperre": w.sperre, "stille_s": rund(w.stille),
            "verworfen": t.verworfen, "ende_durch": t.pause ? "pause" : w.tasten.isEmpty ? "ohne_taste" : t.grund?.rawValue ?? "andere_eingabe",
        ]
        if t.pauseDanach { tippen["pause_danach"] = true }
        tippen["abstaende_s"] = zip(w.tasten.dropFirst(), w.tasten).map { rund($0 - $1) }
        if w.enter, w.enterErkannt {
            tippen["enter_hinweis_s"] = t.hinweisNachTaste.map { rund($0) as Any } ?? NSNull()
            if t.hinweisNachTaste != nil { tippen["enter_hinweis_vorsichtig"] = t.hinweisVorsichtig }
        }
        if let letzte = w.tasten.last.map({ Date(timeIntervalSinceReferenceDate: $0) }) {
            if let u = t.urteilUm { tippen["urteil_nach_letzter_taste_s"] = rund(u.timeIntervalSince(letzte)) }
            if let a = t.aufrufUm { tippen["aufruf_nach_letzter_taste_s"] = rund(a.timeIntervalSince(letzte)) }
        }
        if t.feldVorher != nil || !t.lesungen.isEmpty {
            let zeiten = t.fragezeiten.sorted()
            var feld: [String: Any] = [
                "lesungen": t.lesungen.count, "lesbar": t.lesbar, "passwort": t.passwort, "vorher_lesbar": t.feldVorher?.lesbar ?? false,
                "fertig": t.lesungen.filter { $0 == .fertig }.count, "unfertig": t.lesungen.filter { $0 == .unfertig }.count,
                "nichts": t.lesungen.filter { $0 == .nichts }.count, "zuletzt": w.letztesZeugnis?.rawValue ?? NSNull(),
            ]
            if let r = t.rolle ?? t.feldVorher?.rolle { feld["rolle"] = r }
            if !zeiten.isEmpty { feld["frage_ms_median"] = rund(1000 * zeiten[zeiten.count / 2], 1) }
            tippen["feld"] = feld
        }
        if !t.bildLesungen.isEmpty || t.ohneTippzeile > 0 {
            let zeiten = t.lesezeiten.sorted()
            var bild: [String: Any] = ["lesungen": t.bildLesungen.count, "fertig": t.bildLesungen.filter { $0 == .fertig }.count,
                                       "unfertig": t.bildLesungen.filter { $0 == .unfertig }.count, "nichts": t.bildLesungen.filter { $0 == .nichts }.count,
                                       "tippzeilen": t.tippzeilen?.count ?? 0, "ohne_tippzeile": t.ohneTippzeile]
            if !zeiten.isEmpty { bild["lese_ms_median"] = rund(1000 * zeiten[zeiten.count / 2], 0) }
            tippen["bild"] = bild
        }
        zeile["tippen"] = tippen
        journal?.schreiben(zeile)
    }

    private func schluss(_ ende: Ende) -> Ende {
        tippZeileSchreiben()
        if let p = pause {
            pause = nil
            journal?.schreiben(["art": "pause", "von": ISO8601DateFormatter().string(from: p.von), "dauer_s": rund(Date().timeIntervalSince(p.von)),
                                "eingaben": p.eingaben, "aufruf_verworfen": p.aufrufVerworfen, "bis_zum_ende": true])
        }
        var zeile: [String: Any] = ["art": "ende"]
        switch ende {
        case .fertig: zeile["grund"] = "fertig"
        case .abgebrochen: zeile["grund"] = "abgebrochen"
        case .fehler(let meldung):
            zeile["grund"] = "fehler"
            zeile["meldung"] = meldung
        }
        journal?.schreiben(zeile)
        return ende
    }

    private struct Wartung {
        var befund: Beleg.Befund?
        var blick: Blick?
        var vergleich: Bildvergleich.Ergebnis?
        var stellen: [Bildvergleich.Stelle]?
        var ersteEingabe: Date?
        var eingabeUm: Date?
        var eingabeOrt: CGPoint?
        var bildSteht: Double?
        var daneben = 0
        var neueFenster = 0
        var fleck: String?
        var angehalten = false
        var eingabenVorPause = false
    }

    private func warten(_ schritt: Schritt, ort: CGPoint?, ortNach: CGPoint?, blick start: Blick, markeUm: Date, nr: Int) async -> Wartung {
        var w = Wartung()
        let meinHalt = haltNummer
        if pause != nil {
            w.angehalten = true
            return w
        }
        var ruhe = Ruhe(start.raster, leisteZeilen: start.leisteZeilen)
        var vorher = start
        let flaeche = schritt.istKlick ? ort.flatMap { quelle.trefferflaeche(bei: $0) } : nil
        let radius = Beleg.radius(breite: start.lage.schirm.width)
        var voll: CGImage?
        if eingang.isEmpty { voll = await quelle.blickVoll() }
        var naechstesRuhebild = Date()
        var ungewertet = false

        while !abbruch, haltNummer == meinHalt {
            if eingang.isEmpty {
                await schlafen(bis: naechstesRuhebild)
                if abbruch || !eingang.isEmpty { continue }
                guard let b = await quelle.blick() else {
                    naechstesRuhebild = Date().addingTimeInterval(Takt.wachAbstand)
                    continue
                }
                if !eingang.isEmpty || haltNummer != meinHalt { continue }
                let r = ruhe.ruhebild(b.raster)
                vorher = b
                if schritt.art == .tippe, let m = tipp?.marke, tipp?.waechter.tasten.isEmpty == true, let stand = await feldVorherLesen(),
                   tipp?.marke == m, tipp?.waechter.tasten.isEmpty == true, eingang.isEmpty {
                    tipp?.feldVorher = stand
                }
                if haltNummer != meinHalt { continue }
                if r.stehtNeu {
                    w.befund = Beleg.befund(schritt, treffer: (.nichts, nil, nil), bild: .veraendert)
                    w.blick = b
                    return w
                }
                naechstesRuhebild = Date().addingTimeInterval(ruhe.bilder <= 3 ? Takt.ruheAbstand : Takt.wachAbstand)
                continue
            }

            if w.ersteEingabe == nil { w.ersteEingabe = eingang.first?.datum }
            ungewertet = true
            var eingaben: [Eingabe] = []
            var danach: Blick?
            var vergleich: Bildvergleich.Ergebnis?
            var davor: Raster?
            var naechsterBlick = Date()
            let mitWaechter = schritt.art == .tippe && tipp != nil
            var geurteilt = !mitWaechter
            var vorTaste: Raster?
            var letztesBild = ruhe.vorher
            var tippBilder = 0
            var stellen: [Bildvergleich.Stelle]?
            var nachgelesen = false
            var ohneBild: Date?
            while !abbruch, haltNummer == meinHalt {
                if !eingang.isEmpty {
                    let neu = eingang
                    eingang.removeAll()
                    eingaben += neu
                    let letzte = neu[neu.count - 1]
                    if mitWaechter, neu.allSatisfy({ $0.art == .taste }) {
                        if tipp?.waechter.tasten.isEmpty == true {
                            tipp?.ruhe = ruhe
                            tipp?.bildVorher = voll
                        }
                        for e in neu {
                            tipp?.waechter.taste(um: e.datum.timeIntervalSinceReferenceDate)
                            if e.enter { tipp?.waechter.enterGedrueckt(um: e.datum.timeIntervalSinceReferenceDate) }
                        }
                        feldNachTaste(letzte.datum)
                        nachgelesen = false
                        geurteilt = false
                        vorTaste = letztesBild
                        tippBilder = 0
                        naechsterBlick = letzte.datum.addingTimeInterval(Takt.ersterBlick)
                    } else {
                        if mitWaechter {
                            tipp?.grund = nil
                            tipp?.urteilUm = Date()
                        }
                        geurteilt = true
                        naechsterBlick = letzte.datum.addingTimeInterval(pause(nach: letzte, schritt: schritt) + Takt.ersterBlick)
                    }
                    davor = nil
                }
                if !geurteilt, let t = tipp {
                    var jetzt = Date()
                    var urteil = t.waechter.entscheide(jetzt: jetzt.timeIntervalSinceReferenceDate)
                    if case .urteilen(let g) = urteil, g == .takt || g == .wirkung, !nachgelesen {
                        nachgelesen = true
                        if await feldLesen() {
                            if abbruch || !eingang.isEmpty || haltNummer != meinHalt { continue }
                            guard let t2 = tipp else { continue }
                            jetzt = Date()
                            urteil = t2.waechter.entscheide(jetzt: jetzt.timeIntervalSinceReferenceDate)
                        }
                        if case .urteilen(let g2) = urteil, g2 == .takt || g2 == .wirkung, tipp?.programmSchweigt == true,
                           tipp?.bildNachLetzterTaste == false, await bildLesen(hoechstens: Self.bildHoechstens) {
                            if abbruch || !eingang.isEmpty || haltNummer != meinHalt { continue }
                            guard let t3 = tipp else { continue }
                            jetzt = Date()
                            urteil = t3.waechter.entscheide(jetzt: jetzt.timeIntervalSinceReferenceDate)
                        }
                    }
                    if haltNummer != meinHalt { continue }
                    switch urteil {
                    case .urteilen(let grund):
                        let offen = tipp?.waechter.offen ?? false
                        tipp?.grund = grund
                        tipp?.offenBeimUrteil = offen
                        tipp?.urteilUm = jetzt
                        geurteilt = true
                        naechsterBlick = grund == .enter ? jetzt.addingTimeInterval(Takt.ersterBlick) : jetzt
                        davor = nil
                    case .warten(let bis):
                        let termin = bis.map { Date(timeIntervalSinceReferenceDate: $0) } ?? jetzt.addingTimeInterval(Tippwaechter.notnagel)
                        var hinweisUm: Date?
                        if let a = tipp, a.hinweisNachTaste == nil, let letzteTaste = a.waechter.tasten.last {
                            switch a.waechter.enterHinweis(jetzt: jetzt.timeIntervalSinceReferenceDate) {
                            case .jetzt(let vorsichtig):
                                tipp?.hinweisNachTaste = jetzt.timeIntervalSinceReferenceDate - letzteTaste
                                tipp?.hinweisVorsichtig = vorsichtig
                                beiMeldung?(.hinweis(nr: nr, vorsichtig: vorsichtig))
                            case .warten(let h):
                                hinweisUm = Date(timeIntervalSinceReferenceDate: h)
                            case .nein:
                                break
                            }
                        }
                        let hinsehen = t.waechter.enter && !t.waechter.enterErkannt && t.waechter.tasten.count + 1 >= t.waechter.sperre && tippBilder < 9
                        var wach = hinsehen ? min(termin, naechsterBlick) : termin
                        if let h = hinweisUm { wach = min(wach, h) }
                        await schlafen(bis: wach)
                        if abbruch || !eingang.isEmpty { continue }
                        guard hinsehen, Date() >= naechsterBlick else { continue }
                        guard let b = await quelle.blick() else {
                            naechsterBlick = Date().addingTimeInterval(Takt.wachAbstand)
                            continue
                        }
                        if !eingang.isEmpty { continue }
                        if let vor = vorTaste, Bildvergleich.vergleichen(vor, b.raster, maske: ruhe.maske).anteil >= Bildvergleich.sichtbarAb {
                            tipp?.waechter.wirkung(um: Date().timeIntervalSinceReferenceDate)
                        }
                        letztesBild = b.raster
                        tippBilder += 1
                        naechsterBlick = Date().addingTimeInterval(tippBilder < 6 ? Takt.blickAbstand : 0.5)
                        continue
                    }
                }
                await schlafen(bis: naechsterBlick)
                if abbruch || !eingang.isEmpty { continue }
                guard let b = await quelle.blick() else {
                    let seit = ohneBild ?? Date()
                    ohneBild = seit
                    if Date().timeIntervalSince(seit) < Self.ohneBildHoechstens {
                        naechsterBlick = Date().addingTimeInterval(Takt.blickAbstand)
                        continue
                    }
                    break
                }
                ohneBild = nil
                if !eingang.isEmpty { continue }
                let v = ruhe.vergleich(mit: b.raster)
                let steht = davor.map { Bildvergleich.vergleichen($0, b.raster, maske: ruhe.maske).stand == .unveraendert } ?? false
                stellen = schritt.art == .tippe && eingaben[eingaben.count - 1].art == .taste ? ruhe.stellen(mit: b.raster) : nil
                danach = b
                vergleich = v
                davor = b.raster
                let seit = Date().timeIntervalSince(eingaben[eingaben.count - 1].datum)
                if v.stand == .unklar { break }
                let nichts = v.stand == .unveraendert && (stellen?.isEmpty ?? true)
                if nichts ? seit >= Takt.unveraendertNach : (steht || seit >= Takt.hoechstensBewegt) { break }
                naechsterBlick = Date().addingTimeInterval(Takt.blickAbstand)
            }
            guard !abbruch, haltNummer == meinHalt, let letzte = eingaben.last else { break }

            let t = Beleg.treffer(schritt, ziel: ort, zielNach: ortNach, flaeche: flaeche, eingaben: eingaben, radius: radius)
            let befund = Beleg.befund(schritt, treffer: t, bild: vergleich?.stand ?? .unklar, stelle: !(stellen?.isEmpty ?? true),
                                      gelesen: schritt.art == .tippe ? tipp?.waechter.letztesZeugnis : nil)
            let klick = t.eingabe.flatMap { $0.art == .taste || $0.art == .scroll ? nil : $0.ort }
            if w.fleck == nil, let klick, let voll, let journal {
                let je = CGFloat(voll.width) / vorher.lage.schirm.width
                let mitte = CGPoint(x: (klick.x - vorher.lage.schirm.minX) * je, y: (klick.y - vorher.lage.schirm.minY) * je)
                w.fleck = Bildhelfer.ausschnitt(voll, um: mitte, seite: Int((48 * je).rounded())).flatMap { journal.fleck($0, nr: nr) }
            }
            if befund.folge == .bleibt, let b = danach {
                w.daneben += 1
                ruhe.neuerStand(b.raster)
                vorher = b
                beiMeldung?(.befund(nr: nr, befund, anteil: vergleich?.anteil))
                naechstesRuhebild = Date().addingTimeInterval(Takt.wachAbstand)
                ungewertet = false
                continue
            }
            w.befund = befund
            w.blick = danach ?? vorher
            w.vergleich = vergleich
            w.stellen = stellen
            w.eingabeUm = letzte.datum
            w.eingabeOrt = klick
            w.bildSteht = Date().timeIntervalSince(letzte.datum)
            if let b = danach {
                let alt = Set(vorher.lage.fenster.map(\.nummer))
                w.neueFenster = b.lage.fenster.filter { !alt.contains($0.nummer) }.count
            }
            return w
        }
        if haltNummer != meinHalt {
            w.angehalten = true
            w.eingabenVorPause = ungewertet || !eingang.isEmpty
        }
        return w
    }

    private func pause(nach e: Eingabe, schritt: Schritt) -> Double {
        switch e.art {
        case .taste: return schritt.art == .taste ? 0 : Takt.tippPause
        case .scroll: return Takt.scrollPause
        case .klick: return schritt.art == .doppelklick && e.klicks < 2 ? Takt.doppelklickPause : 0
        case .rechtsklick, .zieh: return 0
        }
    }

    private func schlafen(bis zeitpunkt: Date) async {
        let sekunden = zeitpunkt.timeIntervalSinceNow
        guard sekunden > 0, !abbruch else { return }
        weckNummer += 1
        let meine = weckNummer
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            wecker = c
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(sekunden))
                guard let self, self.weckNummer == meine else { return }
                self.wecken()
            }
        }
    }

    private func wecken() {
        guard let c = wecker else { return }
        wecker = nil
        weckNummer += 1
        c.resume()
    }
}

func rund(_ wert: Double?, _ stellen: Int = 2) -> Any {
    guard let wert, wert.isFinite else { return NSNull() }
    return NSDecimalNumber(string: String(format: "%.\(stellen)f", wert), locale: Locale(identifier: "en_US_POSIX"))
}
